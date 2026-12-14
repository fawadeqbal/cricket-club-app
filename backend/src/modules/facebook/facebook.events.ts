/**
 * Events the facebook area listens to beyond the shared DomainEventMap.
 *
 * `live.camera.stopped` is emitted by the live area (after commit) when a
 * camera link stops or is removed; the legacy live functions left ending the
 * Facebook videos to relay_report('idle') and fb_private.sweep_lives. The
 * live area declares the same event; the declarations are identical so they
 * merge.
 */
declare module '../../infra/events/domain-events.js' {
  interface DomainEventMap {
    'live.camera.stopped': { cameraId: string; clubId: string; reason: string };
  }
}

export {};
