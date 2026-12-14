import { createPublicKey, type JsonWebKey } from 'node:crypto';
import { Injectable, Logger } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { AppConfig } from '../../config/app-config.js';

/** Fetches the Supabase project's public signing keys (replaced in tests). */
@Injectable()
export class SupabaseKeysClient {
  async fetchKeys(url: string): Promise<JsonWebKey[]> {
    const res = await fetch(url, { signal: AbortSignal.timeout(10_000) });
    if (!res.ok) throw new Error(`Supabase keys answered ${res.status}`);
    const body = (await res.json()) as { keys?: JsonWebKey[] };
    return Array.isArray(body.keys) ? body.keys : [];
  }
}

interface SupabaseClaims {
  sub?: string;
  role?: string;
  is_anonymous?: boolean;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const KEYS_TTL_MS = 10 * 60_000;
const REFETCH_GAP_MS = 60_000;

/**
 * Checks a Supabase access token, so a phone that moves from Supabase keeps
 * its sign-in (same user id: the accounts were copied with their ids).
 * Accepts the project's asymmetric signing keys (ES256/RS256, from its JWKS)
 * and the legacy shared secret (HS256, SUPABASE_JWT_SECRET). The token must be
 * a signed-in user's (role authenticated, not anonymous) and not expired.
 */
@Injectable()
export class SupabaseExchangeService {
  private readonly logger = new Logger(SupabaseExchangeService.name);
  private keys: { at: number; byKid: Map<string, string> } | null = null;
  private lastFetch = 0;

  constructor(
    private readonly jwt: JwtService,
    private readonly config: AppConfig,
    private readonly client: SupabaseKeysClient,
  ) {}

  /** Off unless SUPABASE_URL is set. */
  get enabled(): boolean {
    return !!this.config.get('SUPABASE_URL');
  }

  /** The user id the token was issued to, or null when it isn't a valid one. */
  async userIdOf(token: string): Promise<string | null> {
    const base = this.config.get('SUPABASE_URL');
    if (!base) return null;
    const decoded = this.jwt.decode<{
      header?: { alg?: string; kid?: string };
    } | null>(token, { complete: true });
    const alg = decoded?.header?.alg;
    let key: string | undefined;
    if (alg === 'HS256') key = this.config.get('SUPABASE_JWT_SECRET');
    else if (alg === 'ES256' || alg === 'RS256')
      key = await this.publicKey(base, decoded?.header?.kid);
    if (!alg || !key) return null;
    try {
      const claims = await this.jwt.verifyAsync<SupabaseClaims>(token, {
        algorithms: [alg as 'HS256' | 'ES256' | 'RS256'],
        ...(alg === 'HS256' ? { secret: key } : { publicKey: key }),
        issuer: `${base}/auth/v1`,
        audience: 'authenticated',
        clockTolerance: 30,
      });
      if (
        claims.role !== 'authenticated' ||
        claims.is_anonymous === true ||
        !claims.sub ||
        !UUID.test(claims.sub)
      )
        return null;
      return claims.sub.toLowerCase();
    } catch {
      return null;
    }
  }

  /** The PEM of the signing key named kid (cached; fetched again for an unknown kid). */
  private async publicKey(
    base: string,
    kid: string | undefined,
  ): Promise<string | undefined> {
    if (!kid) return undefined;
    const fresh = this.keys && Date.now() - this.keys.at < KEYS_TTL_MS;
    if (
      !this.keys?.byKid.has(kid) &&
      (!fresh || Date.now() - this.lastFetch > REFETCH_GAP_MS)
    ) {
      this.lastFetch = Date.now();
      try {
        const list = await this.client.fetchKeys(
          `${base}/auth/v1/.well-known/jwks.json`,
        );
        const byKid = new Map<string, string>();
        for (const k of list) {
          const id = (k as { kid?: unknown }).kid;
          if (typeof id !== 'string') continue;
          try {
            const pem = createPublicKey({ key: k, format: 'jwk' }).export({
              type: 'spki',
              format: 'pem',
            });
            byKid.set(id, pem.toString());
          } catch {
            // Not a public key we can use (a symmetric or broken entry).
          }
        }
        this.keys = { at: Date.now(), byKid };
      } catch (err) {
        this.logger.warn(
          `Supabase signing keys unavailable: ${err instanceof Error ? err.message : String(err)}`,
        );
      }
    }
    return this.keys?.byKid.get(kid);
  }
}
