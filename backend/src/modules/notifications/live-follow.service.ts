import { Injectable, Logger } from '@nestjs/common';
import { OnEvent } from '@nestjs/event-emitter';
import { AppException, Errors } from '../../common/errors/app.exception.js';
import type { DomainEventMap } from '../../infra/events/domain-events.js';
import {
  androidTokenOk,
  codeOf,
  shortIdOf,
  sqlTrim,
  webPushOk,
} from './format.js';
import { jsonEq, type LiveEvent, liveEvent } from './live-event.js';
import { LiveFollowRepository } from './live-follow.repository.js';
import { PushService } from './push.service.js';

/** Followers of one match, at most (legacy follow_match). */
const MAX_FOLLOWERS = 20_000;
/** Followers per push run (legacy live_send chunks). */
const PER_RUN = 400;

export interface FollowResult {
  matchId: string;
  code: string;
  status: string;
}

/**
 * Following a public match: its score pinned to a phone (the app, with its
 * Firebase token) or a browser (web push), no sign-in needed. Ports
 * follow_match, unfollow_match, match_following, the on_match_card trigger
 * (live updates, quiet ones held to one every 3 seconds), live_send,
 * live_flush (the catch-up job) and the 3-day cleanup.
 */
@Injectable()
export class LiveFollowService {
  private readonly logger = new Logger(LiveFollowService.name);
  /** One update at a time per match, in the order the scorer saved them. */
  private readonly chains = new Map<string, Promise<unknown>>();

  constructor(
    private readonly repo: LiveFollowRepository,
    private readonly push: PushService,
  ) {}

  /**
   * Follows a public match that hasn't ended. A phone or browser follows at
   * most 10 matches at once; the oldest goes. Following again refreshes it.
   */
  async follow(
    input: { code: string; token: string; platform?: string | null },
    userId: string | null,
  ): Promise<FollowResult> {
    // Left out means the app; an explicit null is no platform (as in SQL).
    const platform = input.platform === undefined ? 'android' : input.platform;
    const token = sqlTrim(input.token);
    if (platform !== 'android' && platform !== 'web')
      throw Errors.badRequest(
        'Only the app or a web browser can follow a match',
        'FOLLOW_PLATFORM_INVALID',
        { why: 'platform' },
      );
    if (platform === 'android' ? !androidTokenOk(token) : !webPushOk(token))
      throw Errors.badRequest(
        "This phone or browser can't get alerts",
        'PUSH_TOKEN_INVALID',
        { why: 'token' },
      );
    const m = await this.repo.matchByCode(codeOf(input.code));
    if (!m || !m.isPublic)
      throw new AppException(404, 'MATCH_NOT_FOUND', 'Match not found', {
        why: 'missing',
      });
    if (m.status !== 'upcoming' && m.status !== 'live')
      throw Errors.rule('This match has ended', 'MATCH_ENDED', {
        why: 'ended',
      });
    if ((await this.repo.followerCount(m.id)) >= MAX_FOLLOWERS)
      throw Errors.rule(
        'This match has too many followers',
        'MATCH_FOLLOWERS_FULL',
        { why: 'full' },
      );
    await this.repo.follow(m.id, token, platform, userId);
    return {
      matchId: m.id,
      code: m.shortId ?? shortIdOf(m.id),
      status: m.status,
    };
  }

  /** Legacy unfollow_match. */
  unfollow(code: string, token: string): Promise<number> {
    return this.repo.unfollow(codeOf(code), sqlTrim(token));
  }

  /** The matches this phone or browser follows (short codes, newest first). */
  following(token: string): Promise<string[]> {
    return this.repo.following(sqlTrim(token));
  }

  /**
   * The scorer saved and the public card changed: work out what happened
   * against what followers last saw, and send it. Quiet updates go at most one
   * every 3 seconds (a held one goes with the catch-up job); big moments always
   * go at once. Legacy on_match_card.
   */
  @OnEvent('match.card.changed')
  async onCardChanged(e: DomainEventMap['match.card.changed']): Promise<void> {
    if (!e.isPublic || e.card === null || e.card === undefined) return;
    if (jsonEq(e.card, e.previousCard)) return;
    await this.serial(e.matchId, async () => {
      if (!(await this.repo.hasFollowers(e.matchId))) return;
      const sent = await this.repo.lastSent(e.matchId);
      // An old note (nobody was following for a while) says nothing about now.
      const seen =
        sent?.within10m && sent.card !== null ? sent.card : e.previousCard;
      let ev: LiveEvent | null;
      try {
        ev = liveEvent(e.card, seen);
      } catch (err) {
        this.logger.warn({ err, matchId: e.matchId }, 'Unreadable score card');
        return;
      }
      if (!ev) return;
      if (!ev.big && sent?.within3s) {
        await this.repo.markPending(e.matchId, e.previousCard);
        return;
      }
      await this.send(e.matchId, e.shortId ?? shortIdOf(e.matchId), e.card, ev);
    });
  }

  /**
   * Every few seconds: sends the latest score of matches holding a quiet
   * update whose 3-second gap is over. Returns how many were sent.
   * Legacy notify_private.live_flush.
   */
  async flush(): Promise<number> {
    let n = 0;
    for (const matchId of await this.repo.pendingDue()) {
      await this.serial(matchId, async () => {
        const r = await this.repo.pendingRow(matchId);
        if (!r) return;
        try {
          let ev: LiveEvent | null = null;
          if (
            r.isPublic &&
            r.publicCard !== null &&
            r.card !== null &&
            (await this.repo.hasFollowers(matchId))
          )
            ev = liveEvent(r.publicCard, r.card);
          if (!ev) {
            await this.repo.clearPending(matchId);
            return;
          }
          await this.send(
            matchId,
            r.shortId ?? shortIdOf(matchId),
            r.publicCard,
            ev,
          );
          n++;
        } catch (err) {
          this.logger.warn({ err, matchId }, 'Live catch-up failed');
          await this.repo.clearPending(matchId);
        }
      });
    }
    return n;
  }

  /** Follows of matches that never finished (abandoned, forgotten) go after three days. */
  cleanup(): Promise<number> {
    return this.repo.cleanup();
  }

  /**
   * Sends one update to everyone following the match and notes it; after the
   * result the follows are dropped (legacy live_send).
   */
  private async send(
    matchId: string,
    code: string,
    card: unknown,
    ev: LiveEvent,
  ): Promise<void> {
    await this.repo.noteSent(matchId, card);
    const followers = await this.repo.followers(matchId);
    if (ev.final) await this.repo.dropMatch(matchId);
    const live = { ...ev, match: matchId, code, seq: Date.now() };
    for (let i = 0; i < followers.length; i += PER_RUN)
      await this.push.pushLive(live, followers.slice(i, i + PER_RUN));
  }

  private serial<T>(key: string, fn: () => Promise<T>): Promise<T> {
    const prev = this.chains.get(key) ?? Promise.resolve();
    const next = prev.then(fn, fn);
    const tail = next.catch(() => undefined);
    this.chains.set(key, tail);
    void tail.then(() => {
      if (this.chains.get(key) === tail) this.chains.delete(key);
    });
    return next;
  }
}
