import { randomBytes, randomUUID } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { and, asc, desc, eq, gt, lt, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  clubLive,
  fbChoices,
  fbOauthStates,
  fbPages,
  liveDestinations,
} from '../../database/schema/index.js';

export type StateRow = typeof fbOauthStates.$inferSelect;
export type ChoiceRow = typeof fbChoices.$inferSelect;

/** A page or profile picked or found in a login (fb_connect_save / fb_connect_choose). */
export interface SavedPage {
  clubId: string;
  pageId: string;
  token: string;
  connectedBy: string;
  kind: string;
  expiresAt: Date | null;
}

/** One row of live_accounts. */
export interface LiveAccountRow {
  provider: string;
  accountId: string;
  name: string | null;
  places: number;
  loginEnds: Date | null;
}

/** One login choice item as fb_connect_options shows it. */
export interface ChoiceItemView {
  id: string | null;
  name: string | null;
  kind: string;
  category: string;
  on: boolean;
}

const code = (): string => randomBytes(24).toString('hex');
const recent = (
  col: typeof fbOauthStates.createdAt | typeof fbChoices.createdAt,
) => gt(col, sql`now() - interval '30 minutes'`);

/**
 * Connecting Facebook: one-time login states (fb_private.oauth_states), the
 * pages and profile a login found, kept aside for the owner to pick from
 * (fb_private.choices), and the saved tokens (fb_private.pages) with their
 * stream destinations (public.live_destinations and the club's default in
 * public.club_live, written here because fb_connect_save/choose did).
 */
