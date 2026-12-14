/** Why a camera link stopped (payload of the shared `live.camera.stopped` event). */
export type CameraStopReason =
  'stopped' | 'ended' | 'admin' | 'deleted' | 'stale';
