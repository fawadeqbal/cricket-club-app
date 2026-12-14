import { Injectable, Logger, type OnModuleInit } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { FbFansRepository, type FansNumbers } from './fb-fans.repository.js';
import { FbGraph } from './fb-graph.service.js';
import { FbLives } from './fb-lives.service.js';
import { type CameraRow, FbRepository } from './fb.repository.js';
import {
  type GraphResult,
  absoluteLink,
  bool,
  digits,
  errorText,
  fansFields,
  int,
  isObject,
  left,
  normToken,
  trimSpaces,
  txt,
} from './fb-text.js';

export const FAN_ACTIONS = [
  'like',
  'unlike',
  'hide',
  'unhide',
  'reply',
  'post',
  'edit',
  'delete',
] as const;

export interface FanActResult {
  ok: boolean;
  error?: string;
  id?: string | null;
}

/**
 * Fans on the stream: viewers, reactions and comments from every Facebook
 * place of a camera, into live_cameras.fans, and the scorer's actions on
 * comments. Ports fans_compute, fans_latest, fans_touch, refresh_fans,
 * after_fans_read, camera_fans, studio_fans, studio_comments,
 * studio_comment_source, fan_act and fan_live_url.
 */
@Injectable()
export class FbFans implements OnModuleInit {
  private readonly logger = new Logger(FbFans.name);

  constructor(
    private readonly repo: FbRepository,
    private readonly fans: FbFansRepository,
    private readonly graph: FbGraph,
    private readonly lives: FbLives,
  ) {}

  onModuleInit(): void {
    this.graph.onAfter('fans_read', (ctx, r) => this.afterFansRead(ctx, r));
  }

  /** fb_private.fans_touch */
  touch(cameraId: string): Promise<unknown> {
    return this.fans.touch(cameraId);
  }

  /**
   * fb_private.fans_compute: the camera's fans summary from what's stored.
   * `main` is Facebook's answer for the main place when one just came in.
   */
  async compute(cameraId: string, main: any = null): Promise<unknown> {
    const c = await this.repo.camera(cameraId);
    if (!c) return null;
    const f: Record<string, unknown> = isObject(c.fans) ? c.fans : {};
    let viewers: number | null;
    let reactions: number | null;
    let comments: number | null;
    if (main !== null && main !== undefined) {
      viewers = digits(main?.live_views);
      reactions = int(main?.reactions?.summary?.total_count);
      comments =
        int(main?.comments?.summary?.total_count) ??
        (await this.fans.mainCommentCount(c.id));
    } else {
      viewers = digits(f.viewers);
      reactions = digits(f.reactions);
      comments = digits(f.comments);
    }
    let allViewers: number | null = null;
    if (isObject(c.lives)) {
      for (const v of Object.values(c.lives)) {
        if (!isObject(v) || 'ended' in v) continue;
        const n = digits(v.viewers);
        if (n !== null) allViewers = (allViewers ?? 0) + n;
      }
    }

    // Votes for the poll on the strip, from every place (replies don't vote).
    let poll: FansNumbers['poll'] = null;
    const p = isObject(c.overlay) ? c.overlay.poll : undefined;
    if (
      isObject(p) &&
      Array.isArray(p.options) &&
      /^[0-9]+$/.test(txt(p.since) ?? '')
    ) {
      const until = txt(p.until);
      poll = await this.fans.pollVotes(
        c.id,
        txt(p.since)!,
        until !== null && /^[0-9]+$/.test(until) ? until : null,
        Math.min(p.options.length, 9),
      );
    }

    const peak = Math.max(int(f.peak) ?? 0, viewers ?? 0);
    return this.fans.writeFans(c.id, {
      viewers,
      allViewers: allViewers !== viewers ? allViewers : null,
      peak: peak === 0 ? null : peak,
      reactions,
      comments,
      poll,
    });
  }

  /**
   * fb_private.refresh_fans: reads the camera's fans from Facebook when it's
   * time: once a minute (every two once the app has used half its hourly
   * allowance, not at all past three quarters); the other places only while
   * the app has calls to spare. Returns the fans as they stand.
   */
  async refresh(c: CameraRow): Promise<unknown> {
    const pct = await this.graph.usagePct();
    if (pct >= 75) return c.fans;
    const l = await this.repo.live(c.id);
    if (!l?.liveId || l.endedAt || !l.pageId) return c.fans;
    if (!(await this.fans.claimRead(c.id, pct >= 50 ? 115 : 55))) return c.fans;
    await this.graph.call(
      c.clubId,
      l.pageId,
      'GET',
      l.liveId,
      { fields: fansFields(true) },
      'fans_read',
      {
        camera: c.id,
        club: c.clubId,
        page: l.pageId,
        live_id: l.liveId,
        dest: c.destinationId,
        main: true,
        full: true,
      },
      `fans:${l.liveId}`,
    );
    if (pct < 50) {
      for (const e of await this.repo.openExtraLives(c.id)) {
        await this.graph.call(
          c.clubId,
          e.pageId,
          'GET',
          e.liveId!,
          { fields: fansFields(true) },
          'fans_read',
          {
            camera: c.id,
            club: c.clubId,
            page: e.pageId,
            live_id: e.liveId,
            dest: e.destinationId,
            main: false,
            full: true,
          },
          `fans:${e.liveId}`,
        );
      }
    }
    return (await this.repo.camera(c.id))?.fans ?? null;
  }

