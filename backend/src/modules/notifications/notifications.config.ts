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

/**
 * A Firebase service account from its JSON file's text (or that text in
 * base64), keeping only what FCM needs. Throws a short reason when it isn't one.
 */
export function parseServiceAccount(raw: string): FcmServiceAccount {
  const text = raw.trim();
  const json = text.startsWith('{')
    ? text
    : Buffer.from(text, 'base64').toString('utf8');
  let sa: Partial<FcmServiceAccount>;
  try {
    sa = JSON.parse(json) as Partial<FcmServiceAccount>;
  } catch {
    throw new Error('not a service account JSON');
  }
  if (
    typeof sa !== 'object' ||
    sa === null ||
    typeof sa.project_id !== 'string' ||
    typeof sa.client_email !== 'string' ||
    typeof sa.private_key !== 'string' ||
    !sa.project_id ||
    !sa.client_email ||
    !sa.private_key
  )
    throw new Error('needs project_id, client_email and private_key');
  return {
    project_id: sa.project_id,
    client_email: sa.client_email,
    private_key: sa.private_key,
    ...(typeof sa.token_uri === 'string' && sa.token_uri
      ? { token_uri: sa.token_uri }
      : {}),
  };
}

function parseAccount(raw: string | undefined): FcmServiceAccount | null {
  if (!raw?.trim()) return null;
  try {
    return parseServiceAccount(raw);
  } catch (err) {
    throw new Error(
      `Invalid configuration:\n  FCM_SERVICE_ACCOUNT: ${(err as Error).message}`,
    );
  }
}

@Injectable()
export class NotificationsConfig {
  /** FCM_SERVICE_ACCOUNT, used while the admin panel sets none. */
  readonly envFcmAccount: FcmServiceAccount | null;
  private panelFcmAccount: FcmServiceAccount | null = null;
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
    this.envFcmAccount = parseAccount(parsed.data.FCM_SERVICE_ACCOUNT);
    this.webPushSubject = parsed.data.WEB_PUSH_SUBJECT;
    this.timeoutMs = parsed.data.PUSH_TIMEOUT_MS;
  }

  /** The service account phones are reached with: the admin panel's, else FCM_SERVICE_ACCOUNT. */
  get fcmAccount(): FcmServiceAccount | null {
    return this.panelFcmAccount ?? this.envFcmAccount;
  }

  /** The admin panel's service account (null: back to FCM_SERVICE_ACCOUNT). */
  useFcmAccount(account: FcmServiceAccount | null): void {
    this.panelFcmAccount = account;
  }
}
