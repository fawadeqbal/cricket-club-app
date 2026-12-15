import type { ClubLiveRow } from './club-live.repository.js';
import type { CameraWithDest } from './cameras.repository.js';
import type { DestinationRow } from './destinations.repository.js';
import type { DeviceRow } from './devices.repository.js';
import { type CameraRow, jsonField } from './live.rules.js';

/** A saved stream destination, as the app's live settings read it. */
export interface DestinationView {
  id: string;
  clubId: string;
  name: string;
  /** page | profile | group */
  kind: string;
  streamKey: string;
  fbPageId: string | null;
  /** public | friends | only_me */
  audience: string;
  fbAccountId: string | null;
  fbAccountName: string | null;
  followers: number | null;
  liveCheck: unknown;
  cap: string | null;
  createdAt: Date;
  updatedAt: Date;
}

export const toDestinationView = (d: DestinationRow): DestinationView => ({
  id: d.id,
  clubId: d.clubId,
  name: d.name,
  kind: d.kind,
  streamKey: d.streamKey,
  fbPageId: d.fbPageId,
  audience: d.audience,
  fbAccountId: d.fbAccountId,
  fbAccountName: d.fbAccountName,
  followers: d.followers,
  liveCheck: d.liveCheck,
  cap: d.cap,
  createdAt: d.createdAt,
  updatedAt: d.updatedAt,
});

/** The club's live settings and its always-on camera link. */
export interface ClubLiveView {
  clubId: string;
  destinationId: string | null;
  extraDestinations: string[];
  websiteOnly: boolean;
  /** New lives show on the club website too. */
  websiteOn: boolean;
  autoStart: boolean;
  showStrip: boolean;
  showPopups: boolean;
  endAfterResult: boolean;
  /** The club camera's link: /cam/#<cameraToken>. */
  cameraToken: string;
  camera: unknown;
  cameraSeenAt: Date | null;
  updatedAt: Date;
}

export const toClubLiveView = (r: ClubLiveRow): ClubLiveView => ({
  clubId: r.clubId,
  destinationId: r.destinationId,
  extraDestinations: r.extraDestinations,
  websiteOnly: r.websiteOnly,
  websiteOn: r.websiteOn,
  autoStart: r.autoStart,
  showStrip: r.showStrip,
  showPopups: r.showPopups,
  endAfterResult: r.endAfterResult,
  cameraToken: r.cameraToken,
  camera: r.camera,
  cameraSeenAt: r.cameraSeenAt,
  updatedAt: r.updatedAt,
});

/** A camera link as the scorer's app reads it (the app's _cameraCols). */
export interface CameraView {
  id: string;
  clubId: string;
  token: string;
  matchId: string;
  destinationId: string | null;
  extraDestinations: string[];
  title: string;
  subtitle: string;
  /** waiting | live | reconnecting | ended */
  state: string;
  camera: unknown;
  cameraSeenAt: Date | null;
  relay: unknown;
  liveSince: Date | null;
  stopRequested: boolean;
  endedAt: Date | null;
  createdAt: Date;
  overlaySeq: number;
  showStrip: boolean;
  showPopups: boolean;
  auto: boolean;
  endAt: Date | null;
  fans: unknown;
  onAirAt: Date | null;
  /** auto | camera | score */
  background: string;
  studio: unknown;
  note: string;
  director: string | null;
  directorName: string | null;
  directorSeenAt: Date | null;
  secure: boolean;
  approval: boolean;
  joinUntil: Date | null;
  lives: unknown;
  post: unknown;
  /** off | full | corner */
  droneShow: string;
  droneUntil: Date | null;
  droneCutAt: Date | null;
  /** The club website shows the video. */
  websiteOn: boolean;
  /** The fans' poll on the strip (overlay->poll). */
  poll: unknown;
  /** The main destination's kind and name. */
  dest: { kind: string; name: string } | null;
}

