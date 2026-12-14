import { Injectable, Logger } from '@nestjs/common';
import {
  FcmClient,
  type FcmMessage,
  FcmUnavailableError,
  type PushOutcome,
} from './fcm.client.js';
import type { LiveEvent } from './live-event.js';
import {
  type Follower,
  LiveFollowRepository,
} from './live-follow.repository.js';
import {
  type NotificationRow,
  NotificationsRepository,
  type PrefsRow,
  type PushTokenRow,
} from './notifications.repository.js';
import { WebPushClient } from './web-push.client.js';

/**
 * What each kind of alert is filed under in the app's settings, and the
 * Android channel it rings on (the app makes the channels). Same table as
 * push-send and the app's AppNotice.group; other kinds are 'club'.
 */
export const GROUP: Readonly<Record<string, string>> = {
  match_reminder: 'reminders',
  match_live: 'live',
  match_result: 'live',
  payment: 'money',
  member_joined: 'club',
  trial_ending: 'pro',
  pro_ending: 'pro',
  pro_expired: 'pro',
  pro_reward: 'pro',
  invite_used: 'pro',
  plan_changed: 'pro',
  trial_extended: 'pro',
  payment_approved: 'pro',
  payment_rejected: 'pro',
  club_status: 'club',
  announcement: 'news',
  offer: 'news',
};

export const groupOf = (kind: string): string => GROUP[kind] ?? 'club';

type Quiet = Pick<PrefsRow, 'quiet' | 'quietFrom' | 'quietTo'>;

/** Quiet hours in Pakistan time (default on, 23:00 to 07:00). */
export function quietNow(p: Quiet | undefined, now: Date): boolean {
  const q = p ?? { quiet: true, quietFrom: 23, quietTo: 7 };
  if (!q.quiet) return false;
  const h = (now.getUTCHours() + 5) % 24;
  return q.quietFrom > q.quietTo
    ? h >= q.quietFrom || h < q.quietTo
    : h >= q.quietFrom && h < q.quietTo;
}

/** A followed match's update, as sent to phones and browsers. */
export interface LivePush extends LiveEvent {
  match: string;
  code: string;
  /** Newer beats older if they arrive out of order (ms). */
  seq: number;
}

/** Runs `fn` over `items`, at most `limit` at a time; the first error stops the rest. */
async function eachLimited<T>(
  items: readonly T[],
  limit: number,
  fn: (item: T) => Promise<void>,
): Promise<void> {
  let next = 0;
  let failed = false;
  const worker = async () => {
    while (!failed && next < items.length) {
      try {
        await fn(items[next++]!);
      } catch (err) {
        failed = true;
        throw err;
      }
    }
  };
  const results = await Promise.allSettled(
    Array.from({ length: Math.min(limit, items.length) }, worker),
  );
  const bad = results.find((r) => r.status === 'rejected');
  if (bad) throw (bad as PromiseRejectedResult).reason;
}

const IDS_PER_RUN = 200;

/**
 * Sends alerts to phones and browsers: the port of the push-send Edge
 * Function and of the database calls that fed it (notify_private.after_insert
 * for inbox rows, live_send for followed matches).
 */
@Injectable()
export class PushService {
  private readonly logger = new Logger(PushService.name);

  constructor(
    private readonly repo: NotificationsRepository,
    private readonly follows: LiveFollowRepository,
    private readonly fcm: FcmClient,
    private readonly web: WebPushClient,
  ) {}

  /**
   * New inbox rows to every phone of their person: skips groups the person
   * muted, rings the silent channel in quiet hours, drops tokens Firebase says
   * are gone, and marks the rows pushed. Without FCM set up nothing is pushed
   * (and pushed_at stays empty), as before push-send was deployed.
   */
  async pushNotifications(
    ids: string[],
    now = new Date(),
  ): Promise<{ sent: number; removed: number }> {
    const total = { sent: 0, removed: 0 };
    if (!this.fcm.configured || !ids.length) return total;
    for (let i = 0; i < ids.length; i += IDS_PER_RUN) {
      const r = await this.pushBatch(ids.slice(i, i + IDS_PER_RUN), now);
      total.sent += r.sent;
      total.removed += r.removed;
    }
    return total;
  }

