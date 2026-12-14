import { Injectable } from '@nestjs/common';
import { and, asc, eq, gt, inArray, isNotNull, isNull, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  clubs,
  fbConfig,
  fbExtraLives,
  fbJobs,
  fbLives,
  fbPages,
  liveCameras,
  liveDestinations,
  relayConfig,
} from '../../database/schema/index.js';

export type CameraRow = typeof liveCameras.$inferSelect;
export type DestinationRow = typeof liveDestinations.$inferSelect;
export type LiveRow = typeof fbLives.$inferSelect;
export type ExtraLiveRow = typeof fbExtraLives.$inferSelect;
export type PageRow = typeof fbPages.$inferSelect;
export type JobRow = typeof fbJobs.$inferSelect;

export const DEFAULT_GRAPH = 'https://graph.facebook.com/v26.0';

/** A queued Graph call (fb_private.jobs), as fb_private.call() wrote it. */
export interface NewJob {
  key: string | null;
  clubId: string;
  pageId: string;
  method: 'GET' | 'POST';
  path: string;
  params: Record<string, unknown>;
  after: string | null;
  ctx: Record<string, unknown>;
}

export interface ClaimedJobRow {
  id: string;
  clubId: string;
  pageId: string;
  method: string;
  path: string;
  params: Record<string, unknown>;
}

/**
 * Queries shared by the facebook services: fb_private.config, pages, lives,
 * extra lives and the jobs queue, plus the reads (and the few legacy writes)
 * of the live area's tables (live_cameras, live_destinations, relay config).
 */