export function toCameraView({
  camera: c,
  destKind,
  destName,
}: CameraWithDest): CameraView {
  return {
    id: c.id,
    clubId: c.clubId,
    token: c.token,
    matchId: c.matchId,
    destinationId: c.destinationId,
    extraDestinations: c.extraDestinations,
    title: c.title,
    subtitle: c.subtitle,
    state: c.state,
    camera: c.camera,
    cameraSeenAt: c.cameraSeenAt,
    relay: c.relay,
    liveSince: c.liveSince,
    stopRequested: c.stopRequested,
    endedAt: c.endedAt,
    createdAt: c.createdAt,
    overlaySeq: c.overlaySeq,
    showStrip: c.showStrip,
    showPopups: c.showPopups,
    auto: c.auto,
    endAt: c.endAt,
    fans: c.fans,
    onAirAt: c.onAirAt,
    background: c.background,
    studio: c.studio,
    note: c.note,
    director: c.director,
    directorName: c.directorName,
    directorSeenAt: c.directorSeenAt,
    secure: c.secure,
    approval: c.approval,
    joinUntil: c.joinUntil,
    lives: c.lives,
    post: c.post,
    droneShow: c.droneShow,
    droneUntil: c.droneUntil,
    droneCutAt: c.droneCutAt,
    websiteOn: c.websiteOn,
    poll: jsonField(c.overlay, 'poll') ?? null,
    dest:
      destKind !== null && destName !== null
        ? { kind: destKind, name: destName }
        : null,
  };
}

/** A known camera of a secure link (Manage cameras in the app). */
export interface CameraDeviceView {
  id: string;
  linkId: string;
  name: string;
  /** The four digits the camera page shows while it waits. */
  code: string;
  /** link | qr | phone */
  via: string;
  /** waiting | allowed | denied | removed */
  status: string;
  decidedName: string | null;
  decidedAt: Date | null;
  createdAt: Date;
  lastSeenAt: Date;
}

export const toDeviceView = (d: DeviceRow): CameraDeviceView => ({
  id: d.id,
  linkId: d.linkId,
  name: d.name,
  code: d.code,
  via: d.via,
  status: d.status,
  decidedName: d.decidedName,
  decidedAt: d.decidedAt,
  createdAt: d.createdAt,
  lastSeenAt: d.lastSeenAt,
});

/** One stream in the admin panel's Streams page (legacy admin_streams). */
export interface AdminStreamView {
  id: string;
  clubId: string;
  clubName: string;
  matchId: string;
  title: string;
  subtitle: string;
  state: string;
  destination: string | null;
  destinationKind: string | null;
  camera: unknown;
  cameraSeenAt: Date | null;
  relay: unknown;
  liveSince: Date | null;
  stopRequested: boolean;
  createdAt: Date;
  endedAt: Date | null;
  /** Facebook's counts, without the comments. */
  fans: unknown;
}

/** jsonb `fans - 'comments'`. */
function withoutComments(fans: unknown): unknown {
  if (!fans || typeof fans !== 'object' || Array.isArray(fans)) return fans;
  const { comments: _comments, ...rest } = fans as Record<string, unknown>;
  return rest;
}

export const toAdminStreamView = (r: {
  camera: CameraRow;
  clubName: string;
  destName: string | null;
  destKind: string | null;
}): AdminStreamView => ({
  id: r.camera.id,
  clubId: r.camera.clubId,
  clubName: r.clubName,
  matchId: r.camera.matchId,
  title: r.camera.title,
  subtitle: r.camera.subtitle,
  state: r.camera.state,
  destination: r.destName,
  destinationKind: r.destKind,
  camera: r.camera.camera,
  cameraSeenAt: r.camera.cameraSeenAt,
  relay: r.camera.relay,
  liveSince: r.camera.liveSince,
  stopRequested: r.camera.stopRequested,
  createdAt: r.camera.createdAt,
  endedAt: r.camera.endedAt,
  fans: withoutComments(r.camera.fans),
});
