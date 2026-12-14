import { Logger } from '@nestjs/common';
import { OnEvent } from '@nestjs/event-emitter';
import {
  ConnectedSocket,
  MessageBody,
  type OnGatewayConnection,
  type OnGatewayInit,
  SubscribeMessage,
  WebSocketGateway,
  WebSocketServer,
} from '@nestjs/websockets';
import type { Namespace, Socket } from 'socket.io';
import type { AuthUser } from '../../modules/access/auth-user.js';
import { SessionService } from '../../modules/auth/session.service.js';
import { TokenService } from '../../modules/auth/token.service.js';
import type { DomainEventMap } from '../events/domain-events.js';
import { RealtimeService } from './realtime.service.js';

const ROOM = /^([a-z][a-zA-Z]{1,30}):([A-Za-z0-9-]{1,64})$/;

interface SocketData {
  user?: AuthUser;
}

/**
 * Socket.IO at /realtime. Connect with `{ auth: { token: <access token> } }`
 * (optional: public rooms work without), then `emit('subscribe', { room })`.
 * Sockets close when their session ends.
 */
@WebSocketGateway({ namespace: '/realtime', cors: { origin: true } })
export class RealtimeGateway implements OnGatewayInit, OnGatewayConnection {
  private readonly logger = new Logger(RealtimeGateway.name);
  @WebSocketServer() server!: Namespace;

  constructor(
    private readonly realtime: RealtimeService,
    private readonly tokens: TokenService,
    private readonly sessions: SessionService,
  ) {}

  afterInit(server: Namespace): void {
    this.realtime.attach(server);
  }

  async handleConnection(socket: Socket): Promise<void> {
    const token = (socket.handshake.auth as { token?: unknown } | undefined)
      ?.token;
    if (typeof token !== 'string' || !token) return;
    const claims = await this.tokens.verifyAccess(token);
    const user = claims.ok
      ? await this.sessions.loadAuthUser(claims.userId, claims.sessionId)
      : null;
    if (!user) {
      socket.emit('auth_error', {
        code: claims.ok
          ? 'SESSION_ENDED'
          : claims.expired
            ? 'TOKEN_EXPIRED'
            : 'TOKEN_INVALID',
      });
      socket.disconnect(true);
      return;
    }
    (socket.data as SocketData).user = user;
    await socket.join(`session:${user.sessionId}`);
  }

  @SubscribeMessage('subscribe')
  async subscribe(
    @ConnectedSocket() socket: Socket,
    @MessageBody() body: { room?: unknown },
  ): Promise<{ ok: boolean; error?: string }> {
    const room = typeof body?.room === 'string' ? body.room : '';
    const m = ROOM.exec(room);
    if (!m) return { ok: false, error: 'INVALID_ROOM' };
    const authorize = this.realtime.authorizerFor(m[1]!);
    if (!authorize) return { ok: false, error: 'UNKNOWN_ROOM' };
    try {
      if (!(await authorize((socket.data as SocketData).user, m[2]!)))
        return { ok: false, error: 'FORBIDDEN' };
    } catch (err) {
      this.logger.warn({ err, room }, 'Room check failed');
      return { ok: false, error: 'FORBIDDEN' };
    }
    await socket.join(room);
    return { ok: true };
  }

  @SubscribeMessage('unsubscribe')
  async unsubscribe(
    @ConnectedSocket() socket: Socket,
    @MessageBody() body: { room?: unknown },
  ): Promise<{ ok: boolean }> {
    if (typeof body?.room === 'string') await socket.leave(body.room);
    return { ok: true };
  }

  @OnEvent('auth.session.ended')
  onSessionEnded(e: DomainEventMap['auth.session.ended']): void {
    this.server?.in(`session:${e.sessionId}`).disconnectSockets(true);
  }
}
