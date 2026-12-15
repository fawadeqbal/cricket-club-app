import { createHash, randomUUID } from 'node:crypto';
import { eq } from 'drizzle-orm';
import {
  appSettings,
  liveCameras,
  matches,
  relayConfig,
  tournaments,
} from '../../src/database/schema/index.js';
import { createClub, createUser, type TestUser } from '../support/factories.js';
import { createTestApp, type TestApp } from '../support/test-app.js';

const shortOf = (id: string) => id.replace(/-/g, '').slice(0, 8);
const card = (score: string) => ({ summary: { a: { score, overs: '2.0' } } });

describe('cricket: public match pages (legacy public_match, public_recent, public_watch)', () => {
  let t: TestApp;
  let owner: TestUser;
  let proClubId: string;
  let freeClubId: string;

  const newMatch = async (
    clubId: string,
    values: Partial<typeof matches.$inferInsert> = {},
  ) => {
    const [m] = await t.db
      .insert(matches)
      .values({ clubId, teamA: 'Lions', teamB: 'Tigers', ...values })
      .returning();
    return m!;
  };

  beforeAll(async () => {
    t = await createTestApp();
    owner = await createUser(t);
    // On trial, so Pro: Live is part of the plan.
    proClubId = (
      await createClub(t, owner, {
        name: 'Lions CC',
        trialEndsAt: new Date(Date.now() + 7 * 86_400_000),
      })
    ).id;
    freeClubId = (await createClub(t, owner, { name: 'Kings CC' })).id;
  });
  afterAll(() => t.close());

  describe('a match page (public_match)', () => {
    it('shows a public match’s card by its short code, to anyone', async () => {
      const m = await newMatch(proClubId, {
        status: 'live',
        publicCard: card('45/2'),
      });
      const res = await t.http
        .get(`/v1/public/matches/${shortOf(m.id)}`)
        .expect(200);
      expect(res.body).toEqual({
        state: 'ok',
        id: m.id,
        code: shortOf(m.id),
        status: 'live',
        updatedAt: m.updatedAt.toISOString(),
        club: 'Lions CC',
        card: card('45/2'),
      });
      // Signed in makes no difference.
      const signedIn = await t.http
        .get(`/v1/public/matches/${shortOf(m.id)}`)
        .set(owner.auth)
        .expect(200);
      expect(signedIn.body.state).toBe('ok');
    });

    it('takes the code in capitals, with dashes, as a longer prefix or as the full id', async () => {
      const m = await newMatch(proClubId);
      for (const code of [
        shortOf(m.id).toUpperCase(),
        m.id.slice(0, 12),
        m.id,
        m.id.toUpperCase(),
      ]) {
        const res = await t.http.get(`/v1/public/matches/${code}`).expect(200);
        expect(res.body).toMatchObject({ state: 'ok', id: m.id, card: null });
      }
      // A full-length code must be the match's own id, not just share its start.
      const wrongEnd = m.id.slice(0, 35) + (m.id.endsWith('0') ? '1' : '0');
      expect(
        (await t.http.get(`/v1/public/matches/${wrongEnd}`).expect(200)).body,
      ).toEqual({ state: 'missing' });
    });

    it('two matches with the same short code: the older one, unless the full id is given', async () => {
      const older = 'abcdef12-0000-4000-8000-000000000001';
      const newer = 'abcdef12-0000-4000-8000-000000000002';
      await newMatch(proClubId, {
        id: newer,
        createdAt: new Date('2026-06-02T00:00:00Z'),
      });
      await newMatch(proClubId, {
        id: older,
        createdAt: new Date('2026-06-01T00:00:00Z'),
      });
      expect(
        (await t.http.get('/v1/public/matches/abcdef12').expect(200)).body.id,
      ).toBe(older);
      expect(
        (await t.http.get(`/v1/public/matches/${newer}`).expect(200)).body.id,
      ).toBe(newer);
    });

    it('a private match says only that it is private, and whose it is', async () => {
      const m = await newMatch(proClubId, {
        isPublic: false,
        publicCard: card('1/0'),
      });
      const res = await t.http
        .get(`/v1/public/matches/${shortOf(m.id)}`)
        .expect(200);
      expect(res.body).toEqual({ state: 'private', club: 'Lions CC' });
    });

    it('anything else is missing', async () => {
      for (const code of [
        '00000000',
        'nothing',
        'x'.repeat(65),
        randomUUID(),
      ]) {
        const res = await t.http.get(`/v1/public/matches/${code}`).expect(200);
        expect(res.body).toEqual({ state: 'missing' });
      }
    });
  });

  describe('recent cards (public_recent)', () => {
    it('public match and tournament cards changed since a time; nothing private, nothing without a card', async () => {
      const since = new Date(Date.now() - 60_000);
      const old = new Date(Date.now() - 3_600_000);
      const live = await newMatch(proClubId, {
        status: 'live',
        publicCard: card('10/0'),
      });
      const hidden = await newMatch(proClubId, {
        isPublic: false,
        publicCard: card('20/0'),
      });
      const noCard = await newMatch(proClubId);
      const stale = await newMatch(proClubId, {
        publicCard: card('30/0'),
        updatedAt: old,
      });
      const [cup] = await t.db
        .insert(tournaments)
        .values({
          clubId: proClubId,
          name: 'Ramzan Cup',
          isPublic: true,
          publicCard: { name: 'Ramzan Cup' },
        })
        .returning();
      const [secret] = await t.db
        .insert(tournaments)
        .values({
          clubId: proClubId,
          name: 'Practice Cup',
          publicCard: { name: 'Practice Cup' },
        })
        .returning();

      const res = await t.http
        .get(
          `/v1/public/recent?since=${encodeURIComponent(since.toISOString())}`,
        )
        .expect(200);
      const codes = res.body.map((r: { code: string }) => r.code);
      expect(res.body).toContainEqual({
        code: shortOf(live.id),
        kind: 'm',
        status: 'live',
        updatedAt: live.updatedAt.toISOString(),
        card: card('10/0'),
      });
      expect(res.body).toContainEqual({
        code: shortOf(cup!.id),
        kind: 't',
        status: null,
        updatedAt: cup!.updatedAt.toISOString(),
        card: { name: 'Ramzan Cup' },
      });
      for (const m of [hidden, noCard, stale])
        expect(codes).not.toContain(shortOf(m.id));
      expect(codes).not.toContain(shortOf(secret!.id));

      // An older `since` picks up the older card too.
      const wider = await t.http
        .get(
          `/v1/public/recent?since=${encodeURIComponent(new Date(old.getTime() - 1000).toISOString())}`,
        )
        .expect(200);
      expect(wider.body.map((r: { code: string }) => r.code)).toContain(
        shortOf(stale.id),
      );
    });

    it('needs a valid `since`', async () => {
      for (const q of ['', '?since=yesterday']) {
        const res = await t.http.get(`/v1/public/recent${q}`).expect(400);
        expect(res.body.code).toBe('VALIDATION_FAILED');
      }
    });
  });

  describe('the studio picture (public_watch)', () => {
    const RELAY = 'https://relay.example.com/';
    const nothing = { whep: null, showing: null };
    const whepFor = (token: string) =>
      `https://relay.example.com/watch_${createHash('sha256')
        .update(token)
        .digest('hex')
        .slice(0, 16)}/whep`;
    const watch = async (code: string) =>
      (await t.http.get(`/v1/public/watch/${code}`).expect(200)).body;
    const camera = async (
      clubId: string,
      matchId: string,
      values: Partial<typeof liveCameras.$inferInsert> = {},
    ) => {
      const token = `cam-${randomUUID()}`;
      await t.db.insert(liveCameras).values({
        clubId,
        matchId,
        token,
        state: 'live',
        studio: {
          web: 'sending',
          at: new Date().toISOString(),
          background: 'score',
        },
        ...values,
      });
      return token;
    };

    beforeAll(async () => {
      await t.db
        .update(relayConfig)
        .set({ url: RELAY, studio: true })
        .where(eq(relayConfig.id, 1));
    });

    it('while the studio sends a public match’s camera: the relay address (never the camera token) and what it shows', async () => {
      const m = await newMatch(proClubId);
      const token = await camera(proClubId, m.id);
      const res = await watch(shortOf(m.id));
      expect(res).toEqual({ whep: whepFor(token), showing: 'score' });
      expect(JSON.stringify(res)).not.toContain(token);
      expect(await watch(m.id)).toEqual(res);
    });

    it('the newest camera that is sending wins; "output" counts when "web" is not set', async () => {
      const m = await newMatch(proClubId);
      await camera(proClubId, m.id, {
        createdAt: new Date(Date.now() - 60_000),
      });
      const newest = await camera(proClubId, m.id, {
        studio: { output: 'sending', at: new Date().toISOString() },
      });
      expect(await watch(shortOf(m.id))).toEqual({
        whep: whepFor(newest),
        showing: null,
      });
    });

    it('nothing when the studio stopped reporting, stopped sending, or the camera can no longer stream', async () => {
      const cases: Partial<typeof liveCameras.$inferInsert>[] = [
        {
          studio: {
            web: 'sending',
            at: new Date(Date.now() - 60_000).toISOString(),
          },
        },
        {
          studio: {
            web: 'idle',
            output: 'sending',
            at: new Date().toISOString(),
          },
        },
        { studio: {} },
        { state: 'ended' },
        { stopRequested: true },
        // The scorer switched the website's video off during the live.
        { websiteOn: false },
        { endAt: new Date(Date.now() - 60_000) },
        { createdAt: new Date(Date.now() - 2 * 86_400_000) },
      ];
      for (const values of cases) {
        const m = await newMatch(proClubId);
        await camera(proClubId, m.id, values);
        expect(await watch(shortOf(m.id))).toEqual(nothing);
      }
    });

    it('nothing on any club while the platform has website video off', async () => {
      const m = await newMatch(proClubId);
      const token = await camera(proClubId, m.id);
      await t.db.update(appSettings).set({ websiteVideoOn: false });
      try {
        expect(await watch(shortOf(m.id))).toEqual(nothing);
      } finally {
        await t.db.update(appSettings).set({ websiteVideoOn: true });
      }
      expect((await watch(shortOf(m.id))).whep).toBe(whepFor(token));
    });

    it('a club without Live shows it only while its stream is on air (up to 6 hours)', async () => {
      const off = await newMatch(freeClubId);
      await camera(freeClubId, off.id);
      expect(await watch(shortOf(off.id))).toEqual(nothing);

      const onAir = await newMatch(freeClubId);
      const token = await camera(freeClubId, onAir.id, {
        liveSince: new Date(Date.now() - 3_600_000),
      });
      expect(await watch(shortOf(onAir.id))).toEqual({
        whep: whepFor(token),
        showing: 'score',
      });

      const tooLong = await newMatch(freeClubId);
      await camera(freeClubId, tooLong.id, {
        liveSince: new Date(Date.now() - 7 * 3_600_000),
      });
      expect(await watch(shortOf(tooLong.id))).toEqual(nothing);
    });

    it('nothing for private or unknown matches, or when the studio is off', async () => {
      const hidden = await newMatch(proClubId, { isPublic: false });
      await camera(proClubId, hidden.id);
      expect(await watch(shortOf(hidden.id))).toEqual(nothing);
      expect(await watch('00000000')).toEqual(nothing);
      expect(await watch('x'.repeat(65))).toEqual(nothing);

      const m = await newMatch(proClubId);
      await camera(proClubId, m.id);
      await t.db
        .update(relayConfig)
        .set({ studio: false })
        .where(eq(relayConfig.id, 1));
      expect(await watch(shortOf(m.id))).toEqual(nothing);
      await t.db
        .update(relayConfig)
        .set({ studio: true, url: '' })
        .where(eq(relayConfig.id, 1));
      expect(await watch(shortOf(m.id))).toEqual(nothing);
      await t.db
        .update(relayConfig)
        .set({ url: RELAY })
        .where(eq(relayConfig.id, 1));
      expect((await watch(shortOf(m.id))).whep).toEqual(expect.any(String));
    });
  });
});
