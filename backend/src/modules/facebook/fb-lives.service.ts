import { Injectable, Logger, type OnModuleInit } from '@nestjs/common';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { FbGraph } from './fb-graph.service.js';
import { FbFansRepository } from './fb-fans.repository.js';
import { type CameraRow, FbRepository } from './fb.repository.js';
import { usableBasics } from '../live/live.rules.js';
import {
  BUSY_ERROR,
  HOUR,
  type GraphResult,
  SECOND,
  MINUTE,
  absoluteLink,
  bool,
  busyText,
  busyWait,
  capOf,
  errorText,
  int,
  isBusy,
  left,
  liveVerdict,
  nowIso,
  profilePrivacy,
  trimSpaces,
  txt,
} from './fb-text.js';

const NOT_CONNECTED_MAIN =
  "The Facebook page isn't connected any more. Connect it again in More › Facebook live.";
const NOT_CONNECTED_EXTRA =
  "This page isn't connected any more. Connect it again in More › Facebook live.";
const OPEN_STATUSES = [
  'LIVE',
  'LIVE_STOPPED',
  'UNPUBLISHED',
  'SCHEDULED_LIVE',
  'SCHEDULED_UNPUBLISHED',
];

/**
 * The Facebook live videos of a camera link: the main place
 * (fb_private.lives) and up to two more (fb_private.extra_lives). Ports
 * live_target, extra_target, live_params, post_text, place, note,
 * extra_note, record_check, end_live, on_air and the after-steps live_made,
 * live_status, permalink, first_comment and cap.
 */
@Injectable()
export class FbLives implements OnModuleInit {
  private readonly logger = new Logger(FbLives.name);

  constructor(
    private readonly repo: FbRepository,
    private readonly comments: FbFansRepository,
    private readonly graph: FbGraph,
    private readonly entitlements: EntitlementsService,
  ) {}

  onModuleInit(): void {
    this.graph.onAfter('live_made', (ctx, r) => this.afterLiveMade(ctx, r));
    this.graph.onAfter('live_status', (ctx, r) => this.afterLiveStatus(ctx, r));
    this.graph.onAfter('permalink', (ctx, r) => this.afterPermalink(ctx, r));
    this.graph.onAfter('first_comment', (ctx, r) =>
      this.afterFirstComment(ctx, r),
    );
    this.graph.onAfter('cap', (ctx, r) => this.afterCap(ctx, r));
  }

  /**
   * public.camera_usable: not ended or stopped, not past its end time, seen in
   * the last day, a camera or the scorer's phone heard from in the last 2
   * hours (the live area's `usableBasics`), and the club has live streaming
   * (or the live started less than 6 hours ago).
   */
  async usable(c: CameraRow): Promise<boolean> {
    const now = Date.now();
    if (!usableBasics(c, now)) return false;
    if (await this.entitlements.has(c.clubId, 'liveStream')) return true;
    return !!c.liveSince && c.liveSince.getTime() > now - 6 * HOUR;
  }

  /** fb_private.place */
  place(
    cameraId: string,
    dest: string | null | undefined,
    patch: Record<string, unknown>,
  ): Promise<void> {
    return this.repo.place(cameraId, dest, patch);
  }

  /** fb_private.note */
  note(cameraId: string, error: string): Promise<void> {
    return this.repo.note(cameraId, left(error, 200));
  }

  /** fb_private.extra_note */
  async extraNote(
    cameraId: string,
    dest: string | null,
    pageId: string,
    error: string,
    kind: string | null = null,
  ): Promise<void> {
    await this.repo.extraNote(cameraId, dest, pageId, left(error, 200), kind);
    await this.place(cameraId, dest, {
      state: 'failed',
      error: left(error, 200),
      at: nowIso(),
    });
  }

  /** fb_private.post_text: the video's description, the scorer's post text, else as before. */
  async postText(c: CameraRow): Promise<string> {
    const text = trimSpaces(txt((c.post as any)?.text) ?? '');
    if (text) return text;
    const parts = [c.subtitle || null, await this.repo.clubName(c.clubId)];
    return parts.filter((p): p is string => p !== null).join(' · ');
  }

