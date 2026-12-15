import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { eq } from 'drizzle-orm';
import {
  clubLive,
  clubs,
  liveCameras,
  liveDestinations,
} from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import {
  addMember,
  createClub,
  createUser,
  type TestUser,
} from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const PRO_MESSAGE =
  'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.';
const IN_A_WEEK = () => new Date(Date.now() + 7 * 86_400_000);

describe('live destinations and club live settings (legacy live_destinations, club_live)', () => {
  let t: TestApp;
  const deleted: DomainEventMap['live.destination.deleted'][] = [];

  beforeAll(async () => {
    t = await createTestApp();
    t.get(EventEmitter2).on(
      'live.destination.deleted',
      (e: DomainEventMap['live.destination.deleted']) => {
        deleted.push(e);
      },
    );
  });
  afterAll(() => t.close());

  /** A club on the free trial (Live is in it) with its owner. */
  async function trialClub() {
    const owner = await createUser(t);
    const club = await createClub(t, owner, { trialEndsAt: IN_A_WEEK() });
    return { owner, club };
  }

  function putDestination(
    who: TestUser,
    clubId: string,
    body: Record<string, unknown>,
    id: string = randomUUID(),
  ) {
    return t.http
      .put(`/v1/clubs/${clubId}/destinations/${id}`)
      .set(who.auth)
      .send(body);
  }

  describe('destinations', () => {
    it('owners, admins and scorers manage them; treasurers, members and outsiders cannot', async () => {
      const { owner, club } = await trialClub();
      const admin = await createUser(t);
      const scorer = await createUser(t);
      const treasurer = await createUser(t);
      const member = await createUser(t);
      const outsider = await createUser(t);
      await addMember(t, club.id, 'admin', admin);
      await addMember(t, club.id, 'scorer', scorer);
      await addMember(t, club.id, 'treasurer', treasurer);
      await addMember(t, club.id, 'member', member);

      const id = randomUUID();
      const saved = await putDestination(
        owner,
        club.id,
        { name: 'Lions page', kind: 'page', streamKey: 'key-1' },
        id,
      ).expect(200);
      expect(saved.body).toMatchObject({
        id,
        clubId: club.id,
        name: 'Lions page',
        kind: 'page',
        streamKey: 'key-1',
        fbPageId: null,
        audience: 'public',
      });

      const list = await t.http
        .get(`/v1/clubs/${club.id}/destinations`)
        .set(admin.auth)
        .expect(200);
      expect(list.body.map((d: { id: string }) => d.id)).toEqual([id]);

      const changed = await t.http
        .patch(`/v1/destinations/${id}`)
        .set(scorer.auth)
        .send({ name: 'Lions CC', audience: 'friends' })
        .expect(200);
      expect(changed.body).toMatchObject({
        name: 'Lions CC',
        audience: 'friends',
        streamKey: 'key-1',
      });

      const refused = await t.http
        .get(`/v1/clubs/${club.id}/destinations`)
        .set(treasurer.auth)
        .expect(403);
      expect(refused.body.code).toBe('ROLE_NOT_ALLOWED');
      await putDestination(member, club.id, {
        name: 'x',
        streamKey: 'k',
      }).expect(403);
      await t.http
        .patch(`/v1/destinations/${id}`)
        .set(member.auth)
        .send({ name: 'Hacked' })
        .expect(403);
      const stranger = await t.http
        .delete(`/v1/destinations/${id}`)
        .set(outsider.auth)
        .expect(403);
      expect(stranger.body.code).toBe('NOT_A_MEMBER');
      await t.http.get(`/v1/clubs/${club.id}/destinations`).expect(401);
      await t.http
        .patch(`/v1/destinations/${randomUUID()}`)
        .set(owner.auth)
        .send({ name: 'x' })
        .expect(404);
    });

    it('saving needs Live in the plan (trial or Pro) every time; a plain change does not', async () => {
      const owner = await createUser(t);
      const free = await createClub(t, owner);
      const res = await putDestination(owner, free.id, {
        name: 'Free page',
        streamKey: 'k',
      }).expect(403);
      expect(res.body).toMatchObject({
        code: 'PLAN_REQUIRED',
        message: PRO_MESSAGE,
      });

      const pro = await createClub(t, owner, { plan: 'pro' });
      const id = randomUUID();
      await putDestination(
        owner,
        pro.id,
        { name: 'Pro page', streamKey: 'k' },
        id,
      ).expect(200);

      // The plan ends: the app's upsert is refused even for the saved row
      // (the legacy BEFORE INSERT check fired on every upsert) ...
      await t.db
        .update(clubs)
        .set({ plan: 'free' })
        .where(eq(clubs.id, pro.id));
      const again = await putDestination(
        owner,
        pro.id,
        { name: 'Pro page', streamKey: 'k2' },
        id,
      ).expect(403);
      expect(again.body.code).toBe('PLAN_REQUIRED');
      // ... while a plain update still works.
      await t.http
        .patch(`/v1/destinations/${id}`)
        .set(owner.auth)
        .send({ streamKey: 'k3' })
        .expect(200);
      const [row] = await t.db
        .select()
        .from(liveDestinations)
        .where(eq(liveDestinations.id, id));
      expect(row!.streamKey).toBe('k3');
    });

    it('replaces only the given fields, keeps the creator, and needs a stream key unless the page is connected', async () => {
      const { owner, club } = await trialClub();
      const id = randomUUID();
      await putDestination(
        owner,
        club.id,
        { name: 'Page', kind: 'group', streamKey: 'k', audience: 'only_me' },
        id,
      ).expect(200);
      const replaced = await putDestination(
        owner,
        club.id,
        { streamKey: 'k2' },
        id,
      ).expect(200);
      expect(replaced.body).toMatchObject({
        name: 'Page',
        kind: 'group',
        streamKey: 'k2',
        audience: 'only_me',
      });
      const [row] = await t.db
        .select()
        .from(liveDestinations)
        .where(eq(liveDestinations.id, id));
      expect(row!.createdBy).toBe(owner.id);

      const noKey = await putDestination(owner, club.id, {
        name: 'No key',
        streamKey: '',
      }).expect(400);
      expect(noKey.body).toMatchObject({
        code: 'STREAM_KEY_REQUIRED',
        message: 'Add the stream key from Facebook',
      });
      const page = randomUUID();
      await putDestination(
        owner,
        club.id,
        { name: 'Connected', streamKey: '', fbPageId: '1234' },
        page,
      ).expect(200);
      const unlink = await t.http
        .patch(`/v1/destinations/${page}`)
        .set(owner.auth)
        .send({ fbPageId: null })
        .expect(400);
      expect(unlink.body.code).toBe('STREAM_KEY_REQUIRED');

      const twice = await putDestination(owner, club.id, {
        name: 'Same page',
        streamKey: '',
        fbPageId: '1234',
      }).expect(409);
      expect(twice.body.code).toBe('DESTINATION_PAGE_TAKEN');
    });

    it('checks the fields', async () => {
      const { owner, club } = await trialClub();
      await putDestination(owner, club.id, {
        name: 'x',
        kind: 'channel',
        streamKey: 'k',
      }).expect(400);
      await putDestination(owner, club.id, {
        name: 'x',
        streamKey: 'k',
        audience: 'everyone',
      }).expect(400);
      await putDestination(owner, club.id, {
        name: null,
        streamKey: 'k',
      }).expect(400);
      await putDestination(owner, club.id, { name: 'x' }).expect(400);
      await putDestination(owner, club.id, {
        name: 'x'.repeat(81),
        streamKey: 'k',
      }).expect(400);
      const bad = await putDestination(
        owner,
        club.id,
        { name: 'x', streamKey: 'k' },
        'not-a-uuid',
      ).expect(400);
      expect(bad.body.code).toBe('INVALID_ID');
    });

    it("an id another club uses is not found, and that club's row is untouched", async () => {
      const a = await trialClub();
      const b = await trialClub();
      const id = randomUUID();
      await putDestination(
        b.owner,
        b.club.id,
        { name: 'Kings page', streamKey: 'kings-key' },
        id,
      ).expect(200);
      const res = await putDestination(
        a.owner,
        a.club.id,
        { name: 'Mine now', streamKey: 'stolen' },
        id,
      ).expect(404);
      expect(res.body).toMatchObject({
        code: 'DESTINATION_NOT_FOUND',
        message: 'Destination not found',
      });
      const [row] = await t.db
        .select()
        .from(liveDestinations)
        .where(eq(liveDestinations.id, id));
      expect(row).toMatchObject({
        clubId: b.club.id,
        name: 'Kings page',
        streamKey: 'kings-key',
      });
      const list = await t.http
        .get(`/v1/clubs/${a.club.id}/destinations`)
        .set(a.owner.auth)
        .expect(200);
      expect(list.body).toEqual([]);
    });

    it('deleting clears it from links and settings and tells the facebook area', async () => {
      const { owner, club } = await trialClub();
      const id = randomUUID();
      await putDestination(
        owner,
        club.id,
        { name: 'Page', streamKey: '', fbPageId: '777' },
        id,
      ).expect(200);
      await t.http
        .put(`/v1/clubs/${club.id}/club-live`)
        .set(owner.auth)
        .send({ destinationId: id })
        .expect(200);
      const cam = await t.http
        .post(`/v1/clubs/${club.id}/cameras`)
        .set(owner.auth)
        .send({ matchId: 'm-1', destinationId: id })
        .expect(201);

      await t.http.delete(`/v1/destinations/${id}`).set(owner.auth).expect(204);
      await t.settle();
      expect(deleted).toContainEqual({
        destinationId: id,
        clubId: club.id,
        fbPageId: '777',
      });
      const [settings] = await t.db
        .select()
        .from(clubLive)
        .where(eq(clubLive.clubId, club.id));
      expect(settings!.destinationId).toBeNull();
      const [link] = await t.db
        .select()
        .from(liveCameras)
        .where(eq(liveCameras.id, cam.body.id));
      expect(link!.destinationId).toBeNull();
      await t.http.delete(`/v1/destinations/${id}`).set(owner.auth).expect(404);
    });

    it('a suspended club cannot manage live', async () => {
      const owner = await createUser(t);
      const club = await createClub(t, owner, {
        plan: 'pro',
        status: 'suspended',
      });
      const res = await t.http
        .get(`/v1/clubs/${club.id}/destinations`)
        .set(owner.auth)
        .expect(403);
      expect(res.body.code).toBe('CLUB_SUSPENDED');
    });
  });

  describe('club live settings', () => {
    it('reads null until saved, then saves only the given fields; Live is needed to save', async () => {
      const { owner, club } = await trialClub();
      const scorer = await createUser(t);
      await addMember(t, club.id, 'scorer', scorer);
      const empty = await t.http
        .get(`/v1/clubs/${club.id}/club-live`)
        .set(scorer.auth)
        .expect(200);
      expect(empty.body).toEqual({ clubLive: null });

      const first = await t.http
        .put(`/v1/clubs/${club.id}/club-live`)
        .set(scorer.auth)
        .send({ autoStart: false, websiteOnly: true })
        .expect(200);
      expect(first.body).toMatchObject({
        clubId: club.id,
        destinationId: null,
        extraDestinations: [],
        websiteOnly: true,
        websiteOn: true,
        autoStart: false,
        showStrip: true,
        showPopups: true,
        endAfterResult: true,
      });
      expect(first.body.cameraToken).toMatch(/^[A-Z0-9]{6,}$/);

      const second = await t.http
        .put(`/v1/clubs/${club.id}/club-live`)
        .set(owner.auth)
        .send({ showStrip: false, websiteOn: false })
        .expect(200);
      expect(second.body).toMatchObject({
        websiteOnly: true,
        websiteOn: false,
        autoStart: false,
        showStrip: false,
        cameraToken: first.body.cameraToken,
      });
      const read = await t.http
        .get(`/v1/clubs/${club.id}/club-live`)
        .set(owner.auth)
        .expect(200);
      expect(read.body.clubLive).toMatchObject({ showStrip: false });

      // The trial ends: saving is refused.
      await t.db
        .update(clubs)
        .set({ trialEndsAt: new Date(Date.now() - 1000) })
        .where(eq(clubs.id, club.id));
      const refused = await t.http
        .put(`/v1/clubs/${club.id}/club-live`)
        .set(owner.auth)
        .send({ showStrip: true })
        .expect(403);
      expect(refused.body).toMatchObject({
        code: 'PLAN_REQUIRED',
        message: PRO_MESSAGE,
      });
    });

    it("may only use the club's own destinations, and at most two more", async () => {
      const a = await trialClub();
      const b = await trialClub();
      const kings = randomUUID();
      await putDestination(
        b.owner,
        b.club.id,
        { name: 'Kings page', streamKey: 'k' },
        kings,
      ).expect(200);
      const res = await t.http
        .put(`/v1/clubs/${a.club.id}/club-live`)
        .set(a.owner.auth)
        .send({ destinationId: kings })
        .expect(403);
      expect(res.body).toMatchObject({
        code: 'DESTINATION_OTHER_CLUB',
        message: 'That destination belongs to another club',
      });
      await t.http
        .put(`/v1/clubs/${a.club.id}/club-live`)
        .set(a.owner.auth)
        .send({
          extraDestinations: [randomUUID(), randomUUID(), randomUUID()],
        })
        .expect(400);
      await t.http
        .put(`/v1/clubs/${a.club.id}/club-live`)
        .set(a.owner.auth)
        .send({ autoStart: null })
        .expect(400);
    });

    it('treasurers and members cannot read or save them', async () => {
      const { club } = await trialClub();
      const treasurer = await createUser(t);
      await addMember(t, club.id, 'treasurer', treasurer);
      await t.http
        .get(`/v1/clubs/${club.id}/club-live`)
        .set(treasurer.auth)
        .expect(403);
      await t.http
        .put(`/v1/clubs/${club.id}/club-live`)
        .set(treasurer.auth)
        .send({ autoStart: true })
        .expect(403);
    });
  });
});