@Injectable()
export class FbRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  // ------------------------------------------------------------ config

  async graphBase(db: DbOrTx = this.db): Promise<string> {
    const [row] = await db
      .select({ graph: fbConfig.graph })
      .from(fbConfig)
      .where(eq(fbConfig.id, 1))
      .limit(1);
    return row?.graph || DEFAULT_GRAPH;
  }

  async usage(): Promise<{
    usage: unknown;
    usageAt: Date | null;
    busyUntil: Date | null;
  } | null> {
    const [row] = await this.db
      .select({
        usage: fbConfig.usage,
        usageAt: fbConfig.usageAt,
        busyUntil: fbConfig.busyUntil,
      })
      .from(fbConfig)
      .where(eq(fbConfig.id, 1))
      .limit(1);
    return row ?? null;
  }

  /** fb_private.note_usage: skipped when another call is saving it at the same moment. */
  async noteUsage(app: unknown, buc: unknown, busy: boolean): Promise<void> {
    const has = (v: unknown) => v !== undefined && v !== null;
    if (has(app) || has(buc)) {
      const patch = {
        ...(has(app) ? { app } : {}),
        ...(has(buc) ? { buc } : {}),
      };
      await this.db.execute(sql`
        update fb_private.config
           set usage = coalesce(usage, '{}'::jsonb) || ${JSON.stringify(patch)}::jsonb,
               usage_at = now()
         where id = (select id from fb_private.config where id = 1 for update skip locked)`);
    }
    if (busy) {
      await this.db.execute(sql`
        update fb_private.config set busy_until = now() + interval '5 minutes'
         where id = (select id from fb_private.config where id = 1 for update skip locked)`);
    }
  }

  /** fb_private.accounts_on: the accounts service asked within the last 30 s. */
  async accountsOn(): Promise<boolean> {
    const [row] = await this.db
      .select({
        on: sql<boolean>`coalesce(${relayConfig.accountsSeenAt} > now() - interval '30 seconds', false)`,
      })
      .from(relayConfig)
      .where(eq(relayConfig.id, 1))
      .limit(1);
    return row?.on === true;
  }

  async touchAccounts(): Promise<void> {
    await this.db
      .update(relayConfig)
      .set({ accountsSeenAt: sql`now()` })
      .where(eq(relayConfig.id, 1));
  }

  /** relay_private.config.studio: whether the relay's studio is on. */
  async studioOn(): Promise<boolean> {
    const [row] = await this.db
      .select({ studio: relayConfig.studio })
      .from(relayConfig)
      .where(eq(relayConfig.id, 1))
      .limit(1);
    return row?.studio === true;
  }

  // ------------------------------------------------------------- pages

  async page(
    clubId: string,
    pageId: string | null | undefined,
    db: DbOrTx = this.db,
  ): Promise<PageRow | null> {
    if (!pageId) return null;
    const [row] = await db
      .select()
      .from(fbPages)
      .where(and(eq(fbPages.clubId, clubId), eq(fbPages.pageId, pageId)))
      .limit(1);
    return row ?? null;
  }

  async pageToken(
    clubId: string,
    pageId: string | null | undefined,
  ): Promise<string | null> {
    return (await this.page(clubId, pageId))?.token ?? null;
  }

  /** The page's kind and the audience its destination goes live for (live_params, after_live_made). */
  async pageAudience(
    clubId: string,
    pageId: string,
  ): Promise<{ kind: string; audience: string } | null> {
    const [row] = await this.db
      .select({
        kind: fbPages.kind,
        audience: sql<string>`coalesce(${liveDestinations.audience}, 'public')`,
      })
      .from(fbPages)
      .leftJoin(
        liveDestinations,
        and(
          eq(liveDestinations.clubId, fbPages.clubId),
          eq(liveDestinations.fbPageId, fbPages.pageId),
        ),
      )
      .where(and(eq(fbPages.clubId, clubId), eq(fbPages.pageId, pageId)))
      .limit(1);
    return row ?? null;
  }

  /** As pageAudience, found by page and token (legacy new_live). */
  async pageAudienceByToken(
    pageId: string,
    token: string,
  ): Promise<{ kind: string; audience: string } | null> {
    const [row] = await this.db
      .select({
        kind: fbPages.kind,
        audience: sql<string>`coalesce(${liveDestinations.audience}, 'public')`,
      })
      .from(fbPages)
      .leftJoin(
        liveDestinations,
        and(
          eq(liveDestinations.clubId, fbPages.clubId),
          eq(liveDestinations.fbPageId, fbPages.pageId),
        ),
      )
      .where(and(eq(fbPages.pageId, pageId), eq(fbPages.token, token)))
      .limit(1);
    return row ?? null;
  }

  /**
   * fb_private.forget_page: a removed destination's token goes too. Runs
   * after the deletion commits, so a token saved again since (the page
   * connected again) stays.
   */
  async deletePage(
    clubId: string,
    pageId: string,
    db: DbOrTx = this.db,
  ): Promise<number> {
    const { rows } = await db.execute<{ page_id: string }>(sql`
      delete from fb_private.pages p
       where p.club_id = ${clubId} and p.page_id = ${pageId}
         and not exists (select 1 from public.live_destinations d
                          where d.club_id = p.club_id and d.fb_page_id = p.page_id)
      returning p.page_id`);
    return rows.length;
  }

  /** login_watch: every connected profile (their logins run out). */
  profilePages(): Promise<PageRow[]> {
    return this.db.select().from(fbPages).where(eq(fbPages.kind, 'profile'));
  }

  // ---------------------------------------------- cameras, destinations

  async camera(id: string): Promise<CameraRow | null> {
    const [row] = await this.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.id, id))
      .limit(1);
    return row ?? null;
  }

  async cameraByToken(token: string): Promise<CameraRow | null> {
    const [row] = await this.db
      .select()
      .from(liveCameras)
      .where(eq(liveCameras.token, token))
      .limit(1);
    return row ?? null;
  }

  async clubName(clubId: string): Promise<string | null> {
    const [row] = await this.db
      .select({ name: clubs.name })
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    return row?.name ?? null;
  }

  async destination(id: string): Promise<DestinationRow | null> {
    const [row] = await this.db
      .select()
      .from(liveDestinations)
      .where(eq(liveDestinations.id, id))
      .limit(1);
    return row ?? null;
  }

  async destinationInClub(
    id: string,
    clubId: string,
  ): Promise<DestinationRow | null> {
    const [row] = await this.db
      .select()
      .from(liveDestinations)
      .where(
        and(eq(liveDestinations.id, id), eq(liveDestinations.clubId, clubId)),
      )
      .limit(1);
    return row ?? null;
  }

  async destinationsInClub(
    ids: string[],
    clubId: string,
  ): Promise<DestinationRow[]> {
    if (!ids.length) return [];
    return this.db
      .select()
      .from(liveDestinations)
      .where(
        and(
          inArray(liveDestinations.id, ids),
          eq(liveDestinations.clubId, clubId),
        ),
      );
  }

  /** fb_private.record_check: keeps what Facebook just said about a place going live. */
  async recordCheck(
    clubId: string,
    pageId: string,
    verdict: Record<string, unknown>,
  ): Promise<void> {
    await this.db.execute(sql`
      update public.live_destinations d
         set live_check = ${JSON.stringify(verdict)}::jsonb
                          || case when d.followers is not null and ${verdict.reason ?? null}::text = 'followers'
                                  then jsonb_build_object('n', d.followers) else '{}'::jsonb end,
             updated_at = now()
       where d.club_id = ${clubId} and d.fb_page_id = ${pageId}`);
  }

  /** What a profile's videos can really be seen by (after_cap, read_cap). */
  async setCap(
    clubId: string,
    pageId: string,
    cap: string | null,
  ): Promise<void> {
    await this.db
      .update(liveDestinations)
      .set({ cap })
      .where(
        and(
          eq(liveDestinations.clubId, clubId),
          eq(liveDestinations.fbPageId, pageId),
        ),
      );
  }

  /**
   * fb_private.place: changes one place's state on the camera row
   * (live_cameras.lives, keyed by destination id), only when it changes.
   * Keys set to null are dropped.
   */
  async place(
    cameraId: string,
    dest: string | null | undefined,
    patch: Record<string, unknown>,
  ): Promise<void> {
    if (!dest) return;
    const p = JSON.stringify(patch);
    await this.db.execute(sql`
      update public.live_cameras
         set lives = coalesce(lives, '{}'::jsonb)
                     || jsonb_build_object(${dest}::text,
                          jsonb_strip_nulls(coalesce(lives -> ${dest}::text, '{}'::jsonb) || ${p}::jsonb)),
             updated_at = now()
       where id = ${cameraId}
         and coalesce(lives -> ${dest}::text, '{}'::jsonb)
             is distinct from jsonb_strip_nulls(coalesce(lives -> ${dest}::text, '{}'::jsonb) || ${p}::jsonb)`);
  }

  /** relay_report: what the relay says it is doing for a camera (live_cameras.relay). */
  async setRelay(
    cameraId: string,
    relay: Record<string, unknown>,
  ): Promise<void> {
    await this.db
      .update(liveCameras)
      .set({ relay })
      .where(eq(liveCameras.id, cameraId));
  }

  // ------------------------------------------------------------- lives

  async live(cameraId: string): Promise<LiveRow | null> {
    const [row] = await this.db
      .select()
      .from(fbLives)
      .where(eq(fbLives.cameraId, cameraId))
      .limit(1);
    return row ?? null;
  }

  async extraLive(
    cameraId: string,
    pageId: string,
  ): Promise<ExtraLiveRow | null> {
    const [row] = await this.db
      .select()
      .from(fbExtraLives)
      .where(
        and(
          eq(fbExtraLives.cameraId, cameraId),
          eq(fbExtraLives.pageId, pageId),
        ),
      )
      .limit(1);
    return row ?? null;
  }

  async openExtraLives(cameraId: string): Promise<ExtraLiveRow[]> {
    return this.db
      .select()
      .from(fbExtraLives)
      .where(
        and(
          eq(fbExtraLives.cameraId, cameraId),
          isNotNull(fbExtraLives.liveId),
          isNull(fbExtraLives.endedAt),
        ),
      );
  }

  /** fb_private.note: the camera's last Facebook error. */
  async note(cameraId: string, error: string): Promise<void> {
    await this.db
      .insert(fbLives)
      .values({ cameraId, error, errorAt: sql`now()` })
      .onConflictDoUpdate({
        target: fbLives.cameraId,
        set: { error, errorAt: sql`now()` },
      });
  }

  /** fb_private.extra_note, the extra_lives part. */
  async extraNote(
    cameraId: string,
    dest: string | null,
    pageId: string,
    error: string,
    kind: string | null,
  ): Promise<void> {
    await this.db
      .insert(fbExtraLives)
      .values({
        cameraId,
        destinationId: dest,
        pageId,
        error,
        errorAt: sql`now()`,
        errorKind: kind,
      })
      .onConflictDoUpdate({
        target: [fbExtraLives.cameraId, fbExtraLives.pageId],
        set: { error, errorAt: sql`now()`, errorKind: kind },
      });
  }

  async bumpLiveBusy(cameraId: string): Promise<number> {
    const [row] = await this.db
      .update(fbLives)
      .set({ busyCount: sql`${fbLives.busyCount} + 1` })
      .where(eq(fbLives.cameraId, cameraId))
      .returning({ n: fbLives.busyCount });
    return row?.n ?? 0;
  }

  async resetLiveBusy(cameraId: string): Promise<void> {
    await this.db
      .update(fbLives)
      .set({ busyCount: 0 })
      .where(eq(fbLives.cameraId, cameraId));
  }

  async bumpExtraBusy(cameraId: string, pageId: string): Promise<number> {
    const [row] = await this.db
      .update(fbExtraLives)
      .set({ busyCount: sql`${fbExtraLives.busyCount} + 1` })
      .where(
        and(
          eq(fbExtraLives.cameraId, cameraId),
          eq(fbExtraLives.pageId, pageId),
        ),
      )
      .returning({ n: fbExtraLives.busyCount });
    return row?.n ?? 0;
  }

  async resetExtraBusy(cameraId: string, pageId: string): Promise<void> {
    await this.db
      .update(fbExtraLives)
      .set({ busyCount: 0 })
      .where(
        and(
          eq(fbExtraLives.cameraId, cameraId),
          eq(fbExtraLives.pageId, pageId),
        ),
      );
  }

  /** after_live_made, main place: the new video replaces what the camera had. */
  async liveMade(
    cameraId: string,
    pageId: string,
    liveId: string | null,
    streamUrl: string | null,
  ): Promise<void> {
    const fresh = {
      pageId,
      liveId,
      streamUrl,
      createdAt: sql`now()`,
      endedAt: null,
      error: null,
      errorAt: null,
      permalink: null,
      commentId: null,
      checkedAt: sql`now()`,
      busyCount: 0,
    };
    await this.db
      .insert(fbLives)
      .values({ cameraId, ...fresh })
      .onConflictDoUpdate({ target: fbLives.cameraId, set: fresh });
  }

  /** after_live_made, another place. */
  async extraLiveMade(
    cameraId: string,
    dest: string | null,
    pageId: string,
    liveId: string | null,
    streamUrl: string | null,
  ): Promise<void> {
    const fresh = {
      destinationId: dest,
      liveId,
      streamUrl,
      permalink: null,
      commentId: null,
      createdAt: sql`now()`,
      checkedAt: sql`now()`,
      endedAt: null,
      error: null,
      errorAt: null,
      errorKind: null,
      busyCount: 0,
    };
    await this.db
      .insert(fbExtraLives)
      .values({ cameraId, pageId, ...fresh })
      .onConflictDoUpdate({
        target: [fbExtraLives.cameraId, fbExtraLives.pageId],
        set: fresh,
      });
  }

  /** after_live_status: checked now; a new address when Facebook gave one; ended when gone. */
  async liveChecked(
    cameraId: string,
    liveId: string,
    streamUrl: string | null,
    gone: boolean,
  ): Promise<void> {
    await this.db
      .update(fbLives)
      .set({
        checkedAt: sql`now()`,
        streamUrl: sql`coalesce(${streamUrl}::text, stream_url)`,
        endedAt: gone ? sql`now()` : sql`ended_at`,
      })
      .where(
        and(
          eq(fbLives.cameraId, cameraId),
          eq(fbLives.liveId, liveId),
          isNull(fbLives.endedAt),
        ),
      );
  }

  async extraLiveChecked(
    cameraId: string,
    pageId: string,
    liveId: string,
    streamUrl: string | null,
    gone: boolean,
  ): Promise<void> {
    await this.db
      .update(fbExtraLives)
      .set({
        checkedAt: sql`now()`,
        streamUrl: sql`coalesce(${streamUrl}::text, stream_url)`,
        endedAt: gone ? sql`now()` : sql`ended_at`,
      })
      .where(
        and(
          eq(fbExtraLives.cameraId, cameraId),
          eq(fbExtraLives.pageId, pageId),
          eq(fbExtraLives.liveId, liveId),
          isNull(fbExtraLives.endedAt),
        ),
      );
  }

  async setPermalink(
    main: boolean,
    cameraId: string,
    pageId: string | null,
    url: string,
  ): Promise<void> {
    if (main) {
      await this.db
        .update(fbLives)
        .set({ permalink: url })
        .where(eq(fbLives.cameraId, cameraId));
    } else if (pageId) {
      await this.db
        .update(fbExtraLives)
        .set({ permalink: url })
        .where(
          and(
            eq(fbExtraLives.cameraId, cameraId),
            eq(fbExtraLives.pageId, pageId),
          ),
        );
    }
  }

  async setCommentId(
    main: boolean,
    cameraId: string,
    pageId: string | null,
    commentId: string,
  ): Promise<void> {
    if (main) {
      await this.db
        .update(fbLives)
        .set({ commentId })
        .where(eq(fbLives.cameraId, cameraId));
    } else if (pageId) {
      await this.db
        .update(fbExtraLives)
        .set({ commentId })
        .where(
          and(
            eq(fbExtraLives.cameraId, cameraId),
            eq(fbExtraLives.pageId, pageId),
          ),
        );
    }
  }

  async endLiveRow(cameraId: string): Promise<void> {
    await this.db
      .update(fbLives)
      .set({ endedAt: sql`now()` })
      .where(eq(fbLives.cameraId, cameraId));
  }

  async endExtraLiveRow(cameraId: string, pageId: string): Promise<void> {
    await this.db
      .update(fbExtraLives)
      .set({ endedAt: sql`now()` })
      .where(
        and(
          eq(fbExtraLives.cameraId, cameraId),
          eq(fbExtraLives.pageId, pageId),
        ),
      );
  }

  /** relay_report('retrying'): Facebook's reason when it said no in the last 2 minutes. */
  async recentLiveError(cameraId: string): Promise<string | null> {
    const [row] = await this.db
      .select({ error: fbLives.error })
      .from(fbLives)
      .where(
        and(
          eq(fbLives.cameraId, cameraId),
          gt(fbLives.errorAt, sql`now() - interval '2 minutes'`),
        ),
      )
      .limit(1);
    return row?.error ?? null;
  }

  async clearLiveError(cameraId: string): Promise<void> {
    await this.db
      .update(fbLives)
      .set({ error: null, errorAt: null })
      .where(and(eq(fbLives.cameraId, cameraId), isNotNull(fbLives.error)));
  }

  /** Lets the next relay poll ask Facebook again straight away (legacy camera_retry's fb part). */
  async clearErrors(cameraId: string): Promise<void> {
    await this.db
      .update(fbLives)
      .set({ errorAt: null })
      .where(eq(fbLives.cameraId, cameraId));
    await this.db
      .update(fbExtraLives)
      .set({ errorAt: null, errorKind: null })
      .where(eq(fbExtraLives.cameraId, cameraId));
  }

  /** Cameras with a video still open on Facebook, made in the last 12 hours (sweep_lives). */
  async camerasWithOpenLives(): Promise<CameraRow[]> {
    const rows = await this.db.execute<{ camera_id: string }>(sql`
      select distinct camera_id from (
        select camera_id, created_at from fb_private.lives
         where live_id is not null and ended_at is null
        union all
        select camera_id, created_at from fb_private.extra_lives
         where live_id is not null and ended_at is null
      ) l
      where l.created_at > now() - interval '12 hours'`);
    const ids = rows.rows.map((r) => r.camera_id);
    if (!ids.length) return [];
    return this.db
      .select()
      .from(liveCameras)
      .where(inArray(liveCameras.id, ids))
      .orderBy(asc(liveCameras.createdAt));
  }

  // -------------------------------------------------------------- jobs

  /** One open job per key: a step asked for on every relay poll is queued once. */
  async queueJob(job: NewJob): Promise<void> {
    await this.db
      .insert(fbJobs)
      .values(job)
      .onConflictDoNothing({
        target: fbJobs.key,
        where: sql`state <> 'done' and key is not null`,
      });
  }

  /** fb_private.finish, the update: the answer is stored, once. */
  async finishJob(
    id: bigint,
    status: number,
    body: unknown,
  ): Promise<JobRow | null> {
    const [row] = await this.db
      .update(fbJobs)
      .set({
        state: 'done',
        status,
        body: body ?? null,
        doneAt: sql`now()`,
      })
      .where(and(eq(fbJobs.id, id), eq(fbJobs.state, 'running')))
      .returning();
    return row ?? null;
  }

  async noteJob(id: bigint, note: string): Promise<void> {
    await this.db.update(fbJobs).set({ note }).where(eq(fbJobs.id, id));
  }

  /** Given up on: tried three times with no answer. */
  async stuckJobs(limit: number): Promise<bigint[]> {
    const rows = await this.db
      .select({ id: fbJobs.id })
      .from(fbJobs)
      .where(
        and(
          eq(fbJobs.state, 'running'),
          sql`${fbJobs.claimedAt} < now() - interval '60 seconds'`,
          sql`${fbJobs.attempts} >= 3`,
        ),
      )
      .limit(limit);
    return rows.map((r) => r.id);
  }

  async deleteOldJobs(limit: number): Promise<void> {
    await this.db.execute(sql`
      delete from fb_private.jobs where id in (
        select id from fb_private.jobs
         where state = 'done' and done_at < now() - interval '1 day' limit ${limit})`);
  }

  /** Up to [limit] jobs for the accounts service: queued ones, or running ones nobody answered for a minute. */
  async claimJobs(limit: number): Promise<ClaimedJobRow[]> {
    const res = await this.db.execute<{
      id: string;
      club_id: string;
      page_id: string;
      method: string;
      path: string;
      params: Record<string, unknown>;
    }>(sql`
      with picked as (
        select id from fb_private.jobs
         where state = 'queued' or (state = 'running' and claimed_at < now() - interval '60 seconds')
         order by id
         limit ${limit}
         for update skip locked
      )
      update fb_private.jobs x set state = 'running', claimed_at = now(), attempts = x.attempts + 1
        from picked where x.id = picked.id
      returning x.id, x.club_id, x.page_id, x.method, x.path, x.params`);
    return res.rows
      .map((r) => ({
        id: String(r.id),
        clubId: r.club_id,
        pageId: r.page_id,
        method: r.method,
        path: r.path,
        params: r.params ?? {},
      }))
      .sort((a, b) => (BigInt(a.id) < BigInt(b.id) ? -1 : 1));
  }
}