  /** fb_private.live_params: what a new live video is asked for with. */
  async liveParams(
    clubId: string,
    pageId: string,
    title: string | null,
    description: string | null,
  ): Promise<Record<string, unknown>> {
    const pa = await this.repo.pageAudience(clubId, pageId);
    const audience = pa?.audience ?? 'public';
    const params: Record<string, unknown> = {
      status: 'LIVE_NOW',
      title: left(title || 'Cricket live', 250),
      description: left(description ?? '', 1000),
    };
    if (pa?.kind === 'profile') params.privacy = profilePrivacy(audience);
    else if (audience === 'only_me') params.status = 'UNPUBLISHED';
    return params;
  }

  /**
   * fb_private.live_target: the camera's main place, the stream address to
   * send to, or null while there's none yet. Checked with Facebook at most
   * every 90 s; after a refusal, asked again after 30 s (busy: 2, 4, 8, 15 min).
   */
  async liveTarget(c: CameraRow, pageId: string): Promise<string | null> {
    if (!(await this.repo.page(c.clubId, pageId))) {
      await this.note(c.id, NOT_CONNECTED_MAIN);
      await this.place(c.id, c.destinationId, {
        state: 'failed',
        error: NOT_CONNECTED_MAIN,
        at: nowIso(),
      });
      return null;
    }
    const now = Date.now();
    let l = await this.repo.live(c.id);
    if (l?.liveId && !l.endedAt && l.pageId === pageId) {
      if (
        l.checkedAt &&
        l.checkedAt.getTime() > now - 90 * SECOND &&
        l.streamUrl
      )
        return l.streamUrl;
      await this.graph.call(
        c.clubId,
        pageId,
        'GET',
        l.liveId,
        { fields: 'status,secure_stream_url' },
        'live_status',
        { camera: c.id, page: pageId, live_id: l.liveId, main: true },
        `status:${c.id}`,
      );
      l = await this.repo.live(c.id);
      // Still taking it, or not checked yet: keep sending where we were.
      if (!l?.endedAt) return l?.streamUrl ?? null;
      // Facebook ended it (the camera was away too long): start another.
    }
    // Facebook said no a moment ago: don't spend another call on it yet.
    if (l?.errorAt) {
      const wait = BUSY_ERROR.test(l.error ?? '')
        ? busyWait(l.busyCount)
        : 30 * SECOND;
      if (l.errorAt.getTime() > now - wait) return null;
    }
    await this.graph.call(
      c.clubId,
      pageId,
      'POST',
      `${pageId}/live_videos`,
      await this.liveParams(c.clubId, pageId, c.title, await this.postText(c)),
      'live_made',
      { camera: c.id, page: pageId, dest: c.destinationId, main: true },
      `make:${c.id}`,
    );
    l = await this.repo.live(c.id);
    if (l?.liveId && !l.endedAt && l.pageId === pageId) return l.streamUrl;
    return null; // on its way: the next poll picks it up
  }

  /** fb_private.extra_target: another place of the camera, as liveTarget. */
  async extraTarget(
    c: CameraRow,
    dest: string,
    pageId: string,
  ): Promise<string | null> {
    if (!(await this.repo.page(c.clubId, pageId))) {
      await this.extraNote(c.id, dest, pageId, NOT_CONNECTED_EXTRA);
      return null;
    }
    const now = Date.now();
    let l = await this.repo.extraLive(c.id, pageId);
    if (l?.liveId && !l.endedAt) {
      // Asked at most every 90 s: each check is a call to Facebook.
      if (l.checkedAt && l.checkedAt.getTime() > now - 90 * SECOND)
        return l.streamUrl;
      await this.graph.call(
        c.clubId,
        pageId,
        'GET',
        l.liveId,
        { fields: 'status,secure_stream_url' },
        'live_status',
        { camera: c.id, page: pageId, live_id: l.liveId, main: false },
        `status:${c.id}:${pageId}`,
      );
      l = await this.repo.extraLive(c.id, pageId);
      if (!l?.endedAt) return l?.streamUrl ?? null;
    }
    // Facebook said no a while ago: wait before asking again, longer when the
    // page or profile can't go live at all yet (Retry asks straight away).
    if (l?.errorAt) {
      const wait =
        l.errorKind === 'eligibility'
          ? 10 * MINUTE
          : BUSY_ERROR.test(l.error ?? '')
            ? busyWait(l.busyCount)
            : 30 * SECOND;
      if (l.errorAt.getTime() > now - wait) return null;
    }
    await this.graph.call(
      c.clubId,
      pageId,
      'POST',
      `${pageId}/live_videos`,
      await this.liveParams(c.clubId, pageId, c.title, await this.postText(c)),
      'live_made',
      { camera: c.id, page: pageId, dest, main: false },
      `make:${c.id}:${pageId}`,
    );
    l = await this.repo.extraLive(c.id, pageId);
    if (l?.liveId && !l.endedAt) return l.streamUrl;
    return null;
  }

