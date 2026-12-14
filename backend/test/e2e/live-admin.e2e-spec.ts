import { randomUUID } from 'node:crypto';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { eq } from 'drizzle-orm';
import { adminActions, liveCameras } from '../../src/database/schema/index.js';
import type { DomainEventMap } from '../../src/infra/events/domain-events.js';
import { createClub, createUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const IN_A_WEEK = () => new Date(Date.now() + 7 * 86_400_000);

describe("the admin panel's Streams page (legacy admin_streams, admin_stop_stream)", () => {
  let t: TestApp;
  const stopped: DomainEventMap['live.camera.stopped'][] = [];

  beforeAll(async () => {
    t = await createTestApp();
    t.get(EventEmitter2).on(
      'live.camera.stopped',
      (e: DomainEventMap['live.camera.stopped']) => {
        stopped.push(e);
      },
    );
  });
  afterAll(() => t.close());

  async function setUp() {
    const owner = await createUser(t);
    const club = await createClub(t, owner, {
      name: 'Lions CC',
      trialEndsAt: IN_A_WEEK(),
    });
    const dest = randomUUID();
    await t.http
      .put(`/v1/clubs/${club.id}/destinations/${dest}`)
      .set(owner.auth)
      .send({ name: 'Lions page', streamKey: 'secret-key' })
      .expect(200);
    const make = async (body: Record<string, unknown>) =>
      (
        await t.http
          .post(`/v1/clubs/${club.id}/cameras`)
          .set(owner.auth)
          .send({ matchId: 'm-1', ...body })
          .expect(201)
      ).body as { id: string; token: string };
    return { owner, club, dest, make };
  }

  it("every admin sees every club's links, on air first and newest first, without tokens, keys or comments", async () => {
    const { club, dest, make } = await setUp();
    const ended = await make({ title: 'Old match' });
    const older = await make({ title: 'Earlier', destinationId: dest });
    const newer = await make({ title: 'Later' });
    await t.db
      .update(liveCameras)
      .set({ state: 'ended', endedAt: new Date() })
      .where(eq(liveCameras.id, ended.id));
    await t.db
      .update(liveCameras)
      .set({
        liveSince: new Date(Date.now() - 60_000),
        fans: { viewers: 12, comments: [{ text: 'Go Lions' }] },
      })
      .where(eq(liveCameras.id, older.id));
    await t.db
      .update(liveCameras)
      .set({ liveSince: new Date() })
      .where(eq(liveCameras.id, newer.id));

    const billing = await createUser(t, { platformRole: 'billing' });
    const res = await t.http
      .get('/v1/admin/streams')
      .set(billing.auth)
      .expect(200);
    const mine = (res.body as { id: string; clubId: string }[]).filter(
      (s) => s.clubId === club.id,
    );
    expect(mine.map((s) => s.id)).toEqual([newer.id, older.id, ended.id]);
    expect(mine[1]).toMatchObject({
      clubName: 'Lions CC',
      matchId: 'm-1',
      title: 'Earlier',
      state: 'waiting',
      destination: 'Lions page',
      destinationKind: 'page',
      stopRequested: false,
      fans: { viewers: 12 },
    });
    const text = JSON.stringify(res.body);
    expect(text).not.toContain(older.token);
    expect(text).not.toContain('secret-key');
    expect(text).not.toContain('Go Lions');

    const person = await createUser(t);
    const refused = await t.http
      .get('/v1/admin/streams')
      .set(person.auth)
      .expect(403);
    expect(refused.body.code).toBe('PLATFORM_PERMISSION_REQUIRED');
    await t.http.get('/v1/admin/streams').expect(401);
  });

  it('owners and support stop a stream (logged); billing admins cannot', async () => {
    const { club, make } = await setUp();
    const cam = await make({ title: 'Lions v Kings' });
    const billing = await createUser(t, { platformRole: 'billing' });
    const support = await createUser(t, { platformRole: 'support' });

    await t.http
      .post(`/v1/admin/streams/${cam.id}/stop`)
      .set(billing.auth)
      .expect(403);
    const res = await t.http
      .post(`/v1/admin/streams/${cam.id}/stop`)
      .set(support.auth)
      .expect(200);
    // Stopping ends the link at once (end_stale_streams).
    expect(res.body).toMatchObject({
      id: cam.id,
      clubName: 'Lions CC',
      stopRequested: true,
      state: 'ended',
    });
    expect(Date.now() - Date.parse(res.body.endedAt)).toBeLessThan(10_000);
    const [log] = await t.db
      .select()
      .from(adminActions)
      .where(eq(adminActions.targetId, cam.id));
    expect(log).toMatchObject({
      actor: support.id,
      action: 'stream.stop',
      targetType: 'stream',
      targetName: 'Lions v Kings',
      summary: 'Asked the camera to stop streaming',
    });
    // The camera page is told the link ended.
    expect(
      (
        await t.http
          .post('/v1/public/cameras/report')
          .send({ token: cam.token, state: 'live' })
          .expect(200)
      ).body,
    ).toEqual({ state: 'ended', stop: true, device: null });

    await t.settle();
    expect(stopped).toEqual([
      { cameraId: cam.id, clubId: club.id, reason: 'admin' },
    ]);

    const owner = await createUser(t, { platformRole: 'owner' });
    const missing = await t.http
      .post(`/v1/admin/streams/${randomUUID()}/stop`)
      .set(owner.auth)
      .expect(404);
    expect(missing.body.code).toBe('STREAM_NOT_FOUND');
    const bad = await t.http
      .post('/v1/admin/streams/not-a-uuid/stop')
      .set(owner.auth)
      .expect(400);
    expect(bad.body.code).toBe('INVALID_ID');
  });
});
