import { createHash } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { toTimestamp } from './cricket.util.js';
import type {
  PublicMatchView,
  PublicRecentItem,
  PublicWatchView,
} from './cricket.views.js';
import { PublicRepository } from './public.repository.js';

const HOUR = 3_600_000;

/**
 * The public match pages (the website's /m/<code>, the app's shared-link
 * sheet, the web push worker and the link-preview job). Anyone may call
 * these; they show public matches only, and only the ready-made card.
 */
@Injectable()
export class PublicMatchesService {
  constructor(
    private readonly repo: PublicRepository,
    private readonly entitlements: EntitlementsService,
  ) {}

  /** Legacy public_match(code): the card of a public match, by short code or full id. */
  async match(code: string): Promise<PublicMatchView> {
    if (!code || code.length > 64) return { state: 'missing' };
    const m = await this.repo.matchByCode(code);
    if (!m) return { state: 'missing' };
    if (!m.isPublic) return { state: 'private', club: m.clubName ?? null };
    return {
      state: 'ok',
      id: m.id,
      code: m.shortId,
      status: m.status,
      updatedAt: m.updatedAt,
      club: m.clubName ?? null,
      card: m.publicCard,
    };
  }

  /**
   * Legacy public_watch(code): while the studio sends a public match's
   * camera to the club's own page, the relay's WHEP address for it. The
   * address names watch_<start of the SHA-256 of the camera token>, so the
   * page never learns the token (which lets a camera in).
   */
  async watch(code: string): Promise<PublicWatchView> {
    const none: PublicWatchView = { whep: null, showing: null };
    if (!code || code.length > 64) return none;
    const m = await this.repo.matchByCode(code);
    if (!m?.isPublic) return none;
    // The platform switched website video off for every club.
    if (!(await this.repo.websiteVideoOn())) return none;
    const relay = await this.repo.studioRelayUrl();
    if (!relay) return none;
    const now = Date.now();
    let clubHasLive: boolean | undefined;
    for (const c of await this.repo.sendingCameras(m.id)) {
      const studio = (c.studio ?? {}) as Record<string, unknown>;
      // The studio reports at least every 20 s; older than 45 s means it stopped.
      const at = Date.parse(typeof studio.at === 'string' ? studio.at : '');
      if (!(at > now - 45_000)) continue;
      // Legacy camera_usable: the club has Live, or a stream on air may finish (6 h).
      const onAir = !!c.liveSince && c.liveSince.getTime() > now - 6 * HOUR;
      if (!onAir) {
        clubHasLive ??= await this.entitlements.has(c.clubId, 'liveStream');
        if (!clubHasLive) continue;
      }
      const id = createHash('sha256')
        .update(c.token)
        .digest('hex')
        .slice(0, 16);
      const bg = studio.background;
      return {
        whep: `${relay.replace(/\/+$/, '')}/watch_${id}/whep`,
        showing:
          bg === undefined || bg === null
            ? null
            : typeof bg === 'string'
              ? bg
              : JSON.stringify(bg),
      };
    }
    return none;
  }

  /** Legacy public_recent(since): public match and tournament cards changed since then. */
  async recent(since: string): Promise<PublicRecentItem[]> {
    const r = await this.repo.recent(toTimestamp(since));
    return [
      ...r.matches.map((m) => ({
        code: m.code,
        kind: 'm' as const,
        status: m.status,
        updatedAt: m.updatedAt,
        card: m.card,
      })),
      ...r.tournaments.map((t) => ({
        code: t.code,
        kind: 't' as const,
        status: null,
        updatedAt: t.updatedAt,
        card: t.card,
      })),
    ];
  }
}
