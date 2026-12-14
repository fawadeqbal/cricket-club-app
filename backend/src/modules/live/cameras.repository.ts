import { Injectable } from '@nestjs/common';
import {
  and,
  asc,
  desc,
  eq,
  gte,
  inArray,
  isNotNull,
  ne,
  or,
  sql,
} from 'drizzle-orm';
import type { PgUpdateSetSource } from 'drizzle-orm/pg-core';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  clubs,
  fbExtraLives,
  fbLives,
  liveCameras,
  liveDestinations,
} from '../../database/schema/index.js';
import { type CameraRow, DAY_MS } from './live.rules.js';

export type NewCamera = typeof liveCameras.$inferInsert;
export type CameraChanges = Partial<
  Omit<NewCamera, 'id' | 'clubId' | 'createdAt' | 'createdBy'>
>;

/** A camera link with the name and kind of its main destination (PostgREST's `dest:live_destinations(kind, name)`). */
export interface CameraWithDest {
  camera: CameraRow;
  destKind: string | null;
  destName: string | null;
}

/**
 * camera_usable's checks that need no plan, as SQL: not ended or stopped,
 * before its end time, made or used within a day, and a camera or the
 * scorer's phone heard from in the last 2 hours (see `usableBasics`).
 */
export const usableBasicsSql = sql`(${liveCameras.state} <> 'ended' and not ${liveCameras.stopRequested}
  and (${liveCameras.endAt} is null or ${liveCameras.endAt} > now())
  and greatest(${liveCameras.createdAt}, coalesce(${liveCameras.cameraSeenAt}, ${liveCameras.createdAt})) > now() - interval '1 day'
  and greatest(${liveCameras.createdAt}, ${liveCameras.liveSince}, ${liveCameras.cameraSeenAt}, ${liveCameras.directorSeenAt}) > now() - interval '2 hours')`;

/** A time the studio or relay noted on a link, or null when it isn't one (legacy relay_private.at_or_null). */
const noteTime = (note: typeof liveCameras.studio | typeof liveCameras.relay) =>
  sql`case when pg_input_is_valid(${note} ->> 'at', 'timestamptz') then (${note} ->> 'at')::timestamptz end`;

/**
 * Stopping a link ends it at once (legacy trigger live_cameras_stopped): when
 * a change turns `stopRequested` on and leaves the link not ended, its state
 * becomes ended and its end time now, unless it already has one. SQL, so it
 * compares with the row as it is, as the trigger did.
 */
function endedWhenStopped(
  set: CameraChanges,
): PgUpdateSetSource<typeof liveCameras> {
  const state =
    set.state !== undefined
      ? sql`${set.state}::text`
      : sql`${liveCameras.state}`;
  const endedAt =
    set.endedAt !== undefined
      ? sql`${set.endedAt}::timestamptz`
      : sql`${liveCameras.endedAt}`;
  const stops = sql`(not ${liveCameras.stopRequested} and ${state} <> 'ended')`;
  return {
    ...set,
    state: sql<string>`case when ${stops} then 'ended' else ${state} end`,
    endedAt: sql<Date | null>`case when ${stops} then coalesce(${endedAt}, now()) else ${endedAt} end`,
  };
}

