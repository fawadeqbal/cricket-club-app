import { Injectable } from '@nestjs/common';
import { z } from 'zod';
import { AppConfig } from '../../config/app-config.js';

const optional = z.preprocess(
  (v) => (typeof v === 'string' && v.trim() === '' ? undefined : v),
  z.string().optional(),
);

/**
 * Settings of the facebook area. The legacy kept the Graph address and usage
 * in fb_private.config (still read from that table) and the Meta app's
 * settings in the fb-oauth Edge Function's secrets (here, from the
 * environment). Defaults let the API and the tests run without any of them.
 */
const facebookEnv = z.object({
  /** The Meta app (public: it is in every login link). */
  FB_APP_ID: z.string().default('1834097141073592'),
  /** The Meta app's secret, for turning a login code into a token. Empty = connecting is off. */
  FB_APP_SECRET: z.string().default(''),
  /** Where Facebook Login sends the browser back; default `${APP_PUBLIC_URL}/v1/facebook/oauth`. */
  FB_OAUTH_REDIRECT_URL: optional,
  /** Where the in-app login tab returns to (the Android app's link scheme). */
  FB_APP_RETURN_URL: z
    .string()
    .default('com.cricketclubmanager.app://facebook'),
  /** Graph API base used by the login (fb-oauth used a fixed version). */
  FB_OAUTH_GRAPH_URL: z.string().default('https://graph.facebook.com/v26.0'),
  /** Facebook Login dialog. */
  FB_DIALOG_URL: z
    .string()
    .default('https://www.facebook.com/v26.0/dialog/oauth'),
  /** Timeout of one Graph call (legacy fb_private.graph: 5 s). */
  FB_GRAPH_TIMEOUT_MS: z.coerce.number().int().positive().default(5000),
});

@Injectable()
export class FacebookConfig {
  readonly appId: string;
  readonly appSecret: string;
  readonly redirectUrl: string;
  readonly appReturnUrl: string;
  readonly oauthGraphUrl: string;
  readonly dialogUrl: string;
  readonly graphTimeoutMs: number;

  constructor(app: AppConfig) {
    const parsed = facebookEnv.safeParse(process.env);
    if (!parsed.success) {
      const lines = parsed.error.issues.map(
        (i) => `  ${i.path.join('.')}: ${i.message}`,
      );
      throw new Error(`Invalid configuration:\n${lines.join('\n')}`);
    }
    const env = parsed.data;
    const base = app.get('APP_PUBLIC_URL').replace(/\/+$/, '');
    this.appId = env.FB_APP_ID;
    this.appSecret = env.FB_APP_SECRET;
    this.redirectUrl = env.FB_OAUTH_REDIRECT_URL ?? `${base}/v1/facebook/oauth`;
    this.appReturnUrl = env.FB_APP_RETURN_URL;
    this.oauthGraphUrl = env.FB_OAUTH_GRAPH_URL.replace(/\/+$/, '');
    this.dialogUrl = env.FB_DIALOG_URL;
    this.graphTimeoutMs = env.FB_GRAPH_TIMEOUT_MS;
  }
}
