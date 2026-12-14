/**
 * Events only the live area emits (module augmentation of DomainEventMap,
 * see src/infra/events/domain-events.ts). Emitted after the change commits.
 */
declare module '../../infra/events/domain-events.js' {
  interface DomainEventMap {
    /**
     * A camera link stopped for good: the scorer stopped it (or ended it
     * before any camera came), an admin stopped it, its camera page reported
     * it ended, or it was deleted. The facebook area ends the link's Facebook
     * lives (legacy fb_private.end_live, also run by the end-stale-lives
     * sweep). May fire more than once for one camera: listeners must not mind.
     * reason: 'stopped' | 'ended' | 'admin' | 'deleted'.
     */
    'live.camera.stopped': { cameraId: string; clubId: string; reason: string };
  }
}

export type CameraStopReason = 'stopped' | 'ended' | 'admin' | 'deleted';