  /** after_fans_read: one place's viewers, reactions and latest comments. */
  async afterFansRead(ctx: Record<string, any>, r: GraphResult): Promise<void> {
    const cameraId = txt(ctx.camera);
    if (!cameraId) return;
    const main = bool(ctx.main, true);
    const dest = txt(ctx.dest);
    if ((int(r.status) ?? 0) !== 200) {
      if (bool(ctx.full, true)) {
        // The read as it was before, should Facebook refuse the new fields.
        await this.graph.call(
          txt(ctx.club) ?? '',
          txt(ctx.page) ?? '',
          'GET',
          txt(ctx.live_id) ?? '',
          { fields: fansFields(false) },
          'fans_read',
          { ...ctx, full: false },
          `fans2:${txt(ctx.live_id)}`,
        );
      } else if (main) {
        await this.fans.fansError(cameraId, left(errorText(r), 160));
      }
      return;
    }
    const b = r.body;
    await this.fans.saveRead(cameraId, b, main ? null : txt(ctx.page));
    const views = digits(b?.live_views);
    const c = await this.repo.camera(cameraId);
    const places = isObject(c?.lives) ? c.lives : {};
    const before = dest ? places[dest] : undefined;
    const peak = Math.max(
      (isObject(before) ? int(before.peak) : null) ?? 0,
      views ?? 0,
    );
    await this.lives.place(cameraId, dest, {
      viewers: views,
      peak: peak === 0 ? null : peak,
      reactions: int(b?.reactions?.summary?.total_count),
      comments: int(b?.comments?.summary?.total_count),
    });
    await this.compute(cameraId, main ? b : null);
  }

  /**
   * camera_fans: for the camera page, every 20 seconds while on air. Never
   * fails: gives the last numbers instead. Null for an unknown token.
   */
  async cameraFans(token: string): Promise<unknown> {
    const c = await this.repo.cameraByToken(normToken(token));
    if (!c) return null;
    try {
      if (!(await this.lives.usable(c)) || c.state !== 'live') return c.fans;
      await this.refresh(c);
      return await this.touch(c.id);
    } catch (err) {
      this.logger.warn({ err, cameraId: c.id }, 'Reading the fans failed');
      return c.fans;
    }
  }

  /** studio_fans: for the relay's studio every 20 s, camera or not. Null when the link can't be used. */
  async studioFans(token: string): Promise<unknown> {
    const c = await this.repo.cameraByToken(normToken(token));
    if (!c) return null;
    try {
      if (!(await this.lives.usable(c))) return null;
      await this.refresh(c);
      return await this.touch(c.id);
    } catch (err) {
      this.logger.warn({ err, cameraId: c.id }, 'Reading the fans failed');
      return c.fans;
    }
  }

  /** studio_comments: comments as Facebook streams them, [{id, message, created_time, from}]. */
  async studioComments(token: string, items: unknown): Promise<void> {
    if (!Array.isArray(items) || items.length > 200) return;
    const c = await this.repo.cameraByToken(normToken(token));
    if (!c) return;
    await this.fans.saveStreamed(c.id, items);
    await this.touch(c.id);
  }

  /**
   * studio_comment_source: the live video to follow comments on, and the
   * page's token to read them with. Not for a personal profile: Facebook
   * streams comments only for Pages.
   */
  async commentSource(
    token: string,
  ): Promise<{ liveId: string; accessToken: string } | null> {
    const c = await this.repo.cameraByToken(normToken(token));
    if (!c || !(await this.lives.usable(c))) return null;
    const l = await this.repo.live(c.id);
    if (!l?.liveId || l.endedAt) return null;
    const p = await this.repo.page(c.clubId, l.pageId);
    if (!p?.token || (p.kind ?? 'page') === 'profile') return null;
    return { liveId: l.liveId, accessToken: p.token };
  }

