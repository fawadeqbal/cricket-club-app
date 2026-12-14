import { Injectable, Logger } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { FbGraph } from './fb-graph.service.js';
import { FbPhoneRepository, type PhoneLiveRow } from './fb-phone.repository.js';
import { type DestinationRow, FbRepository } from './fb.repository.js';
import {
  type GraphResult,
  SECOND,
  errorText,
  int,
  left,
  profilePrivacy,
  txt,
} from './fb-text.js';

export const PRO_ONLY =
  'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.';
const NOT_CONNECTED =
  "The Facebook page isn't connected. Connect it in More › Facebook live.";

export interface PhoneLiveView {
  url: string | null;
  liveId: string;
  resumed: boolean;
  mode: string;
  wait: boolean;
}

export type PhoneSeenView =
  { ended: true } | { standIn: 'sending' | 'starting' | null; mode: string };

export type PhoneModeView =
  | { ended: true }
  | { mode: string; standIn: 'sending' | 'starting' | null; wait: boolean };

/**
 * "This phone" lives straight to Facebook (the path older apps still use,
 * kept until they update), the relay's stand-ins for them, and fb_stream_url.
 * Ports new_live, fb_stream_url, fb_phone_live, fb_phone_seen, fb_phone_mode,
 * fb_phone_end, end_phone_live, stand_in_of, studio_stand_ins and
 * studio_stand_in_report.
 */
@Injectable()
export class FbPhone {
  private readonly logger = new Logger(FbPhone.name);

  constructor(
    private readonly repo: FbRepository,
    private readonly phones: FbPhoneRepository,
    private readonly graph: FbGraph,
    private readonly entitlements: EntitlementsService,
  ) {}

  /** fb_private.stand_in_of: what the relay is doing for this phone live, for the scorer's phone. */
  standInOf(o: PhoneLiveRow): 'sending' | 'starting' | null {
    const recent =
      !!o.standInAt && o.standInAt.getTime() > Date.now() - 30 * SECOND;
    if (o.standInState === 'sending' && recent) return 'sending';
    if (
      (o.standInState === 'starting' || o.standInState === 'retrying') &&
      recent
    )
      return 'starting';
    return null;
  }

  /**
   * fb_private.new_live: starts a live video on the page or profile, public as
   * soon as the video arrives (a profile's privacy is set again right after,
   * since Facebook ignores it on create).
   */
  async newLive(
    pageId: string,
    token: string,
    title: string | null | undefined,
    description: string | null | undefined,
  ): Promise<GraphResult> {
    const pa = await this.repo.pageAudienceByToken(pageId, token);
    const audience = pa?.audience ?? 'public';
    const params: Record<string, unknown> = {
      status: 'LIVE_NOW',
      title: left(title || 'Cricket live', 250),
      description: left(description ?? '', 1000),
      access_token: token,
    };
    const privacy = profilePrivacy(audience);
    if (pa?.kind === 'profile') params.privacy = privacy;
    else if (audience === 'only_me') params.status = 'UNPUBLISHED';
    const r = await this.graph.graph('POST', `${pageId}/live_videos`, params);
    const id = txt(r.body?.id);
    if (pa?.kind === 'profile' && (int(r.status) ?? 0) === 200 && id) {
      // If this fails the live still runs (as Only me), so don't stop for it.
      await this.graph.graph('POST', id, { privacy, access_token: token });
    }
    return r;
  }

  /** The destination's page token, after the Pro check (fb_stream_url, fb_phone_live). */
  private async ready(d: DestinationRow): Promise<string> {
    if (!(await this.entitlements.has(d.clubId, 'liveStream')))
      throw Errors.planRequired(PRO_ONLY);
    const token = await this.repo.pageToken(d.clubId, d.fbPageId);
    if (!token || !d.fbPageId)
      throw Errors.rule(NOT_CONNECTED, 'FB_NOT_CONNECTED');
    return token;
  }

  private async destination(id: string): Promise<DestinationRow> {
    const d = await this.repo.destination(id);
    if (!d)
      throw Errors.notFound('Destination not found', 'DESTINATION_NOT_FOUND');
    return d;
  }

  /** fb_stream_url: a new live video's stream address for a phone streaming from the app. */
  async streamUrl(
    destinationId: string,
    title: string | null | undefined,
    description: string | null | undefined,
  ): Promise<string> {
    const d = await this.destination(destinationId);
    const token = await this.ready(d);
    const r = await this.newLive(d.fbPageId!, token, title, description);
    const url = txt(r.body?.secure_stream_url);
    if ((int(r.status) ?? 0) !== 200 || !url)
      throw Errors.rule(`Facebook said: ${errorText(r)}`, 'FACEBOOK_REFUSED');
    return url;
  }