/** Queries for live_cameras (camera links). */
@Injectable()
export class CamerasRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  private withDest(db: DbOrTx) {
    return db
      .select({
        camera: liveCameras,
        destKind: liveDestinations.kind,
        destName: liveDestinations.name,
      })
      .from(liveCameras)
      .leftJoin(
        liveDestinations,
        eq(liveDestinations.id, liveCameras.destinationId),
      );
  }

  /** Any club's link (the admin panel). */
  async findById(
    id: string,
    db: DbOrTx = this.db,
    lock = false,
  ): Promise<CameraRow | null> {
    const q = db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, id))
      .limit(1);
    const [row] = lock ? await q.for('update') : await q;
    return row ?? null;
  }

  async findInClub(
    id: string,
    clubId: string,
    db: DbOrTx = this.db,
    lock = false,
  ): Promise<CameraRow | null> {
    const q = db
      .select()
      .from(liveCameras)
      .where(and(eq(liveCameras.id, id), eq(liveCameras.clubId, clubId)))
      .limit(1);
    const [row] = lock ? await q.for('update') : await q;
    return row ?? null;
  }

  async findWithDest(
    id: string,
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<CameraWithDest | null> {
    const [row] = await this.withDest(db)
      .where(and(eq(liveCameras.id, id), eq(liveCameras.clubId, clubId)))
      .limit(1);
    return row ?? null;
  }

  async findByToken(
    token: string,
    db: DbOrTx = this.db,
    lock = false,
  ): Promise<CameraRow | null> {
    const q = db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.token, token))
      .limit(1);
    const [row] = lock ? await q.for('update') : await q;
    return row ?? null;
  }

  /** The link whose pairing code this is, while the code is still good. */
  async findByPairCode(code: string, db: DbOrTx): Promise<CameraRow | null> {
    const [row] = await db
      .select()
      .from(liveCameras)
      .where(
        and(
          eq(liveCameras.pairCode, code),
          sql`${liveCameras.pairUntil} > now()`,
        ),
      )
      .limit(1)
      .for('update');
    return row ?? null;
  }

  async findByDroneKey(
    key: string,
    db: DbOrTx = this.db,
  ): Promise<CameraRow | null> {
    const [row] = await db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.droneKey, key))
      .limit(1);
    return row ?? null;
  }

  /** A match's links, oldest first. */
  listForMatch(clubId: string, matchId: string): Promise<CameraWithDest[]> {
    return this.withDest(this.db)
      .where(
        and(eq(liveCameras.clubId, clubId), eq(liveCameras.matchId, matchId)),
      )
      .orderBy(asc(liveCameras.createdAt));
  }

  /** The match's newest link that isn't stopped or ended, made in the last day (the app's loadCameraLink). */
  async activeForMatch(
    clubId: string,
    matchId: string,
  ): Promise<CameraWithDest | null> {
    const [row] = await this.withDest(this.db)
      .where(
        and(
          eq(liveCameras.clubId, clubId),
          eq(liveCameras.matchId, matchId),
          eq(liveCameras.stopRequested, false),
          ne(liveCameras.state, 'ended'),
          gte(liveCameras.createdAt, new Date(Date.now() - DAY_MS)),
        ),
      )
      .orderBy(desc(liveCameras.createdAt))
      .limit(1);
    return row ?? null;
  }

  async insert(values: NewCamera, db: DbOrTx): Promise<CameraRow> {
    const [row] = await db.insert(liveCameras).values(values).returning();
    return row!;
  }

  async update(
    id: string,
    set: CameraChanges,
    db: DbOrTx = this.db,
  ): Promise<CameraRow | null> {
    const [row] = await db
      .update(liveCameras)
      .set(set.stopRequested === true ? endedWhenStopped(set) : set)
      .where(eq(liveCameras.id, id))
      .returning();
    return row ?? null;
  }

  /**
   * The links still open whose camera has been quiet for 2 minutes, locked
   * for the stale-link sweep. A link another request is changing right now is
   * skipped: the sweep looks again a minute later.
   */
  quietOpenLinks(tx: DbOrTx): Promise<CameraRow[]> {
    return tx
      .select()
      .from(liveCameras)
      .where(
        and(
          ne(liveCameras.state, 'ended'),
          sql`coalesce(${liveCameras.cameraSeenAt}, ${liveCameras.createdAt}) < now() - interval '2 minutes'`,
        ),
      )
      .orderBy(liveCameras.createdAt)
      .for('update', { skipLocked: true });
  }

  /**
   * Ends links left behind (legacy relay_private.end_stale_links). Their end
   * time is the last time anything was heard from or sent for them: made,
   * live, camera, scorer's phone, the studio's and relay's notes, or their
   * end time when it passed; never later than now.
   */
  async endStale(
    ids: string[],
    tx: DbOrTx,
  ): Promise<Pick<CameraRow, 'id' | 'clubId'>[]> {
    if (!ids.length) return [];
    return tx
      .update(liveCameras)
      .set({
        state: 'ended',
        endedAt: sql`coalesce(${liveCameras.endedAt}, least(now(), greatest(
          ${liveCameras.createdAt}, ${liveCameras.liveSince}, ${liveCameras.cameraSeenAt}, ${liveCameras.directorSeenAt},
          ${noteTime(liveCameras.studio)}, ${noteTime(liveCameras.relay)},
          case when ${liveCameras.endAt} <= now() then ${liveCameras.endAt} end)))`,
      })
      .where(and(inArray(liveCameras.id, ids), ne(liveCameras.state, 'ended')))
      .returning({ id: liveCameras.id, clubId: liveCameras.clubId });
  }

  async delete(id: string, clubId: string): Promise<CameraRow | null> {
    const [row] = await this.db
      .delete(liveCameras)
      .where(and(eq(liveCameras.id, id), eq(liveCameras.clubId, clubId)))
      .returning();
    return row ?? null;
  }

  /** Links that may be on air (studio_links), before the plan check. */
  onAirCandidates(db: DbOrTx = this.db): Promise<CameraRow[]> {
    return db
      .select()
      .from(liveCameras)
      .where(
        and(
          usableBasicsSql,
          or(isNotNull(liveCameras.onAirAt), isNotNull(liveCameras.liveSince)),
        ),
      )
      .orderBy(asc(liveCameras.createdAt));
  }

  /** The club camera's links (auto = true), newest first, before the plan check. */
  autoCandidates(clubId: string, db: DbOrTx): Promise<CameraRow[]> {
    return db
      .select()
      .from(liveCameras)
      .where(
        and(
          eq(liveCameras.clubId, clubId),
          eq(liveCameras.auto, true),
          usableBasicsSql,
        ),
      )
      .orderBy(desc(liveCameras.createdAt))
      .limit(20);
  }

  /** Writes the studio's report on the link (studio_report). */
  async setStudio(token: string, state: Record<string, unknown> | null) {
    await this.db
      .update(liveCameras)
      .set({
        studio: sql`coalesce(${state === null ? null : JSON.stringify(state)}::jsonb, '{}'::jsonb) || jsonb_build_object('at', now())`,
      })
      .where(eq(liveCameras.token, token));
  }

  /**
   * The scorer tapped Retry: Facebook places that failed are asked for again
   * (legacy camera_retry wrote fb_private.lives and extra_lives too).
   */
  async retry(id: string, db: DbOrTx): Promise<Date> {
    await db
      .update(fbLives)
      .set({ errorAt: null })
      .where(eq(fbLives.cameraId, id));
    await db
      .update(fbExtraLives)
      .set({ errorAt: null, errorKind: null })
      .where(eq(fbExtraLives.cameraId, id));
    const [row] = await db
      .update(liveCameras)
      .set({ retryAt: sql`now()` })
      .where(eq(liveCameras.id, id))
      .returning({ retryAt: liveCameras.retryAt });
    return row!.retryAt!;
  }

  /** Every club's links for the admin panel: on air first, newest first, 300 at most (admin_streams). */
  adminStreams(id?: string) {
    return this.db
      .select({
        camera: liveCameras,
        clubName: clubs.name,
        destName: liveDestinations.name,
        destKind: liveDestinations.kind,
      })
      .from(liveCameras)
      .innerJoin(clubs, eq(clubs.id, liveCameras.clubId))
      .leftJoin(
        liveDestinations,
        eq(liveDestinations.id, liveCameras.destinationId),
      )
      .where(id ? eq(liveCameras.id, id) : undefined)
      .orderBy(
        sql`(${liveCameras.state} = 'ended')`,
        sql`coalesce(${liveCameras.liveSince}, ${liveCameras.createdAt}) desc`,
      )
      .limit(300);
  }
}
