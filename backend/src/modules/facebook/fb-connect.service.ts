import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { ClubAccess } from '../access/auth-user.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { FacebookConfig } from './facebook.config.js';
import {
  type ChoiceItemView,
  FbConnectRepository,
} from './fb-connect.repository.js';
import { FbGraph } from './fb-graph.service.js';
import { PRO_ONLY } from './fb-phone.service.js';
import { FbRepository } from './fb.repository.js';
import {
  capOf,
  digits,
  errorText,
  isObject,
  left,
  liveVerdict,
  nowIso,
  txt,
} from './fb-text.js';

export const CONNECT_KINDS = ['page', 'profile', 'all'] as const;

export interface ConnectStartView {
  state: string;
  /** Facebook Login in the app's tab (the API's OAuth callback). */
  url: string;
  /** The same login on another device (`<code>.r`). */
  elsewhereUrl: string;
}

export type ConnectResultView =
  { state: 'ok'; choice: string } | { state: 'waiting' } | { state: 'expired' };

export type ConnectOptionsView =
  | { state: 'expired' }
  | {
      state: 'ok';
      account: { id: string; name: string };
      items: ChoiceItemView[];
    };

export type ConnectChooseView =
  { state: 'expired' } | { state: 'ok'; names: (string | null)[] };

export type OfferResult =
  { state: 'expired' } | { state: 'nothing' } | { state: 'ok'; choice: string };

export type SaveResult =
  | { state: 'expired' }
  | { state: 'no_pages' }
  | { state: 'ok'; pages: (string | null)[] };

export interface LiveAccountView {
  provider: string;
  accountId: string;
  name: string | null;
  places: number;
  loginEnds: string | null;
}

function timeOrNull(s: string | null): Date | null {
  if (!s) return null;
  const d = new Date(s);
  return Number.isNaN(d.getTime()) ? null : d;
}

/**
 * Connecting a club's Facebook pages and profile (fb_connect_start, _offer,
 * _save, _result, _options, _choose), the accounts list (live_accounts), and
 * checking that a place may go live (fb_check_live, read_cap,
 * fb_check_lives). Tokens never leave the server.
 */
