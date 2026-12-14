import { Injectable, Logger } from '@nestjs/common';
import { FacebookConfig } from './facebook.config.js';
import { FbConnect } from './fb-connect.service.js';
import { GraphClient } from './graph.client.js';
import { messageOf } from './fb-text.js';

// pages_read_user_content: read fans' comments on the live video.
// pages_manage_engagement: like, answer and hide them, and comment as the
// page (fan_act).
const SCOPES =
  'pages_show_list,pages_read_engagement,pages_read_user_content,pages_manage_posts,pages_manage_engagement';
const PROFILE_SCOPES = 'publish_video';

const AGAIN_PAGE =
  'Open <b>More › Facebook live</b> in the app and tap <b>Connect Facebook page</b> again.';
const AGAIN_PROFILE =
  'Open <b>More › Facebook live</b> in the app and tap <b>Connect my profile</b> again.';
const AGAIN_ELSEWHERE =
  'On your phone, open <b>More › Facebook live</b> in the app and tap <b>Log in on another device</b> again.';

/** What the callback answers: an HTML page, or a redirect. */
export type OAuthReply =
  | { kind: 'page'; status: number; html: string }
  | { kind: 'redirect'; location: string };

/** Facebook refused (its own words, never the URL: it holds the secret and tokens). */
class FbError extends Error {}

