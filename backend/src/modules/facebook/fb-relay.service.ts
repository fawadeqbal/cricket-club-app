import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { FbLives } from './fb-lives.service.js';
import { type CameraRow, FbRepository } from './fb.repository.js';
import { left, messageOf, normToken, nowIso, trimSpaces } from './fb-text.js';

const RELAY_STATES = ['sending', 'retrying', 'idle'] as const;
const FB_RTMP = 'rtmps://live-api-s.facebook.com:443/rtmp/';

/** One place the relay sends a camera's stream to (relay_targets). */
export interface RelayTarget {
  dest: string | null;
  url: string;
  main: boolean;
}

/**
 * What the relay asks about a camera link: where to send the stream
 * (relay_target, relay_targets) and what it is doing (relay_report).
 * Authorized by the relay secret; the camera token picks the camera.
 */
@Injectable()
export class FbRelay {
  constructor(
    private readonly repo: FbRepository,
    private readonly lives: FbLives,
  ) {}

  private async usableCamera(token: string): Promise<CameraRow | null> {
    const c = await this.repo.cameraByToken(normToken(token));
    if (!c || !(await this.lives.usable(c))) return null;
    return c;
  }

  /** public.relay_target: the main place's address, or null. */
  async target(token: string): Promise<string | null> {
    const c = await this.usableCamera(token);
    return c ? this.targetFor(c) : null;
  }

  /**
   * The main place's address for a usable camera: a Facebook live video on
   * a connected page or profile, else the destination's stream key.
   */
  async targetFor(c: CameraRow): Promise<string | null> {
    const d = c.destinationId
      ? await this.repo.destinationInClub(c.destinationId, c.clubId)
      : null;
    if (!d) return null;
    if (d.fbPageId) {
      try {
        return await this.lives.liveTarget(c, d.fbPageId);
      } catch (err) {
        await this.lives.note(
          c.id,
          `Couldn't reach Facebook (${left(messageOf(err), 120)})`,
        );
        return null;
      }
    }
    const k = trimSpaces(d.streamKey ?? '');
    if (!k) return null;
    if (k.startsWith('rtmp://') || k.startsWith('rtmps://')) return k;
    return FB_RTMP + k;
  }

  /**
   * public.relay_targets: every place's address, the main one first, then
   * the camera's extra Facebook places in their order (not the main
   * destination or its page again).
   */
  async targets(token: string): Promise<RelayTarget[]> {
    const c = await this.usableCamera(token);
    if (!c) return [];
    const out: RelayTarget[] = [];
    const main = await this.targetFor(c);
    if (main) out.push({ dest: c.destinationId, url: main, main: true });
    const ids = c.extraDestinations ?? [];
    if (!ids.length) return out;
    const mainPage = c.destinationId
      ? ((await this.repo.destination(c.destinationId))?.fbPageId ?? null)
      : null;
    const rows = await this.repo.destinationsInClub(
      [...new Set(ids)],
      c.clubId,
    );
    for (const id of ids) {
      const d = rows.find((r) => r.id === id);
      if (!d?.fbPageId || d.id === c.destinationId) continue;
      if (mainPage !== null && d.fbPageId === mainPage) continue;
      let url: string | null = null;
      try {
        url = await this.lives.extraTarget(c, d.id, d.fbPageId);
      } catch (err) {
        await this.lives.extraNote(
          c.id,
          d.id,
          d.fbPageId,
          `Couldn't reach Facebook (${left(messageOf(err), 120)})`,
        );
      }
      if (url) out.push({ dest: d.id, url, main: false });
    }
    return out;
  }

  /**
   * public.relay_report: keeps what the relay says it is doing on the camera
   * (live_cameras.relay). 'sending' clears the live's error and puts it on
   * the air (link, first comment); 'idle' for a camera that is done ends its
   * Facebook lives.
   */
  async report(
    token: string,
    state: string,
    note: string | null | undefined,
  ): Promise<void> {
    if (!(RELAY_STATES as readonly string[]).includes(state)) {
      throw Errors.badRequest('bad state', 'BAD_STATE');
    }
    const c = await this.repo.cameraByToken(normToken(token));
    if (!c) return;
    let why: string | null = null;
    if (state === 'retrying') {
      why = await this.repo.recentLiveError(c.id);
    } else if (state === 'sending') {
      await this.repo.clearLiveError(c.id);
    }
    await this.repo.setRelay(c.id, {
      state,
      note: left(why ?? note ?? '', 200),
      at: nowIso(),
    });
    if (state === 'sending') await this.lives.onAir(c.id);
    if (state === 'idle' && !(await this.lives.usable(c))) {
      await this.lives.endLive(c.id);
    }
  }
}
