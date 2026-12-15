import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser } from '../access/auth-user.js';
import { type BroadcastView, toBroadcastView } from './broadcast.view.js';
import { type CameraChanges, CamerasRepository } from './cameras.repository.js';
import { DevicesRepository } from './devices.repository.js';
import type {
  CameraFieldsDto,
  CameraSelfDto,
  CreateCameraDto,
  DirectCameraDto,
  UpdateCameraDto,
} from './dto/camera.dto.js';
import { LiveCommon } from './live-common.service.js';
import type { CameraStopReason } from './live.events.js';
import {
  type CameraRow,
  deviceCode,
  deviceName,
  keyHash,
  keyOk,
  PAIR_MS,
  pairCode,
  relayHost,
  sameJson,
} from './live.rules.js';
import { type CameraView, toCameraView } from './live.views.js';
import { RelayConfigRepository } from './relay-config.repository.js';

export const cameraNotFound = () =>
  Errors.notFound('Camera link not found', 'CAMERA_NOT_FOUND');

/** camera_direct's answer: whether this phone directs the link now. */
export type DirectAnswer =
  | { ok: true; directorName: string | null; seq: number }
  | {
      ok: false;
      directorName: string | null;
      directorSeenAt: Date | null;
      seq: number;
    };

/** camera_self's answer. */
export type SelfAnswer =
  { state: 'ended' | 'no_relay' } | { state: 'ok'; token: string; url: string };

export interface DroneAddress {
  server: string;
  key: string;
  url: string;
}

const DIRECTOR_QUIET_MS = 60_000;
const DIRECTOR_LOG_MAX = 20;

const date = (v: string | null | undefined): Date | null | undefined =>
  v === undefined ? undefined : v === null ? null : new Date(v);

/** The columns a scorer may set on a link, from the request. */
function changesOf(dto: CameraFieldsDto): CameraChanges {
  const out: CameraChanges = {
    destinationId: dto.destinationId,
    extraDestinations: dto.extraDestinations,
    title: dto.title,
    subtitle: dto.subtitle,
    post: dto.post,
    auto: dto.auto,
    showStrip: dto.showStrip,
    showPopups: dto.showPopups,
    overlay: dto.overlay,
    overlaySeq: dto.overlaySeq,
    secure: dto.secure,
    approval: dto.approval,
    joinUntil: date(dto.joinUntil),
    onAirAt: date(dto.onAirAt),
    endAt: date(dto.endAt),
    background: dto.background,
    note: dto.note,
    droneShow: dto.droneShow,
    droneUntil: date(dto.droneUntil),
    droneCutAt: date(dto.droneCutAt),
    websiteOn: dto.websiteOn,
  };
  for (const k of Object.keys(out) as (keyof CameraChanges)[])
    if (out[k] === undefined) delete out[k];
  return out;
}

/**
 * Camera links in the scorer's app. Legacy: the live_cameras table through
 * PostgREST (RLS "streamers ...": owner, admin, scorer), its triggers
 * (live_cameras_pro, live_cameras_destination_in_club, camera_link_guard)
 * and camera_direct, camera_retry, camera_self, drone_address,
 * camera_pair_code.
 */