function esc(s: string): string {
  return s.replace(
    /[&<>"']/g,
    (c) =>
      ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[
        c
      ]!,
  );
}

function page(
  title: string,
  body: string,
  ok: boolean,
  status = 200,
): OAuthReply {
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>${esc(title)}</title>
<style>
body{margin:0;font:16px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;background:#F4F6F5;color:#13201B;display:grid;place-items:center;min-height:100vh}
main{max-width:420px;margin:24px;background:#fff;border:1px solid #D9E1DC;border-radius:16px;padding:28px 24px;text-align:center}
.ic{width:56px;height:56px;border-radius:28px;margin:0 auto 12px;display:grid;place-items:center;font:700 28px system-ui;color:#fff;background:${ok ? '#1B7F47' : '#C62828'}}
h1{font-size:20px;margin:0 0 8px}p{margin:0;color:#53625C}
</style></head><body><main><div class="ic">${ok ? '✓' : '!'}</div><h1>${esc(title)}</h1><p>${body}</p></main></body></html>`;
  return { kind: 'page', status, html };
}

/**
 * Facebook sends the state back as given: "<code>" for pages, "<code>.u"
 * for a profile, "<code>.x" for both, back to the app, "<code>.r" for both
 * on another device.
 */
export function readState(
  raw: string,
): { state: string; profile: boolean; all: boolean; remote: boolean } | null {
  const m = /^([0-9a-f]{48})(\.[uxr])?$/.exec(raw);
  return m
    ? {
        state: m[1],
        profile: m[2] === '.u',
        all: m[2] === '.x' || m[2] === '.r',
        remote: m[2] === '.r',
      }
    : null;
}

interface Permission {
  permission?: string;
  status?: string;
}

/**
 * The OAuth callback (port of the fb-oauth Edge Function). The app gets a
 * one-time code (POST /v1/clubs/:clubId/facebook/connect) and opens this in
 * a browser tab; this sends the browser to Facebook Login, and Facebook sends
 * it back here with ?code=...&state=.... The code becomes a long-lived
 * token: each page's own token, or the person's (about 60 days) for a
 * profile, saved on the server (FbConnect.save) or kept aside for the owner
 * to pick from (FbConnect.offer). Tokens never reach a phone.
 */
@Injectable()
export class FbOAuth {
  private readonly logger = new Logger(FbOAuth.name);

  constructor(
    private readonly config: FacebookConfig,
    private readonly client: GraphClient,
    private readonly connect: FbConnect,
  ) {}

  private async graph(
    path: string,
    params: Record<string, string>,
  ): Promise<any> {
    const r = await this.client.request(
      this.config.oauthGraphUrl,
      'GET',
      path,
      params,
    );
    const j = r.body && typeof r.body === 'object' ? r.body : {};
    if (r.status === 0) throw new Error(j.error?.message ?? 'no answer');
    if (r.status < 200 || r.status >= 300 || j.error) {
      throw new FbError(
        j.error?.error_user_msg ||
          j.error?.message ||
          `Facebook answered ${r.status}`,
      );
    }
    return j;
  }

  /** Back to the app with the outcome: ?choice=<code> or ?error=<words>. */
  private toApp(params: Record<string, string>): OAuthReply {
    return {
      kind: 'redirect',
      location: `${this.config.appReturnUrl}?${new URLSearchParams(params)}`,
    };
  }

  /** The outcome of a login for both: back to the app's tab, or a page on another device. */
  private finish(remote: boolean, params: Record<string, string>): OAuthReply {
    if (!remote) return this.toApp(params);
    if (params.choice) {
      return page(
        'Facebook connected',
        'Go back to the app on your phone: in a few seconds it shows your profile and pages to pick from. You can close this page.',
        true,
      );
    }
    if (params.error === 'cancelled') {
      return page(
        'Not connected',
        `The Facebook login was cancelled. ${AGAIN_ELSEWHERE}`,
        false,
      );
    }
    return page(
      'Not connected',
      `${esc(params.error ?? 'Something went wrong.')} ${AGAIN_ELSEWHERE}`,
      false,
    );
  }

  private async granted(token: string): Promise<Set<string>> {
    const perms = await this.graph('me/permissions', { access_token: token });
    const list: Permission[] = Array.isArray(perms.data) ? perms.data : [];
    return new Set(
      list
        .filter((p) => p.status === 'granted' && p.permission)
        .map((p) => p.permission!),
    );
  }

  /**
   * One login for everything: the person's profile (when they allowed live
   * videos on it) and every page they manage, kept aside to pick from.
   */
  private async connectAll(
    state: string,
    token: string,
    expiresIn: number | undefined,
    remote: boolean,
  ): Promise<OAuthReply> {
    const granted = await this.granted(token);
    const me = await this.graph('me', {
      fields: 'id,name',
      access_token: token,
    });
    const items: Record<string, string>[] = [];
    if (granted.has('publish_video')) {
      const expires = expiresIn
        ? new Date(Date.now() + expiresIn * 1000).toISOString()
        : '';
      items.push({
        id: me.id,
        name: me.name ?? 'My profile',
        kind: 'profile',
        category: '',
        token,
        expires_at: expires,
      });
    }
    if (granted.has('pages_manage_posts') && granted.has('pages_show_list')) {
      const accts = await this.graph('me/accounts', {
        fields: 'id,name,category,access_token',
        limit: '100',
        access_token: token,
      });
      for (const p of Array.isArray(accts.data) ? accts.data : []) {
        if (p?.access_token) {
          items.push({
            id: p.id,
            name: p.name ?? '',
            kind: 'page',
            category: p.category ?? '',
            token: p.access_token,
            expires_at: '',
          });
        }
      }
    }
    if (!items.length) {
      return this.finish(remote, {
        error:
          "Facebook didn't allow going live on your profile or any page. Try again and allow everything Facebook asks.",
      });
    }
    const saved = await this.connect.offer(
      state,
      { id: me.id ?? null, name: me.name ?? '' },
      items,
    );
    if (saved.state === 'expired') {
      return this.finish(remote, {
        error: 'The login took too long. Try again.',
      });
    }
    if (saved.state !== 'ok') {
      return this.finish(remote, {
        error: 'Nothing to connect was found on this Facebook account.',
      });
    }
    return this.finish(remote, { choice: saved.choice });
  }

  private async connectProfile(
    state: string,
    token: string,
    expiresIn: number | undefined,
  ): Promise<OAuthReply> {
    const granted = await this.granted(token);
    if (!granted.has('publish_video')) {
      return page(
        "Live videos weren't allowed",
        `Facebook needs your OK to post live videos on your profile. ${AGAIN_PROFILE} Then allow everything Facebook asks.`,
        false,
      );
    }
    const me = await this.graph('me', {
      fields: 'id,name',
      access_token: token,
    });
    const expires = expiresIn
      ? new Date(Date.now() + expiresIn * 1000).toISOString()
      : '';
    const saved = await this.connect.save(state, me.name ?? '', [
      {
        id: me.id,
        name: me.name ?? 'My profile',
        token,
        kind: 'profile',
        expires_at: expires,
      },
    ]);
    if (saved.state === 'expired') {
      return page('This link has expired', AGAIN_PROFILE, false, 400);
    }
    if (saved.state !== 'ok') {
      return page("Couldn't connect the profile", AGAIN_PROFILE, false);
    }
    return page(
      'Facebook profile connected',
      `<b>${esc(me.name ?? '')}</b>. Go back to the app. Every match you start now goes live on your profile by itself. ` +
        'Facebook asks you to log in again about every 60 days.',
      true,
    );
  }

  /** GET /v1/facebook/oauth with the query Facebook (or the app) sent. */
  async handle(q: URLSearchParams): Promise<OAuthReply> {
    const parsed = readState(q.get('state') ?? '');
    // The first visit, from the app, says what to connect; Facebook's answer
    // carries it in the state.
    const profile = parsed?.profile || q.get('for') === 'profile';
    const all = parsed?.all ?? false;
    const remote = parsed?.remote ?? false;
    const again = remote
      ? AGAIN_ELSEWHERE
      : profile
        ? AGAIN_PROFILE
        : AGAIN_PAGE;
    if (!parsed) return page('This link has expired', again, false, 400);
    const state = parsed.state;
    const { appId, appSecret, redirectUrl } = this.config;
    if (!appId || !appSecret) {
      if (all) {
        return this.finish(remote, {
          error: "Facebook isn't set up on the server yet.",
        });
      }
      return page(
        "Facebook isn't set up yet",
        'The Facebook app ID or secret is missing on the server.',
        false,
        500,
      );
    }
    const fbErr = q.get('error');
    if (fbErr) {
      // Cancelled or refused in Facebook.
      if (all) {
        return this.finish(remote, {
          error:
            fbErr === 'access_denied'
              ? 'cancelled'
              : q.get('error_description') || fbErr,
        });
      }
      const why = q.get('error_description') || q.get('error_reason') || fbErr;
      return page(
        'Not connected',
        `Facebook said: ${esc(why)}. ${again}`,
        false,
      );
    }
    const code = q.get('code');
    if (!code) {
      // From the app: on to Facebook Login.
      const to = new URL(this.config.dialogUrl);
      to.search = new URLSearchParams({
        client_id: appId,
        redirect_uri: redirectUrl,
        state: remote
          ? `${state}.r`
          : all
            ? `${state}.x`
            : profile
              ? `${state}.u`
              : state,
        scope: all
          ? `${SCOPES},${PROFILE_SCOPES}`
          : profile
            ? PROFILE_SCOPES
            : SCOPES,
        response_type: 'code',
        auth_type: 'rerequest',
      }).toString();
      return { kind: 'redirect', location: to.toString() };
    }

    try {
      const short = await this.graph('oauth/access_token', {
        client_id: appId,
        client_secret: appSecret,
        redirect_uri: redirectUrl,
        code,
      });
      const long = await this.graph('oauth/access_token', {
        grant_type: 'fb_exchange_token',
        client_id: appId,
        client_secret: appSecret,
        fb_exchange_token: String(short.access_token ?? ''),
      });
      const token = String(long.access_token ?? '');
      const seconds = Number(long.expires_in);
      const expiresIn =
        Number.isFinite(seconds) && seconds > 0 ? seconds : undefined;
      if (all) return await this.connectAll(state, token, expiresIn, remote);
      if (profile) return await this.connectProfile(state, token, expiresIn);
      const granted = await this.granted(token);
      if (
        !granted.has('pages_manage_posts') ||
        !granted.has('pages_show_list')
      ) {
        return page(
          "Posting wasn't allowed",
          `Facebook needs your OK to post live videos on the page. ${again} Then allow everything Facebook asks.`,
          false,
        );
      }
      const me = await this.graph('me', {
        fields: 'name',
        access_token: token,
      });
      const accts = await this.graph('me/accounts', {
        fields: 'id,name,access_token',
        limit: '100',
        access_token: token,
      });
      const pages = (Array.isArray(accts.data) ? accts.data : [])
        .filter((p: any) => p?.access_token)
        .map((p: any) => ({ id: p.id, name: p.name, token: p.access_token }));
      if (!pages.length) {
        return page(
          'No Facebook page found',
          `Log in with the Facebook account that is an admin of the club page, and tick the page when Facebook asks. ${again}`,
          false,
        );
      }
      const saved = await this.connect.save(state, me.name ?? '', pages);
      if (saved.state === 'expired') {
        return page('This link has expired', again, false, 400);
      }
      if (saved.state !== 'ok')
        return page('No Facebook page found', again, false);
      const names = saved.pages.map((n) => esc(n ?? '')).join(', ');
      return page(
        'Facebook page connected',
        `<b>${names}</b>. Go back to the app. Every match you start now goes live on Facebook by itself.`,
        true,
      );
    } catch (e) {
      this.logger.warn({ err: messageOf(e) }, 'fb-oauth failed');
      if (all) {
        return this.finish(remote, {
          error:
            e instanceof FbError
              ? `Facebook said: ${e.message}`
              : 'Something went wrong on our side. Try again.',
        });
      }
      const msg =
        e instanceof FbError
          ? `Facebook said: ${esc(e.message)}`
          : 'Something went wrong on our side.';
      return page(
        profile ? "Couldn't connect the profile" : "Couldn't connect the page",
        `${msg} ${again}`,
        false,
        502,
      );
    }
  }
}
