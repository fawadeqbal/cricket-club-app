import { Injectable } from '@nestjs/common';
import { CamerasRepository } from './cameras.repository.js';
import { DevicesRepository } from './devices.repository.js';
import type {
  DroneCheckDto,
  RelayCheckDto,
  StudioReportDto,
  StudioTokenDto,
} from './dto/relay.dto.js';
import { LiveCommon } from './live-common.service.js';
import { normDroneKey, normToken } from './live.rules.js';
import { RelayConfigRepository } from './relay-config.repository.js';

/** Everything the studio draws for a link, about once a second (legacy studio_feed). */
export type StudioFeed =
  | { stop: true }
  | {
      stop: boolean;
      overlay: unknown;
      overlaySeq: number;
      showStrip: boolean;
      showPopups: boolean;
      fans: unknown;
      background: string;
      note: string;
      onAirAt: Date | null;
      cameraState: string;
      cameraSeenAt: Date | null;
      directorSeenAt: Date | null;
      /** Facebook places (the club's website is always on): 0 for a website-only live. */
      places: number;
      retryAt: Date | null;
      droneKey: string;
      droneShow: string;
      droneCutAt: Date | null;
      /** Seconds left of the drone cut, so the studio's clock needn't agree with ours. */
      droneLeft: number | null;
    };

/**
 * The camera relay (worker and studio), with the shared secret
 * (@ServiceOnly, legacy relay_private.secret_ok). Legacy relay_check,
 * drone_check, studio_links, studio_feed, studio_report.
 */
@Injectable()
export class RelayService {
  constructor(
    private readonly cameras: CamerasRepository,
    private readonly devices: DevicesRepository,
    private readonly relayConfig: RelayConfigRepository,
    private readonly common: LiveCommon,
  ) {}

  /**
   * May this page publish now? A usable link; a secure one only with the key
   * of its allowed device (without a key, links without keys only).
   */
  async check(dto: RelayCheckDto): Promise<{ allowed: boolean }> {
    const c = await this.cameras.findByToken(normToken(dto.token));
    if (!c || !(await this.common.usable(c))) return { allowed: false };
    if (!c.secure) return { allowed: true };
    const dev = await this.devices.findByKey(c.id, dto.key);
    return { allowed: dev?.status === 'allowed' };
  }

  /** May this drone stream? Its key belongs to a link still in use. */
  async droneCheck(dto: DroneCheckDto): Promise<{ allowed: boolean }> {
    const c = await this.cameras.findByDroneKey(normDroneKey(dto.key));
    return { allowed: !!c && (await this.common.usable(c)) };
  }

  /**
   * The links that should be on air now: usable, from Go live (or the first
   * time the camera went live) until they end. Notes the studio's heartbeat
   * (at most once a minute) for studio-watch.
   */
  async studioLinks(): Promise<{ tokens: string[] }> {
    await this.relayConfig.studioSeen();
    const cache = new Map<string, boolean>();
    const tokens: string[] = [];
    for (const c of await this.cameras.onAirCandidates())
      if (await this.common.usable(c, undefined, cache)) tokens.push(c.token);
    return { tokens };
  }

  async studioFeed(dto: StudioTokenDto): Promise<StudioFeed> {
    const c = await this.cameras.findByToken(normToken(dto.token));
    if (!c) return { stop: true };
    return {
      stop: !(await this.common.usable(c)),
      overlay: c.overlay,
      overlaySeq: c.overlaySeq,
      showStrip: c.showStrip,
      showPopups: c.showPopups,
      fans: c.fans,
      background: c.background,
      note: c.note,
      onAirAt: c.onAirAt,
      cameraState: c.state,
      cameraSeenAt: c.cameraSeenAt,
      directorSeenAt: c.directorSeenAt,
      places:
        c.destinationId === null ? 0 : 1 + (c.extraDestinations?.length ?? 0),
      retryAt: c.retryAt,
      droneKey: c.droneKey,
      droneShow: c.droneShow,
      droneCutAt: c.droneCutAt,
      droneLeft:
        c.droneUntil === null
          ? null
          : Math.round(
              Math.max(0, (c.droneUntil.getTime() - Date.now()) / 1000),
            ),
    };
  }

  /** What the studio shows (background, outputs, drone ...), for the scorer's phone. */
  async studioReport(dto: StudioReportDto): Promise<void> {
    await this.cameras.setStudio(normToken(dto.token), dto.state ?? null);
  }
}
