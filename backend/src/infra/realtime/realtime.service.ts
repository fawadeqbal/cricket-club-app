import { Injectable } from '@nestjs/common';
import type { Namespace } from 'socket.io';
import type { AuthUser } from '../../modules/access/auth-user.js';

/** Decides whether a caller (or nobody, for public rooms) may follow `kind:id`. */
export type RoomAuthorizer = (
  user: AuthUser | undefined,
  id: string,
) => Promise<boolean>;

/**
 * Live updates over Socket.IO (replaces Supabase Realtime). Rooms are named
 * `kind:id` (match:<id>, club:<id>, user:<id>). Modules register who may join a
 * kind and publish to rooms:
 *
 *   realtime.registerRoom('ticket', async (user, id) => ...);
 *   realtime.publish(`match:${matchId}`, 'ball.added', ball);
 */
@Injectable()
export class RealtimeService {
  private server?: Namespace;
  private readonly authorizers = new Map<string, RoomAuthorizer>();

  attach(server: Namespace): void {
    this.server = server;
  }

  registerRoom(kind: string, authorizer: RoomAuthorizer): void {
    this.authorizers.set(kind, authorizer);
  }

  authorizerFor(kind: string): RoomAuthorizer | undefined {
    return this.authorizers.get(kind);
  }

  /** Sends `{ room, type, data, at }` as an `event` message to everyone in the room. */
  publish(room: string, type: string, data: unknown): void {
    this.server
      ?.to(room)
      .emit('event', { room, type, data, at: new Date().toISOString() });
  }
}