  /**
   * fb_private.end_live: ends the camera's videos on Facebook (saved on the
   * page as videos). Never fails: Facebook ends a video by itself a few
   * minutes after the stream stops.
   */
  async endLive(cameraId: string): Promise<void> {
    try {
      const c = await this.repo.camera(cameraId);
      if (!c) return;
      for (const e of await this.repo.openExtraLives(cameraId)) {
        await this.repo.endExtraLiveRow(cameraId, e.pageId);
        await this.place(cameraId, e.destinationId, { ended: nowIso() });
        try {
          await this.graph.call(
            c.clubId,
            e.pageId,
            'POST',
            e.liveId!,
            { end_live_video: 'true' },
            null,
            {},
            `end:${e.liveId}`,
          );
        } catch (err) {
          this.logger.warn({ err, cameraId }, 'Ending a Facebook video failed');
        }
      }
      const l = await this.repo.live(cameraId);
      if (!l?.liveId || l.endedAt || !l.pageId) return;
      await this.repo.endLiveRow(cameraId);
      await this.place(cameraId, c.destinationId, { ended: nowIso() });
      await this.graph.call(
        c.clubId,
        l.pageId,
        'POST',
        l.liveId,
        { end_live_video: 'true' },
        null,
        {},
        `end:${l.liveId}`,
      );
    } catch (err) {
      this.logger.warn({ err, cameraId }, 'Ending the Facebook lives failed');
    }
  }

  /**
   * Ends the videos of the places taken off a link during its live (the
   * scorer's "End on this page" or "End Facebook"): the extra places named
   * in [removed], and the main video when [mainRemoved] (its destination id). The website and the
   * other places go on. Never fails, like endLive.
   */
  async endPlaces(
    cameraId: string,
    removed: string[],
    mainRemoved: string | null,
  ): Promise<void> {
    try {
      const c = await this.repo.camera(cameraId);
      if (!c) return;
      const gone = new Set(removed);
      const end = async (pageId: string, liveId: string) => {
        try {
          await this.graph.call(
            c.clubId,
            pageId,
            'POST',
            liveId,
            { end_live_video: 'true' },
            null,
            {},
            `end:${liveId}`,
          );
        } catch (err) {
          this.logger.warn({ err, cameraId }, 'Ending a Facebook video failed');
        }
      };
      for (const e of await this.repo.openExtraLives(cameraId)) {
        if (!e.destinationId || !gone.has(e.destinationId)) continue;
        await this.repo.endExtraLiveRow(cameraId, e.pageId);
        await this.place(cameraId, e.destinationId, { ended: nowIso() });
        await end(e.pageId, e.liveId!);
      }
      if (!mainRemoved) return;
      const l = await this.repo.live(cameraId);
      if (!l?.liveId || l.endedAt || !l.pageId) return;
      await this.repo.endLiveRow(cameraId);
      await this.place(cameraId, mainRemoved, { ended: nowIso() });
      await end(l.pageId, l.liveId);
    } catch (err) {
      this.logger.warn({ err, cameraId }, 'Ending Facebook places failed');
    }
  }

  /** Ends the camera's videos when the link can't be used any more (live.camera.stopped, sweep). */
  async endIfUnusable(cameraId: string): Promise<boolean> {
    const c = await this.repo.camera(cameraId);
    if (!c || (await this.usable(c))) return false;
    await this.endLive(cameraId);
    return true;
  }