  /**
   * fan_act: the scorer's actions on comments (like, unlike, hide, unhide,
   * reply, post as the club; edit and delete the club's own). One Graph call
   * each, none past 90% of the app's hourly allowance.
   */
  async act(
    cameraId: string,
    action: string,
    comment: string | null | undefined,
    message: string | null | undefined,
  ): Promise<FanActResult> {
    const c = await this.repo.camera(cameraId);
    if (!c) throw Errors.notFound('Camera link not found', 'CAMERA_NOT_FOUND');
    const msg = left(trimSpaces(message ?? ''), 1000);
    if (!(FAN_ACTIONS as readonly string[]).includes(action))
      throw Errors.badRequest('bad action', 'BAD_ACTION');
    const target =
      action !== 'post' && comment
        ? await this.fans.comment(c.id, comment)
        : null;
    if (action !== 'post' && !target)
      throw Errors.badRequest('no such comment', 'NO_SUCH_COMMENT');
    if ((action === 'edit' || action === 'delete') && !target?.mine)
      throw Errors.forbidden("not the club's comment", 'NOT_CLUBS_COMMENT');
    if (['reply', 'post', 'edit'].includes(action) && msg === '')
      throw Errors.badRequest('empty message', 'EMPTY_MESSAGE');
    if ((await this.graph.usagePct()) >= 90)
      return {
        ok: false,
        error: 'Facebook is busy. Try again in a few minutes.',
      };
    const l = await this.repo.live(c.id);
    const commentPage = target?.pageId ?? null;
    const token = await this.repo.pageToken(c.clubId, commentPage ?? l?.pageId);
    if (!l?.liveId || !token)
      return {
        ok: false,
        error: "This live isn't on a connected Facebook page.",
      };

    const id = comment ?? '';
    const t = { access_token: token };
    let r: GraphResult;
    switch (action) {
      case 'like':
        r = await this.graph.graph('POST', `${id}/likes`, t);
        break;
      case 'unlike':
        r = await this.graph.graph('POST', `${id}/likes`, {
          method: 'delete',
          ...t,
        });
        break;
      case 'hide':
        r = await this.graph.graph('POST', id, { is_hidden: 'true', ...t });
        break;
      case 'unhide':
        r = await this.graph.graph('POST', id, { is_hidden: 'false', ...t });
        break;
      case 'reply':
        r = await this.graph.graph('POST', `${id}/comments`, {
          message: msg,
          ...t,
        });
        break;
      case 'edit':
        r = await this.graph.graph('POST', id, { message: msg, ...t });
        break;
      case 'delete':
        r = await this.graph.graph('POST', id, { method: 'delete', ...t });
        break;
      default:
        r = await this.graph.graph('POST', `${l.liveId}/comments`, {
          message: msg,
          ...t,
        });
    }
    if ((int(r.status) ?? 0) !== 200)
      return { ok: false, error: left(errorText(r), 200) };

    let newId: string | null = null;
    if (action === 'like' || action === 'unlike') {
      await this.fans.setComment(c.id, id, { liked: action === 'like' });
    } else if (action === 'hide' || action === 'unhide') {
      await this.fans.setComment(c.id, id, { hidden: action === 'hide' });
    } else if (action === 'edit') {
      await this.fans.setComment(c.id, id, { message: left(msg, 500) });
    } else if (action === 'delete') {
      await this.fans.deleteComment(c.id, id);
    } else {
      newId = txt(r.body?.id);
      if (newId) {
        const clubName = await this.repo.clubName(c.clubId);
        await this.fans.addOwnComment(c.id, {
          id: newId,
          name: left(clubName ?? '', 80),
          message: left(msg, 500),
          parent: action === 'reply' ? id : null,
          pageId: commentPage,
        });
      }
    }
    await this.touch(c.id);
    return { ok: true, id: newId };
  }

  /** fan_live_url: the live video's address on Facebook, asked once and kept. Null when Facebook doesn't say. */
  async liveUrl(cameraId: string): Promise<string | null> {
    const c = await this.repo.camera(cameraId);
    if (!c) throw Errors.notFound('Camera link not found', 'CAMERA_NOT_FOUND');
    const l = await this.repo.live(c.id);
    if (!l?.liveId) return null;
    if (l.permalink) return l.permalink;
    const token = await this.repo.pageToken(c.clubId, l.pageId);
    if (!token) return null;
    const r = await this.graph.graph('GET', l.liveId, {
      fields: 'permalink_url',
      access_token: token,
    });
    const raw = txt(r.body?.permalink_url) ?? '';
    if (!raw) return null;
    const url = absoluteLink(raw);
    await this.repo.setPermalink(true, c.id, null, url);
    return url;
  }
}