@Injectable()
export class CamerasService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly cameras: CamerasRepository,
    private readonly devices: DevicesRepository,
    private readonly relayConfig: RelayConfigRepository,
    private readonly common: LiveCommon,
    private readonly events: DomainEvents,
  ) {}

  /** A match's links, oldest first. */
  async listForMatch(clubId: string, matchId: string): Promise<CameraView[]> {
    return (await this.cameras.listForMatch(clubId, matchId)).map(toCameraView);
  }

  /** The match's newest link that isn't stopped or ended, from the last day. */
  async active(
    clubId: string,
    matchId: string,
  ): Promise<{ camera: CameraView | null }> {
    const row = await this.cameras.activeForMatch(clubId, matchId);
    return { camera: row ? toCameraView(row) : null };
  }

  async get(clubId: string, id: string): Promise<CameraView> {
    const row = await this.cameras.findWithDest(id, clubId);
    if (!row) throw cameraNotFound();
    return toCameraView(row);
  }

  /** Makes a link: the destination must be the club's own, and Live in the plan. */
  async create(
    user: AuthUser,
    clubId: string,
    dto: CreateCameraDto,
  ): Promise<CameraView> {
    const row = await this.db.transaction(async (tx) => {
      await this.common.assertDestinationInClub(dto.destinationId, clubId, tx);
      await this.common.assertLive(clubId, tx);
      return this.cameras.insert(
        { ...changesOf(dto), clubId, matchId: dto.matchId, createdBy: user.id },
        tx,
      );
    });
    return this.get(clubId, row.id);
  }

  /**
   * Changes a link (note, strip, background, drone, Go live, end time, stop).
   * Its token, club, drone key and what the relay writes never change from
   * the app (legacy camera_link_guard).
   */
  async update(
    clubId: string,
    id: string,
    dto: UpdateCameraDto,
  ): Promise<CameraView> {
    const { before, after } = await this.db.transaction(async (tx) => {
      const c = await this.cameras.findInClub(id, clubId, tx, true);
      if (!c) throw cameraNotFound();
      if (dto.destinationId !== undefined)
        await this.common.assertDestinationInClub(
          dto.destinationId,
          clubId,
          tx,
        );
      assertUnlocked(c, dto);
      const set: CameraChanges = {
        ...changesOf(dto),
        ...(dto.state !== undefined && { state: dto.state }),
        ...(dto.stopRequested !== undefined && {
          stopRequested: dto.stopRequested,
        }),
        ...(dto.endedAt !== undefined && { endedAt: date(dto.endedAt) }),
        ...(dto.liveSince !== undefined && { liveSince: date(dto.liveSince) }),
      };
      if (!Object.keys(set).length) return { before: c, after: c };
      const updated = await this.cameras.update(id, set, tx);
      return { before: c, after: updated! };
    });
    this.stopped(before, after);
    this.placesRemoved(before, after);
    return this.get(clubId, id);
  }

  async remove(clubId: string, id: string): Promise<void> {
    const row = await this.cameras.delete(id, clubId);
    if (!row) throw cameraNotFound();
    this.emitStopped(row, 'deleted');
  }

  /**
   * The director channel: the first phone to write becomes the link's
   * director; another scorer's phone gets ok: false (view only, with Take
   * over). A director not heard from for 60 s frees the link. The newest
   * strip wins; a new director's strip always goes. Legacy camera_direct.
   */
  async direct(
    user: AuthUser,
    clubId: string,
    id: string,
    dto: DirectCameraDto,
  ): Promise<DirectAnswer> {
    if (dto.device.length < 8 || dto.device.length > 64)
      throw Errors.badRequest('bad device', 'BAD_DEVICE');
    return this.db.transaction(async (tx) => {
      const c = await this.cameras.findInClub(id, clubId, tx, true);
      if (!c) throw cameraNotFound();
      const now = new Date();
      let fresh = false;
      const set: CameraChanges = { directorSeenAt: now };
      if (c.director !== dto.device) {
        let how: string;
        if (c.director === null) how = 'first';
        else if (dto.take) how = 'took over';
        else if (
          !c.directorSeenAt ||
          c.directorSeenAt.getTime() < now.getTime() - DIRECTOR_QUIET_MS
        )
          how = 'after a quiet minute';
        else
          return {
            ok: false,
            directorName: c.directorName,
            directorSeenAt: c.directorSeenAt,
            seq: c.overlaySeq,
          };
        const me = await this.common.scorerName(user.id, clubId, tx);
        fresh = true;
        set.director = dto.device;
        set.directorUser = user.id;
        set.directorName = me;
        const log = Array.isArray(c.directorLog) ? c.directorLog : [];
        set.directorLog = [
          { name: me, at: now.toISOString(), how },
          ...log,
        ].slice(0, DIRECTOR_LOG_MAX);
      }
      const overlay = dto.overlay ?? null;
      if (overlay !== null) {
        if (fresh) {
          set.overlay = overlay;
          set.overlaySeq = c.overlaySeq + 1;
        } else if ((dto.seq ?? 0) > c.overlaySeq) {
          set.overlay = overlay;
          set.overlaySeq = dto.seq!;
        }
      }
      const after = await this.cameras.update(c.id, set, tx);
      return {
        ok: true,
        directorName: after!.directorName,
        seq: after!.overlaySeq,
      };
    });
  }

  /** The scorer tapped Retry: the studio asks Facebook again for every place that failed. */
  async retry(clubId: string, id: string): Promise<{ retryAt: Date }> {
    return this.db.transaction(async (tx) => {
      const c = await this.cameras.findInClub(id, clubId, tx);
      if (!c) throw cameraNotFound();
      return { retryAt: await this.cameras.retry(c.id, tx) };
    });
  }

  /**
   * This phone films the link: it becomes the link's one allowed device, the
   * live starts, and the phone gets the relay address for its picture.
   * Legacy camera_self.
   */
  async self(
    user: AuthUser,
    clubId: string,
    id: string,
    dto: CameraSelfDto,
  ): Promise<SelfAnswer> {
    return this.db.transaction(async (tx) => {
      const c = await this.cameras.findInClub(id, clubId, tx, true);
      if (!c) throw cameraNotFound();
      if (!keyOk(dto.key)) throw Errors.badRequest('bad key', 'BAD_KEY');
      if (!(await this.common.usable(c, tx))) return { state: 'ended' };
      const host = relayHost(await this.relayConfig.url(tx));
      if (!host) return { state: 'no_relay' };
      const now = new Date();
      if (c.secure) {
        const hash = keyHash(dto.key);
        await this.devices.removeOtherAllowed(c.id, hash, 'This phone', tx);
        const decided = {
          status: 'allowed',
          via: 'phone',
          decidedAt: now,
          decidedBy: user.id,
          decidedName: 'This phone',
        };
        await this.devices.upsertAllowed(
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
      }
      await this.cameras.update(c.id, { onAirAt: c.onAirAt ?? now }, tx);
      return {
        state: 'ok',
        token: c.token,
        url: `rtmp://${host}/cam_${c.token}${c.secure ? `?key=${dto.key}` : ''}`,
      };
    });
  }

  /** Where the drone streams: server and key apart, and together. Null when the relay has no address yet. */
  async droneAddress(
    clubId: string,
    id: string,
  ): Promise<{ address: DroneAddress | null }> {
    const c = await this.cameras.findInClub(id, clubId);
    if (!c) throw cameraNotFound();
    const host = relayHost(await this.relayConfig.url());
    if (!host) return { address: null };
    return {
      address: {
        server: `rtmp://${host}/live`,
        key: c.droneKey,
        url: `rtmp://${host}/live/${c.droneKey}`,
      },
    };
  }

  /** A pairing code for the QR: works once, for 2 minutes; the link becomes secure. */
  async pairCode(
    clubId: string,
    id: string,
  ): Promise<{ code: string; until: Date }> {
    return this.db.transaction(async (tx) => {
      const c = await this.cameras.findInClub(id, clubId, tx, true);
      if (!c) throw cameraNotFound();
      const code = pairCode();
      const until = new Date(Date.now() + PAIR_MS);
      await this.cameras.update(
        c.id,
        { pairCode: code, pairUntil: until, secure: true },
        tx,
      );
      return { code, until };
    });
  }

  /** The live as its parts (legacy views broadcasts, broadcast_sources, studio_state, broadcast_outputs). */
  async broadcast(clubId: string, id: string): Promise<BroadcastView> {
    const c = await this.cameras.findInClub(id, clubId);
    if (!c) throw cameraNotFound();
    return toBroadcastView(c);
  }

  /** Tells the facebook area a link stopped, when this change stopped it. */
  private stopped(before: CameraRow, after: CameraRow): void {
    if (!before.stopRequested && after.stopRequested)
      this.emitStopped(after, 'stopped');
    else if (before.state !== 'ended' && after.state === 'ended')
      this.emitStopped(after, 'ended');
  }

  /** Tells the facebook area which places this change took off a link that is on air. */
  private placesRemoved(before: CameraRow, after: CameraRow): void {
    if (!before.onAirAt && !before.liveSince) return;
    const places = (c: CameraRow) =>
      c.destinationId === null
        ? []
        : [c.destinationId, ...(c.extraDestinations ?? [])];
    const now = new Set(places(after));
    const removed = [...new Set(places(before))].filter((d) => !now.has(d));
    if (!removed.length) return;
    this.events.emit('live.camera.places.removed', {
      cameraId: after.id,
      clubId: after.clubId,
      removed,
      mainRemoved:
        before.destinationId !== null &&
        before.destinationId !== after.destinationId
          ? before.destinationId
          : null,
    });
  }

  private emitStopped(c: CameraRow, reason: CameraStopReason): void {
    this.events.emit('live.camera.stopped', {
      cameraId: c.id,
      clubId: c.clubId,
      reason,
    });
  }
}

/** camera_link_guard: these details of a link can't be changed from the app. */
function assertUnlocked(c: CameraRow, dto: UpdateCameraDto): void {
  const changed =
    (dto.token !== undefined && dto.token !== c.token) ||
    (dto.clubId !== undefined && dto.clubId !== c.clubId) ||
    (dto.droneKey !== undefined && dto.droneKey !== c.droneKey) ||
    (dto.relay !== undefined && !sameJson(dto.relay, c.relay)) ||
    (dto.fans !== undefined && !sameJson(dto.fans, c.fans));
  if (changed)
    throw Errors.forbidden(
      "These camera link details can't be changed from the app",
      'CAMERA_FIELD_LOCKED',
    );
}