  /**
   * fb_private.on_air: once the video is on air, each place's link on
   * Facebook, and the scorer's first comment on pages (Facebook lets apps
   * comment as a page, not as a person). Each is asked once.
   */
  async onAir(cameraId: string): Promise<void> {
    try {
      const c = await this.repo.camera(cameraId);
      if (!c) return;
      const msg = left(trimSpaces(txt((c.post as any)?.comment) ?? ''), 1000);
      const places: {
        main: boolean;
        pageId: string;
        liveId: string;
        permalink: string | null;
        commentId: string | null;
        dest: string | null;
      }[] = [];
      const l = await this.repo.live(cameraId);
      if (l?.liveId && !l.endedAt && l.pageId)
        places.push({
          main: true,
          pageId: l.pageId,
          liveId: l.liveId,
          permalink: l.permalink,
          commentId: l.commentId,
          dest: c.destinationId,
        });
      for (const e of await this.repo.openExtraLives(cameraId))
        places.push({
          main: false,
          pageId: e.pageId,
          liveId: e.liveId!,
          permalink: e.permalink,
          commentId: e.commentId,
          dest: e.destinationId,
        });
      for (const x of places) {
        const page = await this.repo.page(c.clubId, x.pageId);
        if (!page) continue;
        if (x.permalink === null) {
          await this.graph.call(
            c.clubId,
            x.pageId,
            'GET',
            x.liveId,
            { fields: 'permalink_url' },
            'permalink',
            { camera: c.id, page: x.pageId, dest: x.dest, main: x.main },
            `link:${x.liveId}`,
          );
        }
        if (msg !== '' && x.commentId === null && page.kind === 'page') {
          await this.graph.call(
            c.clubId,
            x.pageId,
            'POST',
            `${x.liveId}/comments`,
            { message: msg },
            'first_comment',
            { camera: c.id, page: x.pageId, main: x.main, message: msg },
            `first:${x.liveId}`,
          );
        }
      }
    } catch (err) {
      // The live goes on without them.
      this.logger.warn({ err, cameraId }, 'On-air steps failed');
    }
  }

  /** Clears the waits after Facebook's refusals, so the next poll asks again (camera_retry). */
  clearErrors(cameraId: string): Promise<void> {
    return this.repo.clearErrors(cameraId);
  }

  // -------------------------------------------------------- after-steps

  /** after_live_made: after a new video, kept on the camera (main place) or in extra_lives. */
  async afterLiveMade(ctx: Record<string, any>, r: GraphResult): Promise<void> {
    const cameraId = txt(ctx.camera);
    const c = cameraId ? await this.repo.camera(cameraId) : null;
    if (!c) return;
    const pageId = txt(ctx.page) ?? '';
    const dest = txt(ctx.dest);
    const main = bool(ctx.main, true);
    const vid = txt(r.body?.id);
    const v = liveVerdict(r);
    if (v) await this.repo.recordCheck(c.clubId, pageId, v);
    const url = txt(r.body?.secure_stream_url);

    if ((int(r.status) ?? 0) !== 200 || url === null) {
      let err = errorText(r);
      if (isBusy(r) && !err.startsWith('(#'))
        err = `(#${txt(r.body?.error?.code)}) ${err}`;
      let n = 0;
      if (main) {
        await this.note(c.id, err);
        if (isBusy(r)) n = await this.repo.bumpLiveBusy(c.id);
        else await this.repo.resetLiveBusy(c.id);
        await this.place(c.id, dest, {
          state: 'failed',
          error: left(n > 0 ? busyText(n) : err, 200),
          reason: v?.reason ?? null,
          at: nowIso(),
        });
      } else {
        await this.extraNote(
          c.id,
          dest,
          pageId,
          err,
          v?.ok === false ? 'eligibility' : null,
        );
        if (isBusy(r)) {
          n = await this.repo.bumpExtraBusy(c.id, pageId);
          await this.place(c.id, dest, { error: left(busyText(n), 200) });
        } else {
          await this.repo.resetExtraBusy(c.id, pageId);
        }
        if (v?.reason) await this.place(c.id, dest, { reason: v.reason });
      }
      return;
    }

    if (main) await this.repo.liveMade(c.id, pageId, vid, url);
    else await this.repo.extraLiveMade(c.id, dest, pageId, vid, url);
    const at = nowIso();
    await this.place(c.id, dest, {
      state: 'made',
      error: null,
      reason: null,
      url: null,
      since: at,
      at,
    });

    const pa = await this.repo.pageAudience(c.clubId, pageId);
    if (pa?.kind === 'profile' && vid) {
      // If this fails the live still runs (as Only me), so don't wait for it.
      await this.graph.call(
        c.clubId,
        pageId,
        'POST',
        vid,
        { privacy: profilePrivacy(pa.audience) },
        null,
        {},
        `privacy:${vid}`,
      );
      if (pa.audience === 'public') {
        await this.graph.call(
          c.clubId,
          pageId,
          'GET',
          vid,
          { fields: 'video{privacy}' },
          'cap',
          { club: c.clubId, page: pageId },
          `cap:${vid}`,
        );
      }
    }

    // The link ended while Facebook was making the video: end it now, or it
    // stays "LIVE" on Facebook with nothing on it.
    const fresh = await this.repo.camera(c.id);
    if (!fresh || !(await this.usable(fresh))) await this.endLive(c.id);
  }

