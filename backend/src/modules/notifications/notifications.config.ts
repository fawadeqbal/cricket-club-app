import { Injectable } from '@nestjs/common';
import { z } from 'zod';

/**
 * Settings of the notifications area, read from the environment (to move to
 * src/config/env.ts). Everything has a default, so tests and development run
 * without them: without FCM_SERVICE_ACCOUNT nothing goes to phones (the inbox
 * still works), as before the push function was set up.
 */
const schema = z.object({
  /**
   * The Firebase service account JSON (the whole file, or the file in base64),
   * for FCM HTTP v1. Same value as the push-send Edge Function's secret.
   */
  FCM_SERVICE_ACCOUNT: z.string().optional(),
  /** The VAPID "sub" claim: a page or mailto: address push services can contact. */
  WEB_PUSH_SUBJECT: z
    .string()
    .regex(/^(https:|mailto:)/, 'WEB_PUSH_SUBJECT must be https: or mailto:')
    .default('https://cricket.fawadiqbal.dev/'),
  /** Timeout of each call to Google or a browser's push service. */
  PUSH_TIMEOUT_MS: z.coerce.number().int().positive().default(10_000),
});

export interface FcmServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

function parseAccount(raw: string | undefined): FcmServiceAccount | null {
  const text = raw?.trim();
  if (!text) return null;
  const json = text.startsWith('{')
    ? text
    : Buffer.from(text, 'base64').toString('utf8');
  let sa: Partial<FcmServiceAccount>;
  try {
    sa = JSON.parse(json) as Partial<FcmServiceAccount>;
  } catch {
    throw new Error(
      'Invalid configuration:\n  FCM_SERVICE_ACCOUNT: not a service account JSON',
    );
  }
  if (!sa.project_id || !sa.client_email || !sa.private_key)
    throw new Error(
      'Invalid configuration:\n  FCM_SERVICE_ACCOUNT: needs project_id, client_email and private_key',
    );
  return sa as FcmServiceAccount;
}

@Injectable()
export class NotificationsConfig {
  readonly fcmAccount: FcmServiceAccount | null;
  readonly webPushSubject: string;
  readonly timeoutMs: number;

  constructor() {
    const parsed = schema.safeParse(process.env);
    if (!parsed.success) {
      const lines = parsed.error.issues.map(
        (i) => `  ${i.path.join('.')}: ${i.message}`,
      );
      throw new Error(`Invalid configuration:\n${lines.join('\n')}`);
    }
    this.fcmAccount = parseAccount(parsed.data.FCM_SERVICE_ACCOUNT);
    this.webPushSubject = parsed.data.WEB_PUSH_SUBJECT;
    this.timeoutMs = parsed.data.PUSH_TIMEOUT_MS;
  }
}
