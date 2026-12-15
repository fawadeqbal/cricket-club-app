import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, gte, isNotNull, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  appSettings,
  clubs,
  liveCameras,
  matches,
  relayConfig,
  tournaments,
} from '../../database/schema/index.js';
import { usableBasicsSql } from '../live/cameras.repository.js';

/**
 * Reads for the public match pages (legacy public_match, public_recent,
 * public_watch). Tournament cards and camera links belong to other areas;
 * they are only read here, as the legacy functions did.
 */
@Injectable()
export class PublicRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /**
   * One match by its short code (first 8 hex digits of the id, dashes ignored)
   * or its full id; the oldest one when two share a short code.
   */
  async matchByCode(code: string) {
    const short = code.replace(/-/g, '').slice(0, 8).toLowerCase();
    const [row] = await this.db
      .select({
        id: matches.id,
        clubId: matches.clubId,
        shortId: matches.shortId,
        status: matches.status,
        isPublic: matches.isPublic,
        updatedAt: matches.updatedAt,
        publicCard: matches.publicCard,
        clubName: clubs.name,
      })
      .from(matches)
      .leftJoin(clubs, eq(clubs.id, matches.clubId))
      .where(
        and(
          eq(matches.shortId, short),
          code.length < 36
            ? undefined
            : sql`${matches.id}::text = ${code.toLowerCase()}`,
        ),
      )
      .orderBy(asc(matches.createdAt))
      .limit(1);
    return row;
  }

  /** Public match and tournament cards changed since `since` (the job that writes link previews). */
  async recent(since: Date) {
    const ms = await this.db
      .select({
        code: matches.shortId,
        status: matches.status,
        updatedAt: matches.updatedAt,
        card: matches.publicCard,
      })
      .from(matches)
      .where(
        and(
          eq(matches.isPublic, true),
          isNotNull(matches.publicCard),
          gte(matches.updatedAt, since),
        ),
      )
      .orderBy(desc(matches.updatedAt));
    const ts = await this.db
      .select({
        code: tournaments.shortId,
        updatedAt: tournaments.updatedAt,
        card: tournaments.publicCard,
      })
      .from(tournaments)
      .where(
        and(
          eq(tournaments.isPublic, true),
          isNotNull(tournaments.publicCard),
          gte(tournaments.updatedAt, since),
        ),
      )
      .orderBy(desc(tournaments.updatedAt));
    return { matches: ms, tournaments: ts };
  }

  /** The relay's address while the studio runs, else null. */
  /** The platform's switch for live video on club websites (app_settings). */
  async websiteVideoOn(): Promise<boolean> {
    const [row] = await this.db
      .select({ on: appSettings.websiteVideoOn })
      .from(appSettings)
      .where(eq(appSettings.id, 1))
      .limit(1);
    return row?.on ?? true;
  }

  async studioRelayUrl(): Promise<string | null> {
    const [row] = await this.db
      .select({ url: relayConfig.url })
      .from(relayConfig)
      .where(and(eq(relayConfig.id, 1), eq(relayConfig.studio, true)))
      .limit(1);
    return row?.url ? row.url : null;
  }

  /**
   * The match's camera links that can still stream (legacy camera_usable,
   * all but its plan check) and whose studio says it is sending, newest first.
   */
  sendingCameras(matchId: string) {
    return this.db
      .select({
        id: liveCameras.id,
        clubId: liveCameras.clubId,
        token: liveCameras.token,
        studio: liveCameras.studio,
        liveSince: liveCameras.liveSince,
        createdAt: liveCameras.createdAt,
      })
      .from(liveCameras)
      .where(
        and(
          eq(liveCameras.matchId, matchId),
          usableBasicsSql,
          // The scorer switched the website's video off for this live.
          eq(liveCameras.websiteOn, true),
          sql`coalesce(${liveCameras.studio} ->> 'web', ${liveCameras.studio} ->> 'output') = 'sending'`,
        ),
      )
      .orderBy(desc(liveCameras.createdAt));
  }
}
