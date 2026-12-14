import {
  type CameraRow,
  jsonField,
  jsonText,
  outputState,
  type PlaceState,
} from './live.rules.js';

/**
 * One live as its four parts (legacy views broadcasts, broadcast_sources,
 * studio_state and broadcast_outputs, with output_state), all read from the
 * camera link row.
 */
export interface BroadcastView {
  broadcast: {
    id: string;
    clubId: string;
    matchId: string;
    /** ended | ending | live | setup */
    state: string;
    createdAt: Date;
    onAirAt: Date | null;
    liveSince: Date | null;
    endedAt: Date | null;
    endAt: Date | null;
    auto: boolean;
    createdBy: string | null;
    stopRequested: boolean;
    updatedAt: Date;
  };
  sources: BroadcastSource[];
  studio: {
    title: string;
    subtitle: string;
    overlay: unknown;
    overlaySeq: number;
    showStrip: boolean;
    showPopups: boolean;
    background: string;
    note: string;
    director: string | null;
    directorName: string | null;
    directorSeenAt: Date | null;
    /** What the studio says it shows now. */
    showing: string | null;
    /** The studio reported in the last 45 seconds. */
    studioHeard: boolean;
  };
  outputs: BroadcastOutput[];
}

export type BroadcastSource =
  | {
      kind: 'camera_link';
      token: string;
      state: string;
      device: unknown;
      seenAt: Date | null;
      secure: boolean;
      approval: boolean;
      joinUntil: Date | null;
      pairCode: string | null;
      pairUntil: Date | null;
    }
  | {
      kind: 'drone';
      /** standby | on_screen */
      state: string;
      show: string;
      showUntil: Date | null;
    };

export interface BroadcastOutput {
  /** 0 the club website, then each Facebook place in order. */
  position: number;
  kind: 'website' | 'facebook';
  destinationId: string | null;
  state: PlaceState | 'retrying';
  error: string | null;
  url: string | null;
  viewers: number | null;
  peak: number | null;
  since: Date | null;
  ended: Date | null;
}

const FRESH_MS = 45_000;

function jsonTime(obj: unknown, key: string): Date | null {
  const v = jsonText(obj, key);
  if (!v) return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : d;
}

function jsonInt(obj: unknown, key: string): number | null {
  const v = jsonText(obj, key);
  if (v === null || v.trim() === '') return null;
  const n = Number(v);
  return Number.isFinite(n) ? Math.round(n) : null;
}

export function toBroadcastView(c: CameraRow, now = Date.now()): BroadcastView {
  const gone = c.state === 'ended' || c.endedAt !== null;
  const studioAt = jsonTime(c.studio, 'at');
  const heard = !!studioAt && studioAt.getTime() > now - FRESH_MS;
  const web = jsonText(c.studio, 'web') ?? jsonText(c.studio, 'output');

  const outputs: BroadcastOutput[] = [
    {
      position: 0,
      kind: 'website',
      destinationId: null,
      state: gone
        ? 'ended'
        : web === 'sending' && heard
          ? 'live'
          : jsonText(c.studio, 'web') === 'retrying'
            ? 'retrying'
            : 'waiting',
      error: null,
      url: null,
      viewers: null,
      peak: null,
      since: null,
      ended: null,
    },
  ];
  // Positions as `unnest(array[destination_id] || extra_destinations) with ordinality`.
  const seen = new Set<string>();
  [c.destinationId, ...(c.extraDestinations ?? [])].forEach((dest, i) => {
    if (!dest || seen.has(dest)) return;
    seen.add(dest);
    const place = jsonField(c.lives, dest);
    outputs.push({
      position: i + 1,
      kind: 'facebook',
      destinationId: dest,
      state: outputState(c, dest),
      error: jsonText(place, 'error') || null,
      url: jsonText(place, 'url'),
      viewers: jsonInt(place, 'viewers'),
      peak: jsonInt(place, 'peak'),
      since: jsonTime(place, 'since'),
      ended: jsonTime(place, 'ended'),
    });
  });

  return {
    broadcast: {
      id: c.id,
      clubId: c.clubId,
      matchId: c.matchId,
      state: gone
        ? 'ended'
        : c.stopRequested
          ? 'ending'
          : c.liveSince || c.onAirAt
            ? 'live'
            : 'setup',
      createdAt: c.createdAt,
      onAirAt: c.onAirAt,
      liveSince: c.liveSince,
      endedAt: c.endedAt,
      endAt: c.endAt,
      auto: c.auto,
      createdBy: c.createdBy,
      stopRequested: c.stopRequested,
      updatedAt: c.updatedAt,
    },
    sources: [
      {
        kind: 'camera_link',
        token: c.token,
        state: c.state,
        device: c.camera,
        seenAt: c.cameraSeenAt,
        secure: c.secure,
        approval: c.approval,
        joinUntil: c.joinUntil,
        pairCode: c.pairCode,
        pairUntil: c.pairUntil,
      },
      {
        kind: 'drone',
        state: c.droneShow === 'off' ? 'standby' : 'on_screen',
        show: c.droneShow,
        showUntil: c.droneUntil,
      },
    ],
    studio: {
      title: c.title,
      subtitle: c.subtitle,
      overlay: c.overlay,
      overlaySeq: c.overlaySeq,
      showStrip: c.showStrip,
      showPopups: c.showPopups,
      background: c.background,
      note: c.note,
      director: c.director,
      directorName: c.directorName,
      directorSeenAt: c.directorSeenAt,
      showing: jsonText(c.studio, 'background'),
      studioHeard: heard,
    },
    outputs,
  };
}