@Injectable()
export class FbConnect {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: FbConnectRepository,
    private readonly fb: FbRepository,
    private readonly graph: FbGraph,
    private readonly entitlements: EntitlementsService,
    private readonly events: DomainEvents,
    private readonly config: FacebookConfig,
  ) {}

  /** Legacy has_club_role(club, ['owner', 'admin']): connecting Facebook is for owners and admins. */
  private assertOwnerOrAdmin(club: ClubAccess): void {
    if (club.role !== 'owner' && club.role !== 'admin') {
      throw Errors.forbidden(
        'Only the club owner or an admin can connect Facebook.',
      );
    }
  }

  private loginUrl(state: string): string {
    const u = new URL(this.config.redirectUrl);
    u.searchParams.set('state', state);
    return u.toString();
  }

  /** public.fb_connect_start: a one-time code for one Facebook Login. */
  async start(
    club: ClubAccess,
    userId: string,
    kind: string | null | undefined,
  ): Promise<ConnectStartView> {
    this.assertOwnerOrAdmin(club);
    if (!(await this.entitlements.has(club.clubId, 'liveStream'))) {
      throw Errors.planRequired(PRO_ONLY);
    }
    const k = kind ?? 'page';
    if (!(CONNECT_KINDS as readonly string[]).includes(k)) {
      throw Errors.badRequest('bad kind', 'BAD_KIND');
    }
    const state = await this.repo.newState(club.clubId, userId, k);
    const suffix = k === 'all' ? '.x' : k === 'profile' ? '.u' : '';
    return {
      state,
      url: this.loginUrl(state + suffix),
      elsewhereUrl: this.loginUrl(`${state}.r`),
    };
  }

  /**
   * public.fb_connect_result: what a login on another device came to, for
   * the app that started it ('waiting' until it is done).
   */
  async result(club: ClubAccess, state: string): Promise<ConnectResultView> {
    const ch = await this.repo.latestChoice(state, club.clubId);
    if (ch) {
      this.assertOwnerOrAdmin(club);
      return { state: 'ok', choice: ch.id };
    }
    const st = await this.repo.findState(state, club.clubId);
    if (!st) return { state: 'expired' };
    this.assertOwnerOrAdmin(club);
    return { state: 'waiting' };
  }

  /** public.fb_connect_options: the profile and pages a login found, to pick from. */
  async options(
    club: ClubAccess,
    choiceId: string,
  ): Promise<ConnectOptionsView> {
    const ch = await this.repo.choice(choiceId, club.clubId);
    if (!ch) return { state: 'expired' };
    this.assertOwnerOrAdmin(club);
    return {
      state: 'ok',
      account: { id: ch.accountId, name: ch.accountName },
      items: await this.repo.choiceItems(ch.id),
    };
  }

  /**
   * public.fb_connect_choose: saves the picked pages and profile as stream
   * destinations; the ones left out stop being destinations (and their
   * tokens go). A connected place becomes the default unless a connected one
   * already is.
   */
  async choose(
    club: ClubAccess,
    choiceId: string,
    ids: string[],
  ): Promise<ConnectChooseView> {
    const removed: { id: string; clubId: string; fbPageId: string | null }[] =
      [];
    const out = await this.db.transaction(
      async (tx): Promise<ConnectChooseView> => {
        const ch = await this.repo.choice(choiceId, club.clubId, tx);
        if (!ch) return { state: 'expired' };
        this.assertOwnerOrAdmin(club);
        const items = (Array.isArray(ch.items) ? ch.items : [])
          .filter(isObject)
          .filter((i) => !!txt(i.id) && !!txt(i.token));
        // Legacy: the destination and club_live inserts refused clubs without live streaming.
        if (
          items.some((i) => ids.includes(txt(i.id)!)) &&
          !(await this.entitlements.has(club.clubId, 'liveStream'))
        ) {
          throw Errors.planRequired(PRO_ONLY);
        }
        await this.repo.deleteChoice(tx, ch.id);
        let first: string | null = null;
        const names: (string | null)[] = [];
        for (const i of items) {
          const pageId = txt(i.id)!;
          const kind = txt(i.kind) ?? 'page';
          if (!ids.includes(pageId)) {
            removed.push(
              ...(await this.repo.deleteDestinationsByPage(
                tx,
                club.clubId,
                pageId,
              )),
            );
            continue;
          }
          await this.repo.savePage(tx, {
            clubId: club.clubId,
            pageId,
            token: txt(i.token)!,
            connectedBy: left(ch.accountName, 120),
            kind,
            expiresAt: timeOrNull(txt(i.expires_at)),
          });
          const name = txt(i.name);
          let dest = await this.repo.destinationIdByPage(
            tx,
            club.clubId,
            pageId,
          );
          if (!dest) {
            dest = await this.repo.insertDestination(tx, {
              clubId: club.clubId,
              name: left(name ?? '', 80),
              kind,
              fbPageId: pageId,
              createdBy: ch.userId,
              fbAccountId: ch.accountId,
              fbAccountName: left(ch.accountName, 120),
            });
          } else {
            await this.repo.updateDestination(tx, dest, {
              name: name === null ? null : left(name, 80),
              kind,
              fbAccountId: ch.accountId,
              fbAccountName: left(ch.accountName, 120),
            });
          }
          first ??= dest;
          names.push(name);
        }
        if (first) await this.repo.makeDefault(tx, club.clubId, first);
        return { state: 'ok', names };
      },
    );
    for (const d of removed) {
      this.events.emit('live.destination.deleted', {
        destinationId: d.id,
        clubId: d.clubId,
        fbPageId: d.fbPageId,
      });
    }
    return out;
  }

  /**
   * public.fb_connect_offer (the OAuth callback's login for both): keeps the
   * profile and pages a login found aside under a new choice code.
   */
  async offer(
    state: string,
    account: { id?: string | null; name?: string | null },
    items: Record<string, unknown>[],
  ): Promise<OfferResult> {
    return this.db.transaction(async (tx): Promise<OfferResult> => {
      const st = await this.repo.takeState(tx, state);
      if (!st) return { state: 'expired' };
      if (!account.id || !items.length) return { state: 'nothing' };
      const choice = await this.repo.newChoice(tx, {
        clubId: st.clubId,
        userId: st.userId,
        accountId: account.id,
        accountName: left(account.name ?? '', 120),
        items,
        state,
      });
      return { state: 'ok', choice };
    });
  }

  /**
   * public.fb_connect_save (the OAuth callback's pages-only and profile-only
   * logins of older apps): saves what the login was started for.
   */
  async save(
    state: string,
    user: string,
    pages: Record<string, unknown>[],
  ): Promise<SaveResult> {
    return this.db.transaction(async (tx): Promise<SaveResult> => {
      const st = await this.repo.takeState(tx, state);
      if (!st) return { state: 'expired' };
      const by = left(user, 120);
      const keep = pages.filter(
        (p) =>
          !!txt(p.id) && !!txt(p.token) && (txt(p.kind) ?? 'page') === st.kind,
      );
      if (
        keep.length &&
        !(await this.entitlements.has(st.clubId, 'liveStream'))
      ) {
        throw Errors.planRequired(PRO_ONLY);
      }
      let first: string | null = null;
      const names: (string | null)[] = [];
      for (const p of keep) {
        const pageId = txt(p.id)!;
        const kind = txt(p.kind) ?? 'page';
        await this.repo.savePage(tx, {
          clubId: st.clubId,
          pageId,
          token: txt(p.token)!,
          connectedBy: by,
          kind,
          expiresAt: timeOrNull(txt(p.expires_at)),
        });
        const name = txt(p.name);
        let dest = await this.repo.destinationIdByPage(tx, st.clubId, pageId);
        if (!dest) {
          dest = await this.repo.insertDestination(tx, {
            clubId: st.clubId,
            name: left(name ?? '', 80),
            kind,
            fbPageId: pageId,
            createdBy: st.userId,
            fbAccountId: kind === 'profile' ? pageId : null,
            fbAccountName: by || null,
          });
        } else {
          await this.repo.updateDestination(tx, dest, {
            name: name === null ? null : left(name, 80),
            kind,
            fbAccountName: by || null,
            keepAccountName: true,
          });
        }
        first ??= dest;
        names.push(name);
      }
      if (!first) return { state: 'no_pages' };
      await this.repo.makeDefault(tx, st.clubId, first);
      return { state: 'ok', pages: names };
    });
  }

  /** public.live_accounts: the Facebook accounts and pages the club streams to. */
  async liveAccounts(clubId: string): Promise<LiveAccountView[]> {
    const rows = await this.repo.liveAccounts(clubId);
    return rows.map((r) => ({
      ...r,
      loginEnds: r.loginEnds ? r.loginEnds.toISOString() : null,
    }));
  }

  /**
   * public.fb_check_live: whether a page or profile may go live. A page: its
   * follower count (100 needed; a refusal for the account's age stands). A
   * profile: an unpublished test video (made and deleted), only when asked
   * again or never checked.
   */
  async checkLive(destinationId: string, force: boolean): Promise<unknown> {
    const d = await this.fb.destination(destinationId);
    if (!d)
      throw Errors.notFound('Destination not found', 'DESTINATION_NOT_FOUND');
    const p = await this.fb.page(d.clubId, d.fbPageId);
    if (!p?.token || !d.fbPageId) return { ok: false, reason: 'expired' };
    const known = isObject(d.liveCheck) ? d.liveCheck : null;
    if ((await this.graph.usagePct()) >= 75) return d.liveCheck ?? {};

    if ((p.kind ?? 'page') !== 'profile') {
      const r = await this.graph.graph('GET', d.fbPageId, {
        fields: 'followers_count',
        access_token: p.token,
      });
      const n = r.status === 200 ? digits(r.body?.followers_count) : null;
      if (n !== null) {
        let v: Record<string, unknown> =
          n >= 100
            ? { ok: true, n, at: nowIso() }
            : { ok: false, reason: 'followers', n, at: nowIso() };
        // A real refusal for the account's age stands until a live works.
        if (v.ok === true && known?.reason === 'age') v = { ...known, n };
        await this.repo.setLiveCheck(d.id, v, n);
        return v;
      }
      const v = liveVerdict(r);
      if (v?.reason === 'expired') {
        await this.repo.setLiveCheck(d.id, { ...v });
        return v;
      }
      return d.liveCheck ?? {};
    }

    if (!force && d.liveCheck !== null && d.liveCheck !== undefined) {
      return d.liveCheck;
    }
    const r = await this.graph.graph('POST', `${d.fbPageId}/live_videos`, {
      status: 'UNPUBLISHED',
      title: 'Test',
      privacy: '{"value":"EVERYONE"}',
      access_token: p.token,
    });
    const v = liveVerdict(r);
    const vid = r.status === 200 ? txt(r.body?.id) : null;
    if (vid !== null) {
      const cap = await this.readCap(d.clubId, d.fbPageId, vid, p.token);
      await this.graph.graph('POST', vid, {
        method: 'delete',
        access_token: p.token,
      });
      await this.repo.setLiveCheck(d.id, { ...v });
      return { ...v, cap };
    }
    // Facebook said no for a reason it didn't name: don't grey the profile out.
    const unknown = v ?? {
      ok: null,
      reason: 'unknown',
      message: left(errorText(r), 160),
      at: nowIso(),
    };
    await this.repo.setLiveCheck(d.id, { ...unknown });
    return unknown;
  }

  /**
   * fb_private.read_cap: what a profile's "Public" video can really be seen
   * by (Facebook may hold a profile to friends). Null when not a profile
   * going live publicly, or Facebook didn't say.
   */
  async readCap(
    clubId: string,
    pageId: string,
    liveId: string,
    token: string,
  ): Promise<string | null> {
    try {
      const a = await this.fb.pageAudience(clubId, pageId);
      if (a?.kind !== 'profile' || a.audience !== 'public') return null;
      const r = await this.graph.graph('GET', liveId, {
        fields: 'video{privacy}',
        access_token: token,
      });
      if (r.status !== 200) return null;
      const v = capOf(txt(r.body?.video?.privacy?.value));
      if (v !== null) await this.fb.setCap(clubId, pageId, v === '' ? null : v);
      return v === '' ? null : v;
    } catch {
      return null;
    }
  }

  /**
   * public.fb_check_lives: checks up to 6 of the club's pages not checked in
   * 12 hours (not while Facebook's limits are half used).
   */
  async checkLives(clubId: string): Promise<number> {
    if ((await this.graph.usagePct()) >= 50) return 0;
    let n = 0;
    for (const id of await this.repo.pagesToCheck(clubId)) {
      try {
        await this.checkLive(id, false);
        n++;
      } catch {
        // one page's failure doesn't stop the others (legacy: exception when others then null)
      }
    }
    return n;
  }

  /** fb_private.forget_page (trigger t_forget_fb_page): a removed destination's token goes too. */
  async forgetPage(clubId: string, pageId: string | null): Promise<void> {
    if (!pageId) return;
    await this.fb.deletePage(clubId, pageId);
  }

  /** delete_my_account's Facebook part: the person's pending logins, choices and profile tokens. */
  forgetUser(userId: string): Promise<void> {
    return this.repo.forgetUser(userId);
  }
}
