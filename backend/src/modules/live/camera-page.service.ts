import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import { CamerasRepository } from './cameras.repository.js';
import { ClubLiveRepository } from './club-live.repository.js';
import { DestinationsRepository } from './destinations.repository.js';
import { type DeviceRow, DevicesRepository } from './devices.repository.js';
import type {
  CameraJoinDto,
  CameraPairDto,
  CameraReportDto,
  ClubCameraReportDto,
} from './dto/camera-page.dto.js';
import {
  type CameraPayload,
  deviceStatus,
  type DeviceStatus,
  LiveCommon,
} from './live-common.service.js';
import {
  CAMERA_INFO_MAX,
  type CameraRow,
  deviceCode,
  deviceName,
  jsonbTextLength,
  keyHash,
  keyOk,
  normToken,
  pgTrim,
} from './live.rules.js';
import { RelayConfigRepository } from './relay-config.repository.js';

const STATES = ['waiting', 'live', 'reconnecting', 'ended'];
const MAX_WAITING = 5;

/** A link that can't be used any more: what the page shows instead. */
export interface EndedAnswer {
  state: 'ended';
  title: string;
  club: string | null;
  camera: unknown;
  liveSince: Date | null;
  endedAt: Date | null;
  overlay: unknown;
}

export type JoinAnswer =
  | { state: 'missing' }
  | EndedAnswer
  | { state: 'update' | 'expired' | 'taken' | 'busy'; title: string }
  | CameraPayload;

export type PairAnswer = { state: 'expired' } | CameraPayload;

/** What camera_report sends back (every 1.5 s), without the device. */
export type ReportCore =
  | { state: 'missing' }
  | { state: 'ended'; stop: true }
  /** Stopped, or a secure link's device that isn't allowed (stop unless it waits). */
  | { state: 'ok'; stop: boolean }
  | {
      state: 'ok';
      stop: boolean;
      /** The strip, when the page's number is not the link's. */
      overlay: unknown;
      overlaySeq: number;
      showStrip: boolean;
      showPopups: boolean;
      /** The relay's report: { state: sending | retrying | idle, note, at }. */
      relay: unknown;
      /** The relay's studio draws the strip. */
      studio: boolean;
      /** The scorer has gone live: the page sends its picture. */
      onAir: boolean;
    };

export type ReportAnswer = ReportCore & { device: DeviceStatus | null };

export type ClubReportAnswer =
  | { state: 'missing' }
  | {
      state: 'ok';
      club: string | null;
      destination: { name: string; kind: string } | null;
      relay: string;
      /** The match link the club camera should join now. */
      link: { token: string; title: string } | null;
    };

/**
 * The public camera page (/cam/#<token>): anonymous callers, allowed by the
 * camera token in the link (and, on secure links, by an allowed device key).
 * Legacy camera_join, camera_pair, camera_report (+ relay_private.
 * camera_report_any), camera_studio, club_camera_report.
 */