@Injectable()
export class FbConnectRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  // -------------------------------------------------------------- states

  /** fb_connect_start: a new one-time code; codes older than an hour go. */
  async newState(
    clubId: string,
    userId: string | null,
    kind: string,
  ): Promise<string> {
    await this.db
      .delete(fbOauthStates)
      .where(lt(fbOauthStates.createdAt, sql`now() - interval '1 hour'`));
    const state = code();
    await this.db.insert(fbOauthStates).values({ state, clubId, userId, kind });
    return state;
  }

  /** Uses up a login's code started in the last 30 minutes (offer, save). */
  async takeState(tx: DbOrTx, state: string): Promise<StateRow | null> {
    const [row] = await tx
      .delete(fbOauthStates)
      .where(
        and(eq(fbOauthStates.state, state), recent(fbOauthStates.createdAt)),
      )
      .returning();
    return row ?? null;
  }

  async findState(state: string, clubId: string): Promise<StateRow | null> {
    const [row] = await this.db
      .select()
      .from(fbOauthStates)
      .where(
        and(
          eq(fbOauthStates.state, state),
          eq(fbOauthStates.clubId, clubId),
          recent(fbOauthStates.createdAt),
        ),
      )
      .limit(1);
    return row ?? null;
  }

  // ------------------------------------------------------------- choices

  /** fb_connect_offer: keeps what a login found; choices older than an hour go. */
  async newChoice(
    tx: DbOrTx,
    row: Omit<ChoiceRow, 'id' | 'createdAt'>,
  ): Promise<string> {
    await tx
      .delete(fbChoices)
      .where(lt(fbChoices.createdAt, sql`now() - interval '1 hour'`));
    const id = code();
    await tx.insert(fbChoices).values({ ...row, id });
    return id;
  }

  /** The newest choice a login's code led to (fb_connect_result). */
  async latestChoice(state: string, clubId: string): Promise<ChoiceRow | null> {
    const [row] = await this.db
      .select()
      .from(fbChoices)
      .where(
        and(
          eq(fbChoices.state, state),
          eq(fbChoices.clubId, clubId),
          recent(fbChoices.createdAt),
        ),
      )
      .orderBy(desc(fbChoices.createdAt))
      .limit(1);
    return row ?? null;
  }

  async choice(
    id: string,
    clubId: string,
    db: DbOrTx = this.db,
  ): Promise<ChoiceRow | null> {
    const [row] = await db
      .select()
      .from(fbChoices)
      .where(
        and(
          eq(fbChoices.id, id),
          eq(fbChoices.clubId, clubId),
          recent(fbChoices.createdAt),
        ),
      )
      .limit(1);
    return row ?? null;
  }

  async deleteChoice(tx: DbOrTx, id: string): Promise<void> {
    await tx.delete(fbChoices).where(eq(fbChoices.id, id));
  }

  /** fb_connect_options' items: profile first, then pages by name; `on` when already a destination. */
  async choiceItems(choiceId: string): Promise<ChoiceItemView[]> {
    const { rows } = await this.db.execute<{
      id: string | null;
      name: string | null;
      kind: string;
      category: string;
      on: boolean;
    }>(sql`
      select i->>'id' as id,
             i->>'name' as name,
             coalesce(i->>'kind', 'page') as kind,
             coalesce(i->>'category', '') as category,
             exists (select 1 from public.live_destinations d
                      where d.club_id = ch.club_id and d.fb_page_id = i->>'id') as "on"
        from fb_private.choices ch, jsonb_array_elements(ch.items) i
       where ch.id = ${choiceId}
       order by (i->>'kind') = 'page', i->>'name'`);
    return rows;
  }

  // -------------------------------------------- pages and destinations

  /** Saves (or replaces) a page's or profile's token. */
  async savePage(tx: DbOrTx, p: SavedPage): Promise<void> {
    await tx
      .insert(fbPages)
      .values({
        clubId: p.clubId,
        pageId: p.pageId,
        token: p.token,
        connectedBy: p.connectedBy,
        connectedAt: sql`now()`,
        kind: p.kind,
        expiresAt: p.expiresAt,
      })
      .onConflictDoUpdate({
        target: [fbPages.clubId, fbPages.pageId],
        set: {
          token: sql`excluded.token`,
          connectedBy: sql`excluded.connected_by`,
          connectedAt: sql`now()`,
          kind: sql`excluded.kind`,
          expiresAt: sql`excluded.expires_at`,
        },
      });
  }

  async destinationIdByPage(
    tx: DbOrTx,
    clubId: string,
    pageId: string,
  ): Promise<string | null> {
    const [row] = await tx
      .select({ id: liveDestinations.id })
      .from(liveDestinations)
      .where(
        and(
          eq(liveDestinations.clubId, clubId),
          eq(liveDestinations.fbPageId, pageId),
        ),
      )
      .limit(1);
    return row?.id ?? null;
  }

  async insertDestination(
    tx: DbOrTx,
    d: {
      clubId: string;
      name: string;
      kind: string;
      fbPageId: string;
      createdBy: string | null;
      fbAccountId: string | null;
      fbAccountName: string | null;
    },
  ): Promise<string> {
    const id = randomUUID();
    await tx.insert(liveDestinations).values({ ...d, id, streamKey: '' });
    return id;
  }

  async updateDestination(
    tx: DbOrTx,
    id: string,
    set: {
      name: string | null;
      kind: string;
      fbAccountId?: string | null;
      fbAccountName?: string | null;
      keepAccountName?: boolean;
    },
  ): Promise<void> {
    await tx
      .update(liveDestinations)
      .set({
        name:
          set.name === null
            ? sql`left(${liveDestinations.name}, 80)`
            : set.name,
        kind: set.kind,
        ...(set.fbAccountId !== undefined
          ? { fbAccountId: set.fbAccountId }
          : {}),
        ...(set.keepAccountName
          ? {
              fbAccountName: sql`coalesce(${set.fbAccountName ?? null}::text, ${liveDestinations.fbAccountName})`,
            }
          : set.fbAccountName !== undefined
            ? { fbAccountName: set.fbAccountName }
            : {}),
      })
      .where(eq(liveDestinations.id, id));
  }

  /** A page left out of a choice stops being a destination (its token goes too). */
  async deleteDestinationsByPage(
    tx: DbOrTx,
    clubId: string,
    pageId: string,
  ): Promise<{ id: string; clubId: string; fbPageId: string | null }[]> {
    const rows = await tx
      .delete(liveDestinations)
      .where(
        and(
          eq(liveDestinations.clubId, clubId),
          eq(liveDestinations.fbPageId, pageId),
        ),
      )
      .returning({
        id: liveDestinations.id,
        clubId: liveDestinations.clubId,
        fbPageId: liveDestinations.fbPageId,
      });
    if (rows.length) {
      await tx
        .delete(fbPages)
        .where(and(eq(fbPages.clubId, clubId), eq(fbPages.pageId, pageId)));
    }
    return rows;
  }

  /**
   * The connected place becomes the club's default destination, unless the
   * default already is a connected Facebook place that is still there.
   */
  async makeDefault(tx: DbOrTx, clubId: string, destId: string): Promise<void> {
    await tx
      .insert(clubLive)
      .values({ clubId, destinationId: destId })
      .onConflictDoUpdate({
        target: clubLive.clubId,
        set: { destinationId: destId, updatedAt: sql`now()` },
        setWhere: sql`${clubLive.destinationId} is null
          or not exists (select 1 from public.live_destinations d
                          where d.id = ${clubLive.destinationId} and d.fb_page_id is not null)`,
      });
  }

  // ------------------------------------------------------------ queries

  /** public.live_accounts: one row per Facebook account (or page) the club streams to. */
  async liveAccounts(clubId: string): Promise<LiveAccountRow[]> {
    const { rows } = await this.db.execute<{
      provider: string;
      account_id: string;
      name: string | null;
      places: number;
      login_ends: Date | string | null;
    }>(sql`
      select 'facebook' as provider,
             coalesce(d.fb_account_id, d.fb_page_id, d.id::text) as account_id,
             max(coalesce(d.fb_account_name, d.name)) as name,
             count(*)::int as places,
             min(p.expires_at) as login_ends
        from public.live_destinations d
        left join fb_private.pages p on p.club_id = d.club_id and p.page_id = d.fb_page_id
       where d.club_id = ${clubId}
       group by coalesce(d.fb_account_id, d.fb_page_id, d.id::text)
       order by 3`);
    return rows.map((r) => ({
      provider: r.provider,
      accountId: r.account_id,
      name: r.name,
      places: Number(r.places),
      loginEnds:
        r.login_ends === null
          ? null
          : r.login_ends instanceof Date
            ? r.login_ends
            : new Date(r.login_ends),
    }));
  }

  /** fb_check_lives: up to 6 connected pages (not profiles) not checked in 12 hours. */
  async pagesToCheck(clubId: string): Promise<string[]> {
    const rows = await this.db
      .select({ id: liveDestinations.id })
      .from(liveDestinations)
      .innerJoin(
        fbPages,
        and(
          eq(fbPages.clubId, liveDestinations.clubId),
          eq(fbPages.pageId, liveDestinations.fbPageId),
        ),
      )
      .where(
        and(
          eq(liveDestinations.clubId, clubId),
          sql`coalesce(${fbPages.kind}, 'page') <> 'profile'`,
          sql`(${liveDestinations.liveCheck} is null
               or coalesce((${liveDestinations.liveCheck}->>'at')::timestamptz, 'epoch') < now() - interval '12 hours')`,
        ),
      )
      .orderBy(asc(liveDestinations.createdAt))
      .limit(6);
    return rows.map((r) => r.id);
  }

  /** Keeps a check's verdict (and the follower count when Facebook gave it). */
  async setLiveCheck(
    destId: string,
    liveCheck: Record<string, unknown>,
    followers?: number,
  ): Promise<void> {
    await this.db
      .update(liveDestinations)
      .set({
        liveCheck,
        ...(followers !== undefined ? { followers } : {}),
      })
      .where(eq(liveDestinations.id, destId));
  }

  /** A deleted person's pending logins and the choices they left (they hold tokens). */
  async forgetUser(userId: string): Promise<void> {
    await this.db.delete(fbOauthStates).where(eq(fbOauthStates.userId, userId));
    await this.db.delete(fbChoices).where(eq(fbChoices.userId, userId));
    await this.db.execute(sql`
      delete from fb_private.pages p
       using public.live_destinations d
       where d.created_by = ${userId} and d.kind = 'profile'
         and p.club_id = d.club_id and p.page_id = d.fb_page_id`);
  }
}
