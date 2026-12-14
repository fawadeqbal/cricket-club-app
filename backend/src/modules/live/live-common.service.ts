import { Injectable } from '@nestjs/common';
import { and, eq } from 'drizzle-orm';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { clubMembers, clubs, profiles } from '../../database/schema/index.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { DestinationsRepository } from './destinations.repository.js';
import type { DeviceRow } from './devices.repository.js';
import {
  type CameraRow,
  liveRecently,
  pgTrim,
  usableBasics,
} from './live.rules.js';
import { RelayConfigRepository } from './relay-config.repository.js';

/** What camera_join and camera_pair send the camera page (legacy relay_private.camera_payload). Never the stream key. */
export interface CameraPayload {
  state: 'ok';
  id: string;
  token: string;
  title: string;
  subtitle: string;
  club: string | null;
  destination: { name: string; kind: string } | null;
  overlay: unknown;
  overlaySeq: number;
  showStrip: boolean;
  showPopups: boolean;
  cameraState: string;
  /** The relay's https address ('' when not set). */
  relay: string;
  secure: boolean;
  device: DeviceStatus | null;
}

export interface DeviceStatus {
  status: string;
  code: string;
}

export const deviceStatus = (d: DeviceRow | null): DeviceStatus | null =>
  d ? { status: d.status, code: d.code } : null;

/** A plan answer per club, kept for one request that checks many links. */
export type PlanCache = Map<string, boolean>;

export const LIVE_PRO_MESSAGE =
  'Live streaming is a Pro feature. Start the free trial or upgrade to Pro.';

/** Rules several live services share (legacy camera_usable, scorer_name, camera_payload, destination_in_club, require_live_stream). */
@Injectable()
export class LiveCommon {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly entitlements: EntitlementsService,
    private readonly destinations: DestinationsRepository,
    private readonly relayConfig: RelayConfigRepository,
  ) {}

  /**
   * A link works while the scorer hasn't stopped it, before its end time, for
   * a day after it was made or last used, and while the club has Live (a
   * stream already on air may finish, up to 6 hours). Legacy camera_usable.
   */
  async usable(
    c: CameraRow,
    db: DbOrTx = this.db,
    cache?: PlanCache,
  ): Promise<boolean> {
    if (!usableBasics(c)) return false;
    if (liveRecently(c)) return true;
    const known = cache?.get(c.clubId);
    if (known !== undefined) return known;
    const has = await this.entitlements.has(c.clubId, 'liveStream', db);
    cache?.set(c.clubId, has);
    return has;
  }

  /** require_live_stream: new destinations, links and club settings need Live in the plan. */
  async assertLive(clubId: string, db: DbOrTx = this.db): Promise<void> {
    await this.entitlements.assertFeature(
      clubId,
      'liveStream',
      LIVE_PRO_MESSAGE,
      db,
    );
  }

  /** destination_in_club: a link or the club's settings may only use the club's own destinations. */
  async assertDestinationInClub(
    destinationId: string | null | undefined,
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<void> {
    if (!destinationId) return;
    if (!(await this.destinations.findInClub(destinationId, clubId, db)))
      throw Errors.forbidden(
        'That destination belongs to another club',
        'DESTINATION_OTHER_CLUB',
      );
  }

  /** How the scorer is named on a decision: their member name, else their profile name, else "A scorer". */
  async scorerName(
    userId: string,
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<string> {
    const [m] = await db
      .select({ name: clubMembers.name })
      .from(clubMembers)
      .where(
        and(
          eq(clubMembers.clubId, clubId),
          eq(clubMembers.profileId, userId),
          eq(clubMembers.status, 'active'),
        ),
      )
      .limit(1);
    const member = pgTrim(m?.name ?? '');
    if (member) return member;
    const [p] = await db
      .select({ name: profiles.name })
      .from(profiles)
      .where(eq(profiles.id, userId))
      .limit(1);
    return pgTrim(p?.name ?? '') || 'A scorer';
  }

  async clubName(clubId: string, db: DbOrTx = this.db): Promise<string | null> {
    const [row] = await db
      .select({ name: clubs.name })
      .from(clubs)
      .where(eq(clubs.id, clubId))
      .limit(1);
    return row?.name ?? null;
  }

  relayUrl(db: DbOrTx = this.db): Promise<string> {
    return this.relayConfig.url(db);
  }

  /** What the camera page needs to start: the match, where it posts, the strip, the relay address. */
  async payload(
    c: CameraRow,
    dev: DeviceRow | null,
    db: DbOrTx = this.db,
  ): Promise<CameraPayload> {
    return {
      state: 'ok',
      id: c.id,
      token: c.token,
      title: c.title,
      subtitle: c.subtitle,
      club: await this.clubName(c.clubId, db),
      destination: await this.destinations.nameAndKind(c.destinationId, db),
      overlay: c.overlay,
      overlaySeq: c.overlaySeq,
      showStrip: c.showStrip,
      showPopups: c.showPopups,
      cameraState: c.state,
      relay: await this.relayUrl(db),
      secure: c.secure,
      device: deviceStatus(dev),
    };
  }
}
