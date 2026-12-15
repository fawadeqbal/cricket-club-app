import { Injectable } from '@nestjs/common';
import { and, eq, isNull, lt, or, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { appSettings, relayConfig } from '../../database/schema/index.js';

/** The studio heartbeat as studio_watch reads it, with the timestamps in the legacy keys' text form. */
export interface StudioWatchState {
  studio: boolean;
  seenAt: Date | null;
  alertedAt: Date | null;
  /** studio_seen_at::text in UTC, e.g. 2026-12-14 10:05:03.123456+00 (the legacy dedupe key). */
  seenText: string | null;
  alertedText: string | null;
  /** studio_seen_at as HH12:MI AM in Pakistan time. */
  seenClock: string | null;
  /** Not seen for 3 minutes (or never). */
  quiet: boolean;
  /** Seen again after the alert went out. */
  backSinceAlert: boolean;
}

/** The config row keeps its updated_at (when the relay was set up): heartbeats don't touch it. */
const keepUpdatedAt = { updatedAt: sql`${relayConfig.updatedAt}` };

/**
 * relay_private.config: the relay's address (set by whoever installs the
 * relay, as before), whether the studio is on, and its heartbeat. The relay's
 * secret now comes from RELAY_SECRET (secret_hash is no longer read).
 */
@Injectable()
export class RelayConfigRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /** The relay's https address, '' when not set (coalesce(url, '')). */
  async url(db: DbOrTx = this.db): Promise<string> {
    const [row] = await db
      .select({ url: relayConfig.url })
      .from(relayConfig)
      .where(eq(relayConfig.id, 1))
      .limit(1);
    return row?.url ?? '';
  }

  /** The platform's switch for live video on club websites (app_settings). */
  async websiteVideoOn(db: DbOrTx = this.db): Promise<boolean> {
    const [row] = await db
      .select({ on: appSettings.websiteVideoOn })
      .from(appSettings)
      .where(eq(appSettings.id, 1))
      .limit(1);
    return row?.on ?? true;
  }

  /** Whether the relay's studio adds the strip (camera_studio). */
  async studioOn(db: DbOrTx = this.db): Promise<boolean> {
    const [row] = await db
      .select({ studio: relayConfig.studio })
      .from(relayConfig)
      .where(eq(relayConfig.id, 1))
      .limit(1);
    return row?.studio ?? false;
  }

  /** Notes that the studio asked for its links, at most once a minute. */
  async studioSeen(): Promise<void> {
    await this.db
      .update(relayConfig)
      .set({ studioSeenAt: sql`now()`, ...keepUpdatedAt })
      .where(
        and(
          eq(relayConfig.id, 1),
          or(
            isNull(relayConfig.studioSeenAt),
            lt(relayConfig.studioSeenAt, sql`now() - interval '60 seconds'`),
          ),
        ),
      );
  }

  async watchState(): Promise<StudioWatchState | null> {
    const [row] = await this.db
      .select({
        studio: relayConfig.studio,
        seenAt: relayConfig.studioSeenAt,
        alertedAt: relayConfig.studioAlertedAt,
        seenText: sql<
          string | null
        >`(${relayConfig.studioSeenAt} at time zone 'UTC')::text || '+00'`,
        alertedText: sql<
          string | null
        >`(${relayConfig.studioAlertedAt} at time zone 'UTC')::text || '+00'`,
        seenClock: sql<
          string | null
        >`to_char(${relayConfig.studioSeenAt} at time zone 'Asia/Karachi', 'HH12:MI AM')`,
        quiet: sql<boolean>`(${relayConfig.studioSeenAt} is null or ${relayConfig.studioSeenAt} < now() - interval '3 minutes')`,
        backSinceAlert: sql<boolean>`coalesce(${relayConfig.studioSeenAt} > ${relayConfig.studioAlertedAt}, false)`,
      })
      .from(relayConfig)
      .where(eq(relayConfig.id, 1))
      .limit(1);
    return row ?? null;
  }

  async setAlerted(on: boolean): Promise<void> {
    await this.db
      .update(relayConfig)
      .set({ studioAlertedAt: on ? sql`now()` : null, ...keepUpdatedAt })
      .where(eq(relayConfig.id, 1));
  }
}
