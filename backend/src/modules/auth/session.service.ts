import { Injectable } from '@nestjs/common';
import {
  and,
  desc,
  eq,
  gt,
  isNull,
  lt,
  min,
  ne,
  notExists,
  or,
  sql,
} from 'drizzle-orm';
import { Errors } from '../../common/errors/app.exception.js';
import { AppConfig } from '../../config/app-config.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx, Tx } from '../../database/database.types.js';
import {
  accountEvents,
  accountSessions,
  authSessions,
  ipPlaces,
  platformAdmins,
  refreshTokens,
  users,
} from '../../database/schema/index.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser } from '../access/auth-user.js';
import type { PlatformRole } from '../access/permissions.js';
import type { DeviceInfo } from './dto/device.dto.js';
import { TokenService } from './token.service.js';

/** One device session as the app's "Security & devices" screen shows it. */
export interface SessionView {
  sessionId: string;
  current: boolean;
  deviceName: string;
  platform: string;
  os: string;
  appVersion: string;
  method: string;
  userAgent: string;
  ip: string | null;
  city: string | null;
  region: string | null;
  country: string | null;
  network: string | null;
  createdAt: Date;
  lastSeenAt: Date;
  isNewDevice: boolean;
  reviewed: boolean;
}

export interface HistoryEntry {
  kind: string;
  at: Date;
  sessionId: string | null;
  deviceName: string;
  platform: string;
  method: string | null;
  ip: string | null;
  city: string | null;
  region: string | null;
  country: string | null;
  isNewDevice: boolean;
  times: number;
  byDevice: string | null;
  thisDevice: boolean;
}

export type RefreshOutcome =
  | {
      ok: true;
      userId: string;
      email: string | null;
      sessionId: string;
      refreshToken: string;
    }
  | {
      ok: false;
      code:
        | 'REFRESH_TOKEN_INVALID'
        | 'REFRESH_TOKEN_REUSED'
        | 'REFRESH_TOKEN_EXPIRED'
        | 'SESSION_ENDED';
    };

const DAY = 86_400_000;

/**
 * Device sessions, refresh-token rotation and the sign-in history.
 * Ports supabase/migrations/20261229000000_account_sessions.sql.
 */
