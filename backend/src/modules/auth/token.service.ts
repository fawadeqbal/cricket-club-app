import { Injectable } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { AppConfig } from '../../config/app-config.js';
import { sha256 } from '../../common/utils/crypto.js';
import { secretToken } from '../../common/utils/random.js';

export type AccessClaims =
  | { ok: true; userId: string; sessionId: string }
  | { ok: false; expired: boolean };

const AUDIENCE = 'cricket-app';

/**
 * Access tokens: short-lived HS256 JWTs naming the user (sub) and the device
 * session (sid). Refresh tokens: random strings, stored only as SHA-256.
 */
@Injectable()
export class TokenService {
  constructor(
    private readonly jwt: JwtService,
    private readonly config: AppConfig,
  ) {}

  async signAccess(
    userId: string,
    sessionId: string,
  ): Promise<{ token: string; expiresIn: number }> {
    const expiresIn = this.config.get('JWT_ACCESS_TTL_SECONDS');
    const token = await this.jwt.signAsync(
      { sid: sessionId, typ: 'access' },
      {
        subject: userId,
        expiresIn,
        issuer: this.config.get('JWT_ISSUER'),
        audience: AUDIENCE,
        algorithm: 'HS256',
        secret: this.config.get('JWT_ACCESS_SECRET'),
      },
    );
    return { token, expiresIn };
  }

  async verifyAccess(token: string): Promise<AccessClaims> {
    try {
      const p = await this.jwt.verifyAsync<{
        sub?: string;
        sid?: string;
        typ?: string;
      }>(token, {
        issuer: this.config.get('JWT_ISSUER'),
        audience: AUDIENCE,
        algorithms: ['HS256'],
        secret: this.config.get('JWT_ACCESS_SECRET'),
      });
      if (!p.sub || !p.sid || p.typ !== 'access')
        return { ok: false, expired: false };
      return { ok: true, userId: p.sub, sessionId: p.sid };
    } catch (err) {
      return {
        ok: false,
        expired: (err as Error).name === 'TokenExpiredError',
      };
    }
  }

  newRefreshToken(): { token: string; hash: string } {
    const token = secretToken(32);
    return { token, hash: sha256(token) };
  }

  hashRefreshToken(token: string): string {
    return sha256(token);
  }
}
