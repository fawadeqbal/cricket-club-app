import { sign } from 'node:crypto';
import { Injectable, Logger } from '@nestjs/common';
import {
  type FcmServiceAccount,
  NotificationsConfig,
} from './notifications.config.js';

/** How one push went: delivered, the device is gone (drop its token), or failed. */
export type PushOutcome = 'ok' | 'gone' | 'error';

/** The `message` of an FCM HTTP v1 send (data values are strings). */
export interface FcmMessage {
  token: string;
  data?: Record<string, string>;
  notification?: { title: string; body: string };
  android?: Record<string, unknown>;
}

/** Google refused our service account: nothing can be sent to phones now. */
export class FcmUnavailableError extends Error {}

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
export const TOKEN_URL = 'https://oauth2.googleapis.com/token';

/** The signed RS256 assertion for Google's token endpoint (JWT bearer grant). */
export function googleAssertion(
  sa: FcmServiceAccount,
  nowSeconds = Math.floor(Date.now() / 1000),
): string {
  const enc = (v: unknown) =>
    Buffer.from(JSON.stringify(v)).toString('base64url');
  const head = enc({ alg: 'RS256', typ: 'JWT' });
  const claim = enc({
    iss: sa.client_email,
    scope: SCOPE,
    aud: sa.token_uri ?? TOKEN_URL,
    iat: nowSeconds,
    exp: nowSeconds + 3600,
  });
  const sig = sign(
    'sha256',
    Buffer.from(`${head}.${claim}`),
    sa.private_key,
  ).toString('base64url');
  return `${head}.${claim}.${sig}`;
}

/**
 * Firebase Cloud Messaging, HTTP v1 (ported from push-send): signs in with the
 * service account (cached access token) and sends one message per call.
 * A 404 or UNREGISTERED answer means the app was removed: 'gone'.
 */
@Injectable()
export class FcmClient {
  private readonly logger = new Logger(FcmClient.name);
  /** Google's access token, for the service account it was made for. */
  private cached: { email: string; token: string; until: number } | null = null;

  constructor(private readonly config: NotificationsConfig) {}

  /** False until FCM_SERVICE_ACCOUNT is set: then nothing goes to phones. */
  get configured(): boolean {
    return this.config.fcmAccount !== null;
  }

  async send(message: FcmMessage): Promise<PushOutcome> {
    const sa = this.config.fcmAccount;
    if (!sa) throw new FcmUnavailableError('FCM_SERVICE_ACCOUNT is not set');
    const auth = await this.accessToken(sa);
    let r: Response;
    try {
      r = await fetch(
        `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(sa.project_id)}/messages:send`,
        {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${auth}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ message }),
          signal: AbortSignal.timeout(this.config.timeoutMs),
        },
      );
    } catch (err) {
      this.logger.warn({ err }, 'FCM send failed');
      return 'error';
    }
    if (r.ok) {
      await r.body?.cancel();
      return 'ok';
    }
    const text = await r.text().catch(() => '');
    if (r.status === 404 || text.includes('UNREGISTERED')) return 'gone';
    if (r.status === 401) this.cached = null;
    this.logger.warn({ status: r.status, body: text.slice(0, 500) }, 'FCM');
    return 'error';
  }

  private async accessToken(sa: FcmServiceAccount): Promise<string> {
    if (
      this.cached &&
      this.cached.email === sa.client_email &&
      this.cached.until > Date.now() + 60_000
    )
      return this.cached.token;
    let r: Response;
    try {
      r = await fetch(sa.token_uri ?? TOKEN_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
          assertion: googleAssertion(sa),
        }),
        signal: AbortSignal.timeout(this.config.timeoutMs),
      });
    } catch (err) {
      throw new FcmUnavailableError(`Google sign-in failed: ${String(err)}`);
    }
    const j = (await r.json().catch(() => ({}))) as {
      access_token?: string;
      expires_in?: number;
    };
    if (!r.ok || !j.access_token)
      throw new FcmUnavailableError(
        `Google sign-in failed: ${r.status} ${JSON.stringify(j).slice(0, 300)}`,
      );
    this.cached = {
      email: sa.client_email,
      token: j.access_token,
      until: Date.now() + (j.expires_in ?? 3600) * 1000,
    };
    return this.cached.token;
  }
}
