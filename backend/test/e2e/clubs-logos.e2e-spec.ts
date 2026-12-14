import { eq } from 'drizzle-orm';
import { clubs } from '../../src/database/schema/index.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

/** The 8-byte PNG signature and a little more: enough for a stored picture. */
const PNG = Buffer.concat([
  Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
  Buffer.alloc(64, 1),
]);

describe('club logos (legacy "logos" bucket and its policies)', () => {
  let t: TestApp;

  beforeAll(async () => {
    t = await createTestApp();
  });
  afterAll(() => t.close());

  async function staffedClub() {
    const owner = await createUser(t);
    const club = await createClub(t, owner);
    const people: Record<string, TestUser> = { owner };
    for (const role of ['admin', 'treasurer', 'scorer', 'member'] as const) {
      people[role] = await createUser(t);
      await addMember(t, club.id, role, people[role], role);
    }
    return { club, people };
  }

  const upload = (
    clubId: string,
    path: string,
    who: TestUser,
    file: Buffer = PNG,
    contentType = 'image/png',
  ) =>
    t.http
      .put(`/v1/clubs/${clubId}/logo/${path}`)
      .set(who.auth)
      .attach('file', file, { filename: 'logo.png', contentType });

  it("lets owner, admin, treasurer and scorer upload into the club's folder; anyone can read it", async () => {
    const { club, people } = await staffedClub();
    for (const role of ['owner', 'admin', 'treasurer', 'scorer']) {
      const res = await upload(
        club.id,
        `team/${role}.png`,
        people[role]!,
      ).expect(200);
      expect(res.body).toEqual({
        path: `${club.id}/team/${role}.png`,
        url: `http://localhost:3000/v1/files/logos/${club.id}/team/${role}.png`,
      });
    }
    const file = await t.http
      .get(`/v1/files/logos/${club.id}/team/scorer.png`)
      .expect(200);
    expect(file.headers['content-type']).toBe('image/png');
    expect(Buffer.compare(file.body as Buffer, PNG)).toBe(0);

    const refused = await upload(club.id, 'team/m.png', people.member!).expect(
      403,
    );
    expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
    const outsider = await createUser(t);
    await upload(club.id, 'team/o.png', outsider).expect(403);
    await t.http
      .put(`/v1/clubs/${club.id}/logo/team/anon.png`)
      .attach('file', PNG, { filename: 'a.png', contentType: 'image/png' })
      .expect(401);
  });

  it("makes a club/ upload the club's logo, and removing it clears the logo", async () => {
    const { club, people } = await staffedClub();
    const res = await upload(club.id, 'club/a1b2c3.png', people.admin!).expect(
      200,
    );
    const [row] = await t.db.select().from(clubs).where(eq(clubs.id, club.id));
    expect(row!.logoUrl).toMatch(
      new RegExp(`^${res.body.url.replace(/[.?]/g, '\\$&')}\\?v=\\d+$`),
    );
    // A team logo leaves the club's logo alone.
    await upload(
      club.id,
      'team/x.jpg',
      people.admin!,
      PNG,
      'image/jpeg',
    ).expect(200);
    const [same] = await t.db.select().from(clubs).where(eq(clubs.id, club.id));
    expect(same!.logoUrl).toBe(row!.logoUrl);

    await t.http
      .delete(`/v1/clubs/${club.id}/logo/club/a1b2c3.png`)
      .set(people.member!.auth)
      .expect(403);
    await t.http
      .delete(`/v1/clubs/${club.id}/logo/club/a1b2c3.png`)
      .set(people.scorer!.auth)
      .expect(204);
    await t.http.get(`/v1/files/logos/${club.id}/club/a1b2c3.png`).expect(404);
    const [cleared] = await t.db
      .select()
      .from(clubs)
      .where(eq(clubs.id, club.id));
    expect(cleared!.logoUrl).toBeNull();
  });

  it('refuses other file types, files over 1 MB, a missing file and odd names', async () => {
    const { club, people } = await staffedClub();
    const type = await upload(
      club.id,
      'team/a.png',
      people.owner!,
      Buffer.from('hello'),
      'text/plain',
    ).expect(400);
    expect(type.body.code).toBe('FILE_TYPE_NOT_ALLOWED');
    const big = await upload(
      club.id,
      'team/big.png',
      people.owner!,
      Buffer.alloc(1_048_577, 1),
    ).expect(400);
    expect(big.body.code).toBe('FILE_TOO_BIG');
    const none = await t.http
      .put(`/v1/clubs/${club.id}/logo/team/none.png`)
      .set(people.owner!.auth)
      .expect(400);
    expect(none.body.code).toBe('FILE_REQUIRED');
    for (const name of [
      'team/../x.png',
      'team/%2e%2e/x.png',
      'team/x.png.meta.json',
      'team/x.html',
      'team/x y.png',
    ]) {
      const res = await upload(club.id, name, people.owner!);
      expect([400, 404]).toContain(res.status);
      if (res.status === 400) expect(res.body.code).toBe('INVALID_FILE_KEY');
    }
  });
});