  /**
   * fb_phone_live: the phone's live video for this match on this page or
   * profile: the one it had while Facebook still takes it (resumed), else a
   * new one.
   */
  async phoneLive(
    destinationId: string,
    matchId: string | null | undefined,
    title: string | null | undefined,
    description: string | null | undefined,
    userId: string,
  ): Promise<PhoneLiveView> {
    const d = await this.destination(destinationId);
    const token = await this.ready(d);
    const pageId = d.fbPageId!;
    if (matchId) {
      const o = await this.phones.openForMatch(d.clubId, matchId, pageId);
      if (o) {
        const was = this.standInOf(o);
        const r = await this.graph.graph('GET', o.liveId, {
          fields: 'status,secure_stream_url',
          access_token: token,
        });
        const st = int(r.status) ?? 0;
        const url = txt(r.body?.secure_stream_url);
        if (
          st === 200 &&
          ['LIVE', 'LIVE_STOPPED', 'UNPUBLISHED'].includes(
            txt(r.body?.status) ?? '',
          )
        ) {
          await this.phones.resume(o.liveId, url);
          return {
            url: url ?? o.streamUrl,
            liveId: o.liveId,
            resumed: true,
            mode: o.mode,
            wait: was !== null,
          };
        }
        if (![200, 400, 404].includes(st) && o.streamUrl !== null) {
          // Facebook out of reach: try the same address.
          await this.phones.resume(o.liveId, null);
          return {
            url: o.streamUrl,
            liveId: o.liveId,
            resumed: true,
            mode: o.mode,
            wait: was !== null,
          };
        }
        // Facebook has ended it.
        await this.phones.end(o.liveId, 'Facebook had ended it', true);
      }
    }
    const r = await this.newLive(pageId, token, title, description);
    const url = txt(r.body?.secure_stream_url);
    const liveId = txt(r.body?.id);
    if ((int(r.status) ?? 0) !== 200 || !url || !liveId)
      throw Errors.rule(`Facebook said: ${errorText(r)}`, 'FACEBOOK_REFUSED');
    await this.phones.insert({
      liveId,
      clubId: d.clubId,
      destinationId: d.id,
      pageId,
      matchId: matchId ?? null,
      userId,
      streamUrl: url,
    });
    return { url, liveId, resumed: false, mode: 'auto', wait: false };
  }

  private async mine(clubId: string, liveId: string): Promise<PhoneLiveRow> {
    const o = await this.phones.find(liveId, clubId);
    if (!o)
      throw Errors.notFound('Phone live not found', 'PHONE_LIVE_NOT_FOUND');
    return o;
  }

  /**
   * fb_phone_seen: the app is open and wants this live (every 8 s, and with
   * the score after each ball). `away` (true or false) also says the app
   * hands the live to the relay when it goes quiet; without it (older apps)
   * only the time is noted.
   */
  async seen(
    clubId: string,
    liveId: string,
    away: boolean | null | undefined,
    overlay: unknown,
  ): Promise<PhoneSeenView> {
    await this.mine(clubId, liveId);
    const o =
      away === undefined
        ? await this.phones.seen(liveId)
        : await this.phones.seenAway(liveId, away, overlay);
    if (!o) return { ended: true };
    return { standIn: this.standInOf(o), mode: o.mode };
  }

  /** fb_phone_mode: auto (the phone's camera) or score (camera off: the score screen only). */
  async mode(
    clubId: string,
    liveId: string,
    mode: string,
    overlay: unknown,
  ): Promise<PhoneModeView> {
    if (mode !== 'auto' && mode !== 'score')
      throw Errors.badRequest(`unknown mode ${mode}`, 'BAD_MODE');
    const found = await this.phones.find(liveId, clubId);
    if (!found) return { ended: true };
    const o = await this.phones.setMode(liveId, mode, overlay);
    if (!o) return { ended: true };
    const standIn = this.standInOf(o);
    return { mode: o.mode, standIn, wait: standIn !== null };
  }

  /** fb_phone_end: the scorer ended the live; the video is ended on Facebook now. */
  async end(clubId: string, liveId: string): Promise<void> {
    const o = await this.phones.find(liveId, clubId);
    if (!o) return;
    await this.endPhoneLive(liveId, 'Ended in the app');
  }

  /** fb_private.end_phone_live: ends a phone video on Facebook, once. */
  async endPhoneLive(liveId: string, note: string): Promise<boolean> {
    const o = await this.phones.end(liveId, left(note, 200));
    if (!o) return false;
    try {
      await this.graph.call(
        o.clubId,
        o.pageId,
        'POST',
        o.liveId,
        { end_live_video: 'true' },
        null,
        {},
        `end:${o.liveId}`,
      );
    } catch (err) {
      // Facebook ends it by itself in time.
      this.logger.warn({ err, liveId }, 'Ending a phone video failed');
    }
    return true;
  }

  /** studio_stand_ins: the phone lives the relay sends the score screen to now. */
  async standIns(): Promise<
    { id: string; url: string | null; overlay: unknown; mode: string }[]
  > {
    if (!(await this.repo.studioOn())) return [];
    const out: {
      id: string;
      url: string | null;
      overlay: unknown;
      mode: string;
    }[] = [];
    for (const o of await this.phones.standInCandidates()) {
      if (!(await this.entitlements.has(o.clubId, 'liveStream'))) continue;
      out.push({
        id: o.liveId,
        url: o.streamUrl,
        overlay: o.overlay,
        mode: o.mode,
      });
    }
    return out;
  }

  /** studio_stand_in_report: what the relay is doing for a phone live. */
  standInReport(
    liveId: string,
    state: string,
    note: string | null | undefined,
  ): Promise<void> {
    return this.phones.standInReport(liveId, left(state, 20), note ?? null);
  }
}