  private async pushBatch(
    ids: string[],
    now: Date,
  ): Promise<{ sent: number; removed: number }> {
    const rows = await this.repo.unpushed(ids);
    if (!rows.length) return { sent: 0, removed: 0 };
    const users = [...new Set(rows.map((r) => r.userId))];
    const [tokens, prefs, unread] = await Promise.all([
      this.repo.tokensFor(users),
      this.repo.prefsFor(users),
      this.repo.unreadCounts(users),
    ]);
    const prefOf = new Map(prefs.map((p) => [p.userId, p]));
    const gone: string[] = [];
    let sent = 0;
    try {
      await eachLimited(rows, 10, async (n) => {
        const group = groupOf(n.kind);
        const p = prefOf.get(n.userId);
        if (p?.muted?.includes(group)) return;
        const channel = quietNow(p, now) ? 'quiet' : group;
        const badge = unread.get(n.userId) ?? 1;
        for (const t of tokens.filter((x) => x.userId === n.userId)) {
          const outcome = await this.fcm.send(
            noticeMessage(n, t, group, channel, badge),
          );
          if (outcome === 'ok') sent++;
          else if (outcome === 'gone') gone.push(t.token);
        }
      });
    } catch (err) {
      if (!(err instanceof FcmUnavailableError)) throw err;
      // Like push-send failing to sign in: nothing is marked pushed.
      this.logger.error({ err }, 'Push to phones is unavailable');
      return { sent, removed: 0 };
    }
    await Promise.all([
      this.repo.setPushed(
        rows.map((r) => r.id),
        new Date(),
      ),
      this.repo.deleteTokens(gone),
    ]);
    return { sent, removed: gone.length };
  }

  /**
   * A followed match's update to its followers: phones get it as data for the
   * app's pinned score, browsers an empty web push (their service worker
   * fetches the score). Phones and browsers that are gone stop following.
   */
  async pushLive(
    live: LivePush,
    to: readonly Follower[],
  ): Promise<{ sent: number; removed: number }> {
    const phones = to
      .filter((x) => x.platform === 'android')
      .map((x) => x.token);
    const webs = to.filter((x) => x.platform === 'web').map((x) => x.token);
    const gone: string[] = [];
    let sent = 0;
    const count = (token: string, outcome: PushOutcome) => {
      if (outcome === 'ok') sent++;
      else if (outcome === 'gone') gone.push(token);
    };

    if (phones.length && this.fcm.configured) {
      const data = liveData(live);
      const android = {
        priority: 'HIGH',
        ttl: live.final ? '3600s' : live.big ? '600s' : '120s',
        collapse_key: `live-${live.code}`,
      };
      try {
        await eachLimited(phones, 20, async (token) =>
          count(token, await this.fcm.send({ token, data, android })),
        );
      } catch (err) {
        if (!(err instanceof FcmUnavailableError)) throw err;
        this.logger.error({ err }, 'Push to phones is unavailable');
      }
    }

    const topic = `live${live.code}`
      .replace(/[^A-Za-z0-9_-]/g, '')
      .slice(0, 32);
    await eachLimited(webs, 20, async (endpoint) => {
      try {
        count(
          endpoint,
          await this.web.send(endpoint, {
            ttl: live.final ? 3600 : 300,
            // Every score change is time-sensitive; "normal" lets Android hold it back.
            urgency: 'high',
            topic,
          }),
        );
      } catch (err) {
        this.logger.warn({ err }, 'Web push failed');
      }
    });

    if (gone.length) await this.follows.dropTokens(gone);
    return { sent, removed: gone.length };
  }
}

/**
 * One inbox row for one phone. Phones on the app version that draws its own
 * alerts (device "Android rich") get the data only, so the app can stack them
 * and add buttons; older ones get a ready-made notification.
 */
export function noticeMessage(
  n: NotificationRow,
  t: Pick<PushTokenRow, 'token' | 'device'>,
  group: string,
  channel: string,
  badge: number,
): FcmMessage {
  if (/rich/i.test(t.device ?? ''))
    return {
      token: t.token,
      data: {
        type: 'notice',
        id: n.id,
        kind: n.kind,
        group,
        channel,
        title: n.title,
        body: n.body,
        link: n.link,
        club: n.clubId ?? '',
        unread: String(badge),
      },
      android: { priority: 'HIGH', ttl: '86400s' },
    };
  return {
    token: t.token,
    notification: { title: n.title, body: n.body },
    data: {
      id: n.id,
      kind: n.kind,
      link: n.link,
      club: n.clubId ?? '',
      group,
    },
    android: {
      priority: group === 'live' || group === 'reminders' ? 'HIGH' : 'NORMAL',
      // A newer score for the same match replaces the older one.
      collapse_key: n.link || n.id,
      notification: {
        channel_id: channel,
        tag:
          n.kind === 'match_live' || n.kind === 'match_result' ? n.link : n.id,
        icon: 'ic_stat_notify',
        color: '#0F5C46',
        notification_count: badge,
      },
    },
  };
}

/** A live update as Firebase data (values are strings). */
export function liveData(live: LivePush): Record<string, string> {
  return {
    type: 'live',
    match: live.match,
    code: live.code,
    kind: live.kind,
    big: live.big ? '1' : '0',
    final: live.final ? '1' : '0',
    title: live.title ?? '',
    body: live.body,
    teams: live.teams,
    lines: (live.lines ?? []).join('\n'),
    progress: String(live.progress ?? 0),
    max: String(live.max ?? 0),
    seq: String(live.seq),
  };
}
