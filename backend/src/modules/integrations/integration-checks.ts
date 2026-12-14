import { Injectable } from '@nestjs/common';
import {
  type SmtpSettings,
  MailService,
} from '../../infra/mail/mail.service.js';
import {
  type FacebookApp,
  FacebookConfig,
} from '../facebook/facebook.config.js';
import { googleAssertion, TOKEN_URL } from '../notifications/fcm.client.js';
import {
  type FcmServiceAccount,
  NotificationsConfig,
} from '../notifications/notifications.config.js';

/** How a check went: works, or a short reason (never a secret). */
export interface CheckResult {
  ok: boolean;
  error?: string;
}

/** The error's text without any of the secrets, cut short. */
function reason(err: unknown, secrets: string[]): string {
  let text = err instanceof Error ? err.message : String(err);
  for (const s of secrets) if (s) text = text.split(s).join('***');
  return text.replace(/\s+/g, ' ').trim().slice(0, 300) || 'Failed';
}

/**
 * The Integrations page's test buttons: one email, one Google sign-in with the
 * push key (nothing is sent to phones), one Facebook app token. Outside calls
 * live here so tests can replace them.
 */
@Injectable()
export class IntegrationChecks {
  constructor(
    private readonly mail: MailService,
    private readonly notifications: NotificationsConfig,
    private readonly facebookConfig: FacebookConfig,
  ) {}

  async email(settings: SmtpSettings, to: string): Promise<CheckResult> {
    try {
      await this.mail.sendWith(settings, {
        to,
        subject: 'Test email from Cricket Club Manager',
        text: "This is a test from the admin panel's Integrations page. Email works: sign-in codes will arrive the same way.",
      });
      return { ok: true };
    } catch (err) {
      return { ok: false, error: reason(err, [settings.password]) };
    }
  }

  async push(account: FcmServiceAccount): Promise<CheckResult> {
    try {
      const r = await fetch(account.token_uri ?? TOKEN_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({
          grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
          assertion: googleAssertion(account),
        }),
        signal: AbortSignal.timeout(this.notifications.timeoutMs),
      });
      const j = (await r.json().catch(() => ({}))) as {
        access_token?: string;
        error?: string;
        error_description?: string;
      };
      if (r.ok && j.access_token) return { ok: true };
      return {
        ok: false,
        error: `Google refused the key (${r.status}${j.error_description || j.error ? `: ${j.error_description ?? j.error}` : ''})`,
      };
    } catch (err) {
      return { ok: false, error: reason(err, [account.private_key]) };
    }
  }

  async facebook(app: FacebookApp): Promise<CheckResult> {
    const url = new URL(
      `${this.facebookConfig.oauthGraphUrl}/oauth/access_token`,
    );
    url.searchParams.set('client_id', app.appId);
    url.searchParams.set('client_secret', app.appSecret);
    url.searchParams.set('grant_type', 'client_credentials');
    try {
      const r = await fetch(url, {
        signal: AbortSignal.timeout(this.facebookConfig.graphTimeoutMs),
      });
      const j = (await r.json().catch(() => ({}))) as {
        access_token?: string;
        error?: { message?: string };
      };
      if (r.ok && j.access_token) return { ok: true };
      return {
        ok: false,
        error: reason(
          `Facebook refused the app (${r.status}${j.error?.message ? `: ${j.error.message}` : ''})`,
          [app.appSecret],
        ),
      };
    } catch (err) {
      return { ok: false, error: reason(err, [app.appSecret]) };
    }
  }
}