@Injectable()
export class SessionService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly config: AppConfig,
    private readonly tokens: TokenService,
    private readonly events: DomainEvents,
  ) {}

  /** The caller behind an access token, or null when the session or user is gone or blocked. */
  async loadAuthUser(
    userId: string,
    sessionId: string,
  ): Promise<AuthUser | null> {
    const [row] = await this.db
      .select({
        id: users.id,
        email: users.email,
        bannedUntil: users.bannedUntil,
        notAfter: authSessions.notAfter,
        platformRole: platformAdmins.role,
      })
      .from(authSessions)
      .innerJoin(users, eq(users.id, authSessions.userId))
      .leftJoin(platformAdmins, eq(platformAdmins.userId, users.id))
      .where(
        and(eq(authSessions.id, sessionId), eq(authSessions.userId, userId)),
      )
      .limit(1);
    if (!row) return null;
    const now = Date.now();
    if (row.notAfter && row.notAfter.getTime() <= now) return null;
    if (row.bannedUntil && row.bannedUntil.getTime() > now) return null;
    return {
      id: row.id,
      email: row.email,
      sessionId,
      platformRole: (row.platformRole as PlatformRole | null) ?? null,
    };
  }

  /** Opens a session for a sign-in: the session row, its first refresh token, and the device record. */
  async start(
    tx: Tx,
    input: {
      userId: string;
      ip: string | null;
      userAgent: string;
      device: DeviceInfo;
      method: string;
    },
  ): Promise<{ sessionId: string; refreshToken: string }> {
    const [s] = await tx
      .insert(authSessions)
      .values({
        userId: input.userId,
        ip: input.ip,
        userAgent: input.userAgent,
      })
      .returning({ id: authSessions.id, createdAt: authSessions.createdAt });
    const refresh = this.tokens.newRefreshToken();
    await tx
      .insert(refreshTokens)
      .values({ sessionId: s!.id, tokenHash: refresh.hash });
    await this.recordDevice(tx, {
      ...input,
      sessionId: s!.id,
      createdAt: s!.createdAt,
    });
    return { sessionId: s!.id, refreshToken: refresh.token };
  }

  /**
   * First sight of a session: device details, the "new device?" decision and
   * the history row. A device is new when the account had sessions before and
   * this device key was never used on it (legacy touch_session).
   */
  private async recordDevice(
    tx: Tx,
    p: {
      userId: string;
      sessionId: string;
      createdAt: Date;
      device: DeviceInfo;
      method: string;
      ip: string | null;
    },
  ): Promise<void> {
    const k = p.device.key;
    const [first] = await tx
      .select({ at: min(accountSessions.createdAt) })
      .from(accountSessions)
      .where(
        and(
          eq(accountSessions.userId, p.userId),
          ne(accountSessions.sessionId, p.sessionId),
        ),
      );
    let isNew = false;
    if (first?.at && p.createdAt > first.at) {
      if (!k) {
        isNew = true;
      } else {
        const [seenSession] = await tx
          .select({ id: accountSessions.sessionId })
          .from(accountSessions)
          .where(
            and(
              eq(accountSessions.userId, p.userId),
              ne(accountSessions.sessionId, p.sessionId),
              eq(accountSessions.deviceKey, k),
            ),
          )
          .limit(1);
        const [seenEvent] = await tx
          .select({ id: accountEvents.id })
          .from(accountEvents)
          .where(
            and(
              eq(accountEvents.userId, p.userId),
              eq(accountEvents.kind, 'signed_in'),
              eq(accountEvents.deviceKey, k),
            ),
          )
          .limit(1);
        isNew = !seenSession && !seenEvent;
      }
    }
    const now = new Date();
    await tx.insert(accountSessions).values({
      sessionId: p.sessionId,
      userId: p.userId,
      deviceKey: k,
      deviceName: p.device.name,
      platform: p.device.platform,
      os: p.device.os,
      appVersion: p.device.appVersion,
      method: p.method,
      ip: p.ip,
      createdAt: p.createdAt,
      lastSeenAt: now,
      isNewDevice: isNew,
      reviewedAt: isNew ? null : now,
    });
    await tx.insert(accountEvents).values({
      userId: p.userId,
      kind: 'signed_in',
      sessionId: p.sessionId,
      deviceKey: k,
      deviceName: p.device.name,
      platform: p.device.platform,
      method: p.method,
      ip: p.ip,
      isNewDevice: isNew,
      createdAt: p.createdAt,
    });
    // Keep 90 days of history.
    const cutoff = new Date(now.getTime() - 90 * DAY);
    await tx
      .delete(accountEvents)
      .where(
        and(
          eq(accountEvents.userId, p.userId),
          lt(accountEvents.createdAt, cutoff),
        ),
      );
    await tx
      .delete(accountSessions)
      .where(
        and(
          eq(accountSessions.userId, p.userId),
          lt(accountSessions.endedAt, cutoff),
        ),
      );
    await tx
      .delete(accountSessions)
      .where(
        and(
          eq(accountSessions.userId, p.userId),
          isNull(accountSessions.endedAt),
          lt(accountSessions.lastSeenAt, cutoff),
          notExists(
            tx
              .select({ id: authSessions.id })
              .from(authSessions)
              .where(eq(authSessions.id, accountSessions.sessionId)),
          ),
        ),
      );
  }

  /**
   * Spends a refresh token for a new one. A token used again after the grace
   * period means it was copied: the whole session ends.
   */
  async refresh(
    rawToken: string,
    meta: { ip: string | null; userAgent: string },
  ): Promise<RefreshOutcome> {
    let ended:
      { userId: string; sessionId: string; reason: string } | undefined;
    const outcome = await this.db.transaction(
      async (tx): Promise<RefreshOutcome> => {
        const [row] = await tx
          .select()
          .from(refreshTokens)
          .where(
            eq(refreshTokens.tokenHash, this.tokens.hashRefreshToken(rawToken)),
          )
          .limit(1)
          .for('update');
        if (!row) return { ok: false, code: 'REFRESH_TOKEN_INVALID' };
        const [session] = await tx
          .select({
            id: authSessions.id,
            userId: authSessions.userId,
            notAfter: authSessions.notAfter,
          })
          .from(authSessions)
          .where(eq(authSessions.id, row.sessionId))
          .limit(1)
          .for('update');
        if (!session) return { ok: false, code: 'SESSION_ENDED' };
        const [u] = await tx
          .select({ email: users.email, bannedUntil: users.bannedUntil })
          .from(users)
          .where(eq(users.id, session.userId));
        const s = {
          ...session,
          email: u?.email ?? null,
          bannedUntil: u?.bannedUntil ?? null,
        };
        const now = Date.now();
        if (
          (s.notAfter && s.notAfter.getTime() <= now) ||
          (s.bannedUntil && s.bannedUntil.getTime() > now)
        ) {
          return { ok: false, code: 'SESSION_ENDED' };
        }
        if (
          row.createdAt.getTime() <
          now - this.config.get('REFRESH_TOKEN_TTL_DAYS') * DAY
        ) {
          await this.endSessionTx(tx, s.userId, s.id, 'expired', 'expired');
          ended = { userId: s.userId, sessionId: s.id, reason: 'expired' };
          return { ok: false, code: 'REFRESH_TOKEN_EXPIRED' };
        }
        if (row.usedAt) {
          const grace = this.config.get('REFRESH_REUSE_GRACE_SECONDS') * 1000;
          if (now - row.usedAt.getTime() > grace) {
            await this.endSessionTx(tx, s.userId, s.id, 'reuse', 'security');
            ended = { userId: s.userId, sessionId: s.id, reason: 'reuse' };
            return { ok: false, code: 'REFRESH_TOKEN_REUSED' };
          }
        } else {
          await tx
            .update(refreshTokens)
            .set({ usedAt: new Date(now) })
            .where(eq(refreshTokens.id, row.id));
        }
        const next = this.tokens.newRefreshToken();
        await tx
          .insert(refreshTokens)
          .values({ sessionId: s.id, tokenHash: next.hash });
        await tx
          .update(authSessions)
          .set({
            refreshedAt: new Date(now),
            updatedAt: new Date(now),
            ip: meta.ip ?? undefined,
            userAgent: meta.userAgent || undefined,
          })
          .where(eq(authSessions.id, s.id));
        await tx
          .update(accountSessions)
          .set({ lastSeenAt: new Date(now) })
          .where(eq(accountSessions.sessionId, s.id));
        // Spent tokens older than the grace period are no longer needed to detect reuse after a day.
        await tx
          .delete(refreshTokens)
          .where(
            and(
              eq(refreshTokens.sessionId, s.id),
              lt(refreshTokens.usedAt, new Date(now - DAY)),
            ),
          );
        return {
          ok: true,
          userId: s.userId,
          email: s.email,
          sessionId: s.id,
          refreshToken: next.token,
        };
      },
    );
    if (ended) this.events.emit('auth.session.ended', ended);
    return outcome;
  }

  /** "Still signed in?" check-in from the app: updates the device and returns new-device alerts. */
  async touch(
    user: AuthUser,
    device: DeviceInfo,
    ip: string | null,
  ): Promise<{ state: 'ok'; alerts: SessionView[] }> {
    const [current] = await this.db
      .select({
        deviceName: accountSessions.deviceName,
        platform: accountSessions.platform,
        os: accountSessions.os,
        appVersion: accountSessions.appVersion,
        deviceKey: accountSessions.deviceKey,
      })
      .from(accountSessions)
      .where(eq(accountSessions.sessionId, user.sessionId))
      .limit(1);
    if (current) {
      await this.db
        .update(accountSessions)
        .set({
          lastSeenAt: new Date(),
          ip: ip ?? undefined,
          deviceName: device.name || current.deviceName,
          // Legacy touch_session wrote the platform with the session's first
          // check-in; here the row starts at sign-in, so fill it if unknown.
          platform: current.platform || device.platform,
          os: device.os || current.os,
          appVersion: device.appVersion || current.appVersion,
          deviceKey: current.deviceKey || device.key,
        })
        .where(eq(accountSessions.sessionId, user.sessionId));
    } else {
      const [s] = await this.db
        .select({ createdAt: authSessions.createdAt })
        .from(authSessions)
        .where(eq(authSessions.id, user.sessionId));
      if (s) {
        await this.db.transaction((tx) =>
          this.recordDevice(tx, {
            userId: user.id,
            sessionId: user.sessionId,
            createdAt: s.createdAt,
            device,
            method: 'email',
            ip,
          }),
        );
      }
    }
    const alerts = await this.views(this.db, user.id, user.sessionId, {
      onlyAlerts: true,
    });
    return { state: 'ok', alerts };
  }

  /** The person's signed-in devices, this one first. */
  listMine(user: AuthUser): Promise<SessionView[]> {
    return this.views(this.db, user.id, user.sessionId);
  }

  /** Ends another of the person's sessions ("Sign out that device", or "This wasn't me"). */
  async endMine(
    user: AuthUser,
    sessionId: string,
    reason: 'other_device' | 'not_me' = 'other_device',
  ): Promise<boolean> {
    if (sessionId === user.sessionId)
      throw Errors.badRequest('Use sign out for this device', 'USE_SIGN_OUT');
    return this.endSession(
      user.id,
      sessionId,
      reason,
      await this.deviceName(user.sessionId),
    );
  }

  /** Signs out every other device; returns how many. */
  async endOthers(user: AuthUser): Promise<number> {
    const me = await this.deviceName(user.sessionId);
    const others = await this.db
      .select({ id: authSessions.id })
      .from(authSessions)
      .where(
        and(
          eq(authSessions.userId, user.id),
          ne(authSessions.id, user.sessionId),
        ),
      );
    let n = 0;
    for (const s of others)
      if (await this.endSession(user.id, s.id, 'other_device', me)) n++;
    return n;
  }

  /** "Yes, it was me" for a new-device alert. */
  async confirm(user: AuthUser, sessionId: string): Promise<void> {
    await this.db
      .update(accountSessions)
      .set({ reviewedAt: new Date() })
      .where(
        and(
          eq(accountSessions.sessionId, sessionId),
          eq(accountSessions.userId, user.id),
        ),
      );
  }

  /** Signs this device out (legacy note_sign_out + deleting the session). */
  async signOut(user: AuthUser, ip: string | null): Promise<void> {
    await this.db.transaction(async (tx) => {
      const [a] = await tx
        .select()
        .from(accountSessions)
        .where(
          and(
            eq(accountSessions.sessionId, user.sessionId),
            eq(accountSessions.userId, user.id),
          ),
        )
        .limit(1);
      if (a) {
        await tx
          .update(accountSessions)
          .set({ endedAt: new Date(), endedBy: 'self' })
          .where(eq(accountSessions.sessionId, a.sessionId));
        await tx.insert(accountEvents).values({
          userId: a.userId,
          kind: 'signed_out',
          sessionId: a.sessionId,
          deviceKey: a.deviceKey,
          deviceName: a.deviceName,
          platform: a.platform,
          ip: ip ?? a.ip,
        });
      }
      await tx.delete(authSessions).where(eq(authSessions.id, user.sessionId));
    });
    this.events.emit('auth.session.ended', {
      userId: user.id,
      sessionId: user.sessionId,
      reason: 'self',
    });
  }

  /** Sign-ins, sign-outs, codes sent and wrong codes, newest first (90 days). */
  async history(user: AuthUser, limit = 300): Promise<HistoryEntry[]> {
    const rows = await this.db
      .select({ e: accountEvents, p: ipPlaces })
      .from(accountEvents)
      .leftJoin(ipPlaces, eq(ipPlaces.ip, accountEvents.ip))
      .where(eq(accountEvents.userId, user.id))
      .orderBy(desc(accountEvents.createdAt))
      .limit(Math.min(Math.max(limit, 1), 500));
    return rows.map(({ e, p }) => ({
      kind: e.kind,
      at: e.createdAt,
      sessionId: e.sessionId,
      deviceName: e.deviceName,
      platform: e.platform,
      method: e.method,
      ip: e.ip,
      city: p?.city ?? null,
      region: p?.region ?? null,
      country: p?.country ?? null,
      isNewDevice: e.isNewDevice,
      times: e.times,
      byDevice: e.byDevice,
      thisDevice: e.sessionId !== null && e.sessionId === user.sessionId,
    }));
  }

  /** Records "code sent" and "wrong code" in the account's history (legacy note_code_event). */
  async noteCodeEvent(
    email: string,
    kind: 'code_sent' | 'wrong_code',
    device: DeviceInfo,
    ip: string | null,
  ): Promise<void> {
    const [u] = await this.db
      .select({ id: users.id })
      .from(users)
      .where(eq(users.email, email.trim().toLowerCase()))
      .limit(1);
    if (!u) return;
    const hourAgo = new Date(Date.now() - 3_600_000);
    const [count] = await this.db
      .select({ n: sql<number>`count(*)::int` })
      .from(accountEvents)
      .where(
        and(
          eq(accountEvents.userId, u.id),
          or(
            eq(accountEvents.kind, 'code_sent'),
            eq(accountEvents.kind, 'wrong_code'),
          ),
          gt(accountEvents.createdAt, hourAgo),
        ),
      );
    if ((count?.n ?? 0) >= 30) return;
    if (kind === 'wrong_code') {
      const [last] = await this.db
        .select({ id: accountEvents.id })
        .from(accountEvents)
        .where(
          and(
            eq(accountEvents.userId, u.id),
            eq(accountEvents.kind, 'wrong_code'),
            eq(accountEvents.deviceKey, device.key),
            gt(accountEvents.createdAt, new Date(Date.now() - 15 * 60_000)),
          ),
        )
        .orderBy(desc(accountEvents.createdAt))
        .limit(1);
      if (last) {
        await this.db
          .update(accountEvents)
          .set({
            times: sql`${accountEvents.times} + 1`,
            createdAt: new Date(),
            ip: ip ?? sql`${accountEvents.ip}`,
          })
          .where(eq(accountEvents.id, last.id));
        return;
      }
    }
    await this.db.insert(accountEvents).values({
      userId: u.id,
      kind,
      deviceKey: device.key,
      deviceName: device.name,
      platform: device.platform,
      ip,
    });
  }

  /** A person's devices and recent history, for platform admins (legacy admin_user_sessions). */
  async adminView(userId: string): Promise<{
    sessions: SessionView[];
    history: Omit<HistoryEntry, 'thisDevice' | 'sessionId'>[];
  }> {
    const sessions = await this.views(this.db, userId, null);
    const rows = await this.db
      .select({ e: accountEvents, p: ipPlaces })
      .from(accountEvents)
      .leftJoin(ipPlaces, eq(ipPlaces.ip, accountEvents.ip))
      .where(eq(accountEvents.userId, userId))
      .orderBy(desc(accountEvents.createdAt))
      .limit(200);
    const history = rows.map(({ e, p }) => ({
      kind: e.kind,
      at: e.createdAt,
      deviceName: e.deviceName,
      platform: e.platform,
      method: e.method,
      ip: e.ip,
      city: p?.city ?? null,
      region: p?.region ?? null,
      country: p?.country ?? null,
      isNewDevice: e.isNewDevice,
      times: e.times,
      byDevice: e.byDevice,
    }));
    return { sessions, history };
  }

  /** Signs out one or all of a person's devices, as a platform admin (legacy admin_end_user_sessions). */
  async adminEnd(userId: string, sessionId?: string): Promise<number> {
    const rows = await this.db
      .select({ id: authSessions.id })
      .from(authSessions)
      .where(
        and(
          eq(authSessions.userId, userId),
          sessionId ? eq(authSessions.id, sessionId) : undefined,
        ),
      );
    let n = 0;
    for (const s of rows)
      if (await this.endSession(userId, s.id, 'admin', 'admin')) n++;
    return n;
  }

  /** Ends a session: it can't refresh, and its access token stops working (legacy _end_session). */
  async endSession(
    userId: string,
    sessionId: string,
    reason: string,
    byName: string,
  ): Promise<boolean> {
    const done = await this.db.transaction((tx) =>
      this.endSessionTx(tx, userId, sessionId, reason, byName),
    );
    if (done)
      this.events.emit('auth.session.ended', { userId, sessionId, reason });
    return done;
  }

  private async endSessionTx(
    tx: Tx,
    userId: string,
    sessionId: string,
    reason: string,
    byName: string,
  ): Promise<boolean> {
    const [s] = await tx
      .select({ id: authSessions.id, ip: authSessions.ip })
      .from(authSessions)
      .where(
        and(eq(authSessions.id, sessionId), eq(authSessions.userId, userId)),
      )
      .limit(1);
    if (!s) return false;
    const [a] = await tx
      .select()
      .from(accountSessions)
      .where(eq(accountSessions.sessionId, sessionId))
      .limit(1);
    await tx.delete(authSessions).where(eq(authSessions.id, sessionId));
    await tx
      .update(accountSessions)
      .set({ endedAt: new Date(), endedBy: reason })
      .where(eq(accountSessions.sessionId, sessionId));
    await tx.insert(accountEvents).values({
      userId,
      kind: reason === 'not_me' ? 'not_me' : 'signed_out_remote',
      sessionId,
      deviceKey: a?.deviceKey ?? '',
      deviceName: a?.deviceName ?? '',
      platform: a?.platform ?? '',
      ip: a?.ip ?? s.ip,
      byDevice: byName,
    });
    return true;
  }

  private async deviceName(sessionId: string): Promise<string> {
    const [a] = await this.db
      .select({ name: accountSessions.deviceName })
      .from(accountSessions)
      .where(eq(accountSessions.sessionId, sessionId))
      .limit(1);
    return a?.name || 'another device';
  }

  private async views(
    db: DbOrTx,
    userId: string,
    currentSessionId: string | null,
    opts: { onlyAlerts?: boolean } = {},
  ): Promise<SessionView[]> {
    const now = new Date();
    const rows = await db
      .select({ s: authSessions, a: accountSessions, p: ipPlaces })
      .from(authSessions)
      .leftJoin(accountSessions, eq(accountSessions.sessionId, authSessions.id))
      .leftJoin(
        ipPlaces,
        eq(
          ipPlaces.ip,
          sql`coalesce(${accountSessions.ip}, ${authSessions.ip})`,
        ),
      )
      .where(
        and(
          eq(authSessions.userId, userId),
          or(isNull(authSessions.notAfter), gt(authSessions.notAfter, now)),
          opts.onlyAlerts
            ? and(
                currentSessionId
                  ? ne(authSessions.id, currentSessionId)
                  : undefined,
                eq(accountSessions.isNewDevice, true),
                isNull(accountSessions.reviewedAt),
                gt(
                  accountSessions.createdAt,
                  new Date(now.getTime() - 14 * DAY),
                ),
              )
            : undefined,
        ),
      );
    const views = rows.map(({ s, a, p }): SessionView => {
      const seen = [a?.lastSeenAt, s.updatedAt, s.refreshedAt]
        .filter((d): d is Date => !!d)
        .map((d) => d.getTime());
      return {
        sessionId: s.id,
        current: s.id === currentSessionId,
        deviceName: a?.deviceName ?? '',
        platform: a?.platform ?? '',
        os: a?.os ?? '',
        appVersion: a?.appVersion ?? '',
        method: a?.method ?? 'email',
        userAgent: s.userAgent ?? '',
        ip: a?.ip ?? s.ip ?? null,
        city: p?.city ?? null,
        region: p?.region ?? null,
        country: p?.country ?? null,
        network: p?.network ?? null,
        createdAt: s.createdAt,
        lastSeenAt: new Date(Math.max(...seen)),
        isNewDevice: a?.isNewDevice ?? false,
        reviewed: !a || a.reviewedAt !== null,
      };
    });
    if (opts.onlyAlerts)
      return views.sort(
        (x, y) => y.createdAt.getTime() - x.createdAt.getTime(),
      );
    return views.sort(
      (x, y) =>
        Number(y.current) - Number(x.current) ||
        y.lastSeenAt.getTime() - x.lastSeenAt.getTime(),
    );
  }
}