@Injectable()
export class CameraPageService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly cameras: CamerasRepository,
    private readonly devices: DevicesRepository,
    private readonly destinations: DestinationsRepository,
    private readonly clubLive: ClubLiveRepository,
    private readonly relayConfig: RelayConfigRepository,
    private readonly common: LiveCommon,
    private readonly events: DomainEvents,
  ) {}

  /**
   * Opens a link. Without a key (pages from before keys) a secure link says
   * 'update'. With one, a new device joins: allowed at once, or waiting for
   * the scorer when the link asks for approval; at most 5 waiting, none once
   * a device is allowed or after join_until.
   */
  async join(dto: CameraJoinDto): Promise<JoinAnswer> {
    const token = normToken(dto.token);
    if (dto.key === undefined) {
      const c = await this.cameras.findByToken(token);
      if (!c) return { state: 'missing' };
      if (!(await this.common.usable(c))) return this.ended(c);
      if (c.secure) return { state: 'update', title: c.title };
      return this.common.payload(c, null);
    }
    return this.db.transaction(async (tx): Promise<JoinAnswer> => {
      const c = await this.cameras.findByToken(token, tx, true);
      if (!c) return { state: 'missing' };
      if (!(await this.common.usable(c, tx))) return this.ended(c, tx);
      if (!c.secure) return this.common.payload(c, null, tx);
      if (!keyOk(dto.key)) throw Errors.badRequest('bad key', 'BAD_KEY');
      let dev = await this.devices.findByKey(c.id, dto.key, tx);
      if (!dev) {
        if (c.joinUntil && c.joinUntil.getTime() < Date.now())
          return { state: 'expired', title: c.title };
        if (await this.devices.hasAllowed(c.id, tx))
          return { state: 'taken', title: c.title };
        if ((await this.devices.countWaiting(c.id, tx)) >= MAX_WAITING)
          return { state: 'busy', title: c.title };
        dev = await this.devices.insert(
          {
            linkId: c.id,
            clubId: c.clubId,
            keyHash: keyHash(dto.key),
            name: deviceName(dto.device),
            code: deviceCode(),
            via: 'link',
            status: c.approval ? 'waiting' : 'allowed',
            decidedAt: c.approval ? null : new Date(),
          },
          tx,
        );
      } else {
        const name = pgTrim(dto.device ?? '');
        dev = await this.devices.update(
          dev.id,
          { lastSeenAt: new Date(), ...(name && { name: name.slice(0, 60) }) },
          tx,
        );
      }
      return this.common.payload(c, dev, tx);
    });
  }

  /**
   * The page that scanned the scorer's pairing QR: allowed at once (the
   * scorer was standing there); the code works once; a device allowed before
   * is removed.
   */
  async pair(dto: CameraPairDto): Promise<PairAnswer> {
    if (!keyOk(dto.key)) throw Errors.badRequest('bad key', 'BAD_KEY');
    const key = dto.key;
    return this.db.transaction(async (tx): Promise<PairAnswer> => {
      const c = await this.cameras.findByPairCode(normToken(dto.code), tx);
      if (!c || !(await this.common.usable(c, tx))) return { state: 'expired' };
      await this.cameras.update(c.id, { pairCode: null, pairUntil: null }, tx);
      const hash = keyHash(key);
      await this.devices.removeOtherAllowed(c.id, hash, 'Pairing QR', tx);
      const decided = {
        status: 'allowed',
        via: 'qr',
        decidedAt: new Date(),
        decidedName: 'Pairing QR',
      };
      const dev = await this.devices.upsertAllowed(
        {
          linkId: c.id,
          clubId: c.clubId,
          keyHash: hash,
          name: deviceName(dto.device),
          code: deviceCode(),
          ...decided,
        },
        decided,
        tx,
      );
      return this.common.payload(c, dev, tx);
    });
  }

  /**
   * How the stream is going, every second or two; the strip comes back when
   * it changed. On a secure link only an allowed device reports (a waiting
   * one keeps waiting, others stop). Without a key (pages from before keys)
   * secure links stop.
   */
  async report(dto: CameraReportDto): Promise<ReportAnswer> {
    const token = normToken(dto.token);
    const { answer, ended } = await this.db.transaction(
      async (
        tx,
      ): Promise<{ answer: ReportAnswer; ended: CameraRow | null }> => {
        let dev: DeviceRow | null = null;
        const c = await this.cameras.findByToken(token, tx);
        if (c?.secure) {
          if (dto.key === undefined)
            return {
              answer: { state: 'ok', stop: true, device: null },
              ended: null,
            };
          dev = await this.devices.findByKey(c.id, dto.key, tx);
          if (!dev || dev.status !== 'allowed')
            return {
              answer: {
                state: 'ok',
                stop: dev?.status !== 'waiting',
                device: deviceStatus(dev),
              },
              ended: null,
            };
          await this.devices.update(dev.id, { lastSeenAt: new Date() }, tx);
        }
        const r = await this.reportAny(token, dto, tx);
        return {
          answer: { ...r.answer, device: deviceStatus(dev) },
          ended: r.ended,
        };
      },
    );
    if (ended)
      this.events.emit('live.camera.stopped', {
        cameraId: ended.id,
        clubId: ended.clubId,
        reason: 'ended',
      });
    return answer;
  }

  /** Whether the relay's studio adds the strip, so the page sends a clean picture. */
  async studio(): Promise<{ studio: boolean; website: boolean }> {
    const [studio, website] = await Promise.all([
      this.relayConfig.studioOn(),
      this.relayConfig.websiteVideoOn(),
    ]);
    // The website's video needs the studio, and the platform's switch on.
    return { studio, website: studio && website };
  }

  /**
   * The club camera checks in every few seconds and gets the match link to
   * join when the scorer starts a match with Live on (the newest usable
   * link made for the club camera).
   */
  async clubReport(dto: ClubCameraReportDto): Promise<ClubReportAnswer> {
    const camera = dto.camera ?? null;
    if (camera !== null && jsonbTextLength(camera) > CAMERA_INFO_MAX)
      throw Errors.badRequest('camera info too long', 'CAMERA_INFO_TOO_LONG');
    return this.db.transaction(async (tx): Promise<ClubReportAnswer> => {
      const cl = await this.clubLive.findByCameraToken(
        normToken(dto.token),
        tx,
      );
      if (!cl) return { state: 'missing' };
      await this.clubLive.cameraSeen(cl.clubId, camera, tx);
      const cache = new Map<string, boolean>();
      let link: { token: string; title: string } | null = null;
      for (const c of await this.cameras.autoCandidates(cl.clubId, tx)) {
        if (await this.common.usable(c, tx, cache)) {
          link = { token: c.token, title: c.title };
          break;
        }
      }
      return {
        state: 'ok',
        club: await this.common.clubName(cl.clubId, tx),
        destination: await this.destinations.nameAndKind(cl.destinationId, tx),
        relay: await this.common.relayUrl(tx),
        link,
      };
    });
  }

  /**
   * The report itself (legacy relay_private.camera_report_any). Only the
   * scorer starts and ends a stream: a camera that says it ended while the
   * link is still usable only leaves (waiting), and with the studio on a
   * camera that says live before Go live counts as waiting.
   */
  private async reportAny(
    token: string,
    dto: CameraReportDto,
    tx: DbOrTx,
  ): Promise<{ answer: ReportCore; ended: CameraRow | null }> {
    const studioOn = await this.relayConfig.studioOn(tx);
    if (!STATES.includes(dto.state))
      throw Errors.badRequest('bad state', 'BAD_STATE');
    const camera = dto.camera ?? null;
    if (camera !== null && jsonbTextLength(camera) > CAMERA_INFO_MAX)
      throw Errors.badRequest('camera info too long', 'CAMERA_INFO_TOO_LONG');
    const c = await this.cameras.findByToken(token, tx, true);
    if (!c) return { answer: { state: 'missing' }, ended: null };
    if (c.state === 'ended')
      return { answer: { state: 'ended', stop: true }, ended: null };
    const usable = await this.common.usable(c, tx);
    if (!usable && dto.state !== 'ended')
      return { answer: { state: 'ok', stop: true }, ended: null };
    let st = dto.state;
    if (dto.state === 'ended' && usable) st = 'waiting';
    else if (
      studioOn &&
      !c.onAirAt &&
      !c.liveSince &&
      (dto.state === 'live' || dto.state === 'reconnecting')
    )
      st = 'waiting';
    const now = new Date();
    const after = await this.cameras.update(
      c.id,
      {
        state: st,
        ...(camera !== null && { camera }),
        cameraSeenAt: now,
        liveSince: st === 'live' && !c.liveSince ? now : c.liveSince,
        endedAt: st === 'ended' ? now : c.endedAt,
      },
      tx,
    );
    return {
      answer: {
        state: 'ok',
        stop: c.stopRequested || dto.state === 'ended',
        overlay: c.overlaySeq !== (dto.seq ?? -1) ? c.overlay : null,
        overlaySeq: c.overlaySeq,
        showStrip: c.showStrip,
        showPopups: c.showPopups,
        relay: c.relay,
        studio: studioOn,
        onAir: c.onAirAt !== null || (c.liveSince !== null && studioOn),
      },
      ended: st === 'ended' ? after : null,
    };
  }

  private async ended(
    c: CameraRow,
    db: DbOrTx = this.db,
  ): Promise<EndedAnswer> {
    return {
      state: 'ended',
      title: c.title,
      club: await this.common.clubName(c.clubId, db),
      camera: c.camera,
      liveSince: c.liveSince,
      endedAt: c.endedAt,
      overlay: c.overlay,
    };
  }
}