  /** after_live_status: after checking a video still takes the stream. */
  async afterLiveStatus(
    ctx: Record<string, any>,
    r: GraphResult,
  ): Promise<void> {
    const st = int(r.status) ?? 0;
    const cameraId = txt(ctx.camera);
    const liveId = txt(ctx.live_id);
    if (!cameraId || !liveId) return;
    const ok = st === 200 && OPEN_STATUSES.includes(txt(r.body?.status) ?? '');
    const gone = !ok && !isBusy(r) && [200, 400, 404].includes(st);
    const url = ok ? txt(r.body?.secure_stream_url) : null;
    if (bool(ctx.main, true))
      await this.repo.liveChecked(cameraId, liveId, url, gone);
    else
      await this.repo.extraLiveChecked(
        cameraId,
        txt(ctx.page) ?? '',
        liveId,
        url,
        gone,
      );
  }

  /** after_permalink: the video's address on Facebook. */
  async afterPermalink(
    ctx: Record<string, any>,
    r: GraphResult,
  ): Promise<void> {
    const raw = txt(r.body?.permalink_url) ?? '';
    const cameraId = txt(ctx.camera);
    if (!raw || !cameraId) return;
    const url = absoluteLink(raw);
    await this.repo.setPermalink(
      bool(ctx.main, true),
      cameraId,
      txt(ctx.page),
      url,
    );
    await this.place(cameraId, txt(ctx.dest), { url });
  }

  /** after_first_comment: '-' = tried, and Facebook didn't take it; not asked again. */
  async afterFirstComment(
    ctx: Record<string, any>,
    r: GraphResult,
  ): Promise<void> {
    const cid = txt(r.body?.id);
    const cameraId = txt(ctx.camera);
    if (!cameraId) return;
    const main = bool(ctx.main, true);
    await this.repo.setCommentId(main, cameraId, txt(ctx.page), cid ?? '-');
    if (cid) {
      const c = await this.repo.camera(cameraId);
      const clubName = c ? await this.repo.clubName(c.clubId) : null;
      await this.comments.addFirstComment(cameraId, {
        id: cid,
        name: left(clubName ?? '', 80),
        message: left(txt(ctx.message) ?? '', 500),
        pageId: main ? null : txt(ctx.page),
      });
    }
  }

  /** after_cap: what Facebook made of a profile video's "Public". */
  async afterCap(ctx: Record<string, any>, r: GraphResult): Promise<void> {
    if ((int(r.status) ?? 0) !== 200) return;
    const v = capOf(txt(r.body?.video?.privacy?.value));
    const clubId = txt(ctx.club);
    const pageId = txt(ctx.page);
    if (v !== null && clubId && pageId)
      await this.repo.setCap(clubId, pageId, v === '' ? null : v);
  }
}
