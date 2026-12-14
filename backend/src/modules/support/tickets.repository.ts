import { Injectable } from '@nestjs/common';
import {
  and,
  asc,
  desc,
  eq,
  getTableColumns,
  gt,
  ne,
  or,
  sql,
} from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  adminActions,
  clubMembers,
  clubs,
  profiles,
  supportMessages,
  supportTickets,
  users,
} from '../../database/schema/index.js';
import { LIMITS, left } from './support.rules.js';

export type TicketRow = typeof supportTickets.$inferSelect;
export type MessageRow = typeof supportMessages.$inferSelect;
export type NewTicket = typeof supportTickets.$inferInsert;

/** A file as a message lists it (support_messages.files). */
export interface StoredFile {
  path: string;
  name: string;
  size: number;
  type: string;
}

export interface ThreadRows {
  ticket: TicketRow & { clubName: string | null };
  messages: {
    id: string;
    fromAdmin: boolean;
    kind: string;
    body: string;
    files: unknown;
    at: Date;
    authorName: string | null;
    authorEmail: string | null;
  }[];
}

export interface MyTicketRow {
  id: string;
  number: number | null;
  subject: string;
  category: string;
  status: string;
  lastMessageAt: Date;
  lastFrom: string;
  unread: number;
  createdAt: Date;
  preview: string | null;
}

export interface AdminTicketRow {
  id: string;
  number: number | null;
  subject: string;
  category: string;
  status: string;
  priority: string;
  source: string;
  name: string;
  email: string;
  phone: string;
  userId: string | null;
  clubId: string | null;
  clubName: string | null;
  createdAt: Date;
  updatedAt: Date;
  lastMessageAt: Date;
  lastFrom: string;
  adminUnread: number;
  messages: number;
  files: number;
  preview: string | null;
  /** last_message_at with microseconds, for the next page's cursor. */
  cursorAt: string;
}

/**
 * The outer ticket's id in a correlated subquery. Spelled out with its table:
 * Drizzle leaves columns unqualified in single-table queries, and a bare "id"
 * inside the subquery would be the message's.
 */
const TICKET_ID = sql.raw('"support_tickets"."id"');

/** Tickets the sweep closes: resolved a week ago, or waiting on the person for two. */
const DUE_FOR_SWEEP = sql`((${supportTickets.status} = 'resolved' and ${supportTickets.resolvedAt} < now() - interval '7 days')
  or (${supportTickets.status} = 'waiting_on_user' and ${supportTickets.lastMessageAt} < now() - interval '14 days'))`;

/** Queries of support_tickets and support_messages. */
@Injectable()
export class TicketsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  /**
   * A ticket by id (with `userId`: only that person's own), or by the hash of a
   * website ticket's link token. Locks the row when `lock`.
   */
  async find(
    db: DbOrTx,
    where: { id?: string; userId?: string; webTokenHash?: string },
    lock = false,
  ): Promise<TicketRow | null> {
    const q = db
      .select()
      .from(supportTickets)
      .where(
        and(
          where.id ? eq(supportTickets.id, where.id) : undefined,
          where.userId ? eq(supportTickets.userId, where.userId) : undefined,
          where.webTokenHash
            ? eq(supportTickets.webTokenHash, where.webTokenHash)
            : undefined,
        ),
      )
      .limit(1);
    const [row] = lock ? await q.for('update') : await q;
    return row ?? null;
  }

  async findByFileKey(db: DbOrTx, fileKey: string): Promise<TicketRow | null> {
    const [row] = await db
      .select()
      .from(supportTickets)
      .where(eq(supportTickets.fileKey, fileKey))
      .limit(1);
    return row ?? null;
  }

  async create(db: DbOrTx, values: NewTicket): Promise<TicketRow> {
    const [row] = await db.insert(supportTickets).values(values).returning();
    return row!;
  }

  /**
   * A message or a change of state. clock_timestamp(): a reply and the change
   * of state it causes keep their order inside one transaction.
   */
  async insertMessage(
    db: DbOrTx,
    m: {
      ticketId: string;
      authorId: string | null;
      fromAdmin: boolean;
      kind: 'message' | 'event';
      body: string;
      files?: StoredFile[];
    },
  ): Promise<string> {
    const [row] = await db
      .insert(supportMessages)
      .values({
        ticketId: m.ticketId,
        authorId: m.authorId,
        fromAdmin: m.fromAdmin,
        kind: m.kind,
        body: m.body,
        files: m.files ?? [],
        createdAt: sql`clock_timestamp()`,
      })
      .returning({ id: supportMessages.id });
    return row!.id;
  }

  /** After a message: who wrote last, and the other side's unread count (legacy post). */
  async noteMessage(db: DbOrTx, ticketId: string, admin: boolean) {
    await db
      .update(supportTickets)
      .set({
        lastMessageAt: sql`now()`,
        updatedAt: sql`now()`,
        lastFrom: admin ? 'admin' : 'user',
        userUnread: admin ? sql`${supportTickets.userUnread} + 1` : 0,
        adminUnread: admin ? 0 : sql`${supportTickets.adminUnread} + 1`,
      })
      .where(eq(supportTickets.id, ticketId));
  }

  async touch(db: DbOrTx, ticketId: string) {
    await db
      .update(supportTickets)
      .set({ updatedAt: sql`now()` })
      .where(eq(supportTickets.id, ticketId));
  }

  /** A new state, with the resolved and closed times it implies (legacy move). */
  async setStatus(db: DbOrTx, ticketId: string, to: string) {
    await db
      .update(supportTickets)
      .set({
        status: to,
        updatedAt: sql`now()`,
        resolvedAt:
          to === 'resolved'
            ? sql`now()`
            : to === 'open'
              ? null
              : sql`${supportTickets.resolvedAt}`,
        closedAt:
          to === 'closed'
            ? sql`now()`
            : to === 'open'
              ? null
              : sql`${supportTickets.closedAt}`,
      })
      .where(eq(supportTickets.id, ticketId));
  }

  async setPriority(db: DbOrTx, ticketId: string, priority: string) {
    await db
      .update(supportTickets)
      .set({ priority, updatedAt: sql`now()` })
      .where(eq(supportTickets.id, ticketId));
  }

  /** Reading a ticket clears that side's unread count (updated_at stays as it was). */
  async markRead(db: DbOrTx, ticketId: string, side: 'user' | 'admin') {
    const col =
      side === 'user' ? supportTickets.userUnread : supportTickets.adminUnread;
    await db
      .update(supportTickets)
      .set({
        ...(side === 'user' ? { userUnread: 0 } : { adminUnread: 0 }),
        updatedAt: sql`${supportTickets.updatedAt}`,
      })
      .where(and(eq(supportTickets.id, ticketId), gt(col, 0)));
  }

  /**
   * The person's own message on the ticket, locked, if files may still be added
   * to it: words (not a change of state), not from support, sent within the
   * last 30 minutes (legacy support_private.attach).
   */
  async findOwnRecentMessage(
    db: DbOrTx,
    ticketId: string,
    messageId: string,
  ): Promise<MessageRow | null> {
    const [row] = await db
      .select()
      .from(supportMessages)
      .where(
        and(
          eq(supportMessages.id, messageId),
          eq(supportMessages.ticketId, ticketId),
          eq(supportMessages.fromAdmin, false),
          eq(supportMessages.kind, 'message'),
          sql`${supportMessages.createdAt} >= now() - interval '30 minutes'`,
        ),
      )
      .limit(1)
      .for('update');
    return row ?? null;
  }

  async setMessageFiles(db: DbOrTx, messageId: string, files: unknown[]) {
    await db
      .update(supportMessages)
      .set({ files })
      .where(eq(supportMessages.id, messageId));
  }

  /** Tickets this person opened in the last hour. */
  async countRecentByUser(db: DbOrTx, userId: string): Promise<number> {
    const [row] = await db
      .select({ n: sql<number>`count(*)::int` })
      .from(supportTickets)
      .where(
        and(
          eq(supportTickets.userId, userId),
          sql`${supportTickets.createdAt} > now() - interval '1 hour'`,
        ),
      );
    return row?.n ?? 0;
  }

  /** The person's own messages (and state changes) on a ticket in the last hour. */
  async countRecentUserMessages(db: DbOrTx, ticketId: string): Promise<number> {
    const [row] = await db
      .select({ n: sql<number>`count(*)::int` })
      .from(supportMessages)
      .where(
        and(
          eq(supportMessages.ticketId, ticketId),
          eq(supportMessages.fromAdmin, false),
          sql`${supportMessages.createdAt} > now() - interval '1 hour'`,
        ),
      );
    return row?.n ?? 0;
  }

  /** Recent website tickets: from this IP (hash) in the last hour, from this email in the last hour, from anyone in the last minute. */
  async countRecentWeb(
    db: DbOrTx,
    origin: string | null,
    email: string,
  ): Promise<{ byOrigin: number; byEmail: number; lastMinute: number }> {
    const [row] = await db
      .select({
        byOrigin: origin
          ? sql<number>`count(*) filter (where ${supportTickets.originHash} = ${origin} and ${supportTickets.createdAt} > now() - interval '1 hour')::int`
          : sql<number>`0`,
        byEmail: sql<number>`count(*) filter (where ${supportTickets.source} = 'website' and lower(${supportTickets.email}) = ${email} and ${supportTickets.createdAt} > now() - interval '1 hour')::int`,
        lastMinute: sql<number>`count(*) filter (where ${supportTickets.source} = 'website' and ${supportTickets.createdAt} > now() - interval '1 minute')::int`,
      })
      .from(supportTickets)
      .where(sql`${supportTickets.createdAt} > now() - interval '1 hour'`);
    return {
      byOrigin: Number(row?.byOrigin ?? 0),
      byEmail: row?.byEmail ?? 0,
      lastMinute: row?.lastMinute ?? 0,
    };
  }

  /** Who opens an app ticket: name, email and phone as the account has them (legacy support_open). */
  async identity(
    db: DbOrTx,
    userId: string,
  ): Promise<{ name: string; email: string; phone: string } | null> {
    const [row] = await db
      .select({
        name: sql<string>`coalesce(nullif(${profiles.name}, ''), nullif(${users.rawUserMetaData}->>'name', ''),
          nullif(${users.rawUserMetaData}->>'full_name', ''), split_part(coalesce(${users.email}::text, ''), '@', 1))`,
        email: sql<string>`coalesce(${users.email}::text, '')`,
        phone: sql<string>`coalesce(nullif(${profiles.phone}, ''), ${users.phone}::text, '')`,
      })
      .from(users)
      .leftJoin(profiles, eq(profiles.id, users.id))
      .where(eq(users.id, userId))
      .limit(1);
    return row ?? null;
  }

  /** Any membership row of the person in the club (support_open keeps the club only then). */
  async isInClub(db: DbOrTx, clubId: string, userId: string): Promise<boolean> {
    const [row] = await db
      .select({ id: clubMembers.id })
      .from(clubMembers)
      .where(
        and(eq(clubMembers.clubId, clubId), eq(clubMembers.profileId, userId)),
      )
      .limit(1);
    return !!row;
  }

  /** A ticket with its club's name and every message with its author (legacy support_private.thread). */
  async thread(db: DbOrTx, ticketId: string): Promise<ThreadRows | null> {
    const [ticket] = await db
      .select({ ...getTableColumns(supportTickets), clubName: clubs.name })
      .from(supportTickets)
      .leftJoin(clubs, eq(clubs.id, supportTickets.clubId))
      .where(eq(supportTickets.id, ticketId))
      .limit(1);
    if (!ticket) return null;
    const messages = await db
      .select({
        id: supportMessages.id,
        fromAdmin: supportMessages.fromAdmin,
        kind: supportMessages.kind,
        body: supportMessages.body,
        files: supportMessages.files,
        at: supportMessages.createdAt,
        authorName: profiles.name,
        authorEmail: users.email,
      })
      .from(supportMessages)
      .leftJoin(profiles, eq(profiles.id, supportMessages.authorId))
      .leftJoin(users, eq(users.id, supportMessages.authorId))
      .where(eq(supportMessages.ticketId, ticketId))
      .orderBy(asc(supportMessages.createdAt), asc(supportMessages.id));
    return { ticket, messages };
  }

  /** The last words written on the ticket (events left out), cut to `n` characters. */
  private preview(n: number) {
    return sql<
      string | null
    >`(select left(m.body, ${sql.raw(String(n))}) from ${supportMessages} m
        where m.ticket_id = ${TICKET_ID} and m.kind = 'message'
        order by m.created_at desc limit 1)`;
  }

  /** The person's tickets, latest activity first (legacy support_my_tickets). */
  async mine(userId: string): Promise<MyTicketRow[]> {
    return this.db
      .select({
        id: supportTickets.id,
        number: supportTickets.number,
        subject: supportTickets.subject,
        category: supportTickets.category,
        status: supportTickets.status,
        lastMessageAt: supportTickets.lastMessageAt,
        lastFrom: supportTickets.lastFrom,
        unread: supportTickets.userUnread,
        createdAt: supportTickets.createdAt,
        preview: this.preview(LIMITS.myPreview),
      })
      .from(supportTickets)
      .where(eq(supportTickets.userId, userId))
      .orderBy(desc(supportTickets.lastMessageAt), desc(supportTickets.id));
  }

  /** Every ticket for the panel, latest activity first, one page (legacy admin_support_tickets). */
  async adminPage(
    limit: number,
    after?: { at: string; id: string },
  ): Promise<AdminTicketRow[]> {
    return this.db
      .select({
        id: supportTickets.id,
        number: supportTickets.number,
        subject: supportTickets.subject,
        category: supportTickets.category,
        status: supportTickets.status,
        priority: supportTickets.priority,
        source: supportTickets.source,
        name: supportTickets.name,
        email: supportTickets.email,
        phone: supportTickets.phone,
        userId: supportTickets.userId,
        clubId: supportTickets.clubId,
        clubName: clubs.name,
        createdAt: supportTickets.createdAt,
        updatedAt: supportTickets.updatedAt,
        lastMessageAt: supportTickets.lastMessageAt,
        lastFrom: supportTickets.lastFrom,
        adminUnread: supportTickets.adminUnread,
        messages: sql<number>`(select count(*)::int from ${supportMessages} m
          where m.ticket_id = ${TICKET_ID} and m.kind = 'message')`,
        files: sql<number>`(select coalesce(sum(jsonb_array_length(m.files)), 0)::int from ${supportMessages} m
          where m.ticket_id = ${TICKET_ID})`,
        preview: this.preview(LIMITS.adminPreview),
        cursorAt: sql<string>`to_char(${supportTickets.lastMessageAt} at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`,
      })
      .from(supportTickets)
      .leftJoin(clubs, eq(clubs.id, supportTickets.clubId))
      .where(
        after
          ? sql`(${supportTickets.lastMessageAt}, ${supportTickets.id}) < (${after.at}::timestamptz, ${after.id}::uuid)`
          : undefined,
      )
      .orderBy(desc(supportTickets.lastMessageAt), desc(supportTickets.id))
      .limit(limit);
  }

  /** Tickets to answer: open, or an unread reply on one that isn't closed (the panel's badge). */
  async countToAnswer(): Promise<number> {
    const [row] = await this.db
      .select({ n: sql<number>`count(*)::int` })
      .from(supportTickets)
      .where(
        or(
          eq(supportTickets.status, 'open'),
          and(
            gt(supportTickets.adminUnread, 0),
            ne(supportTickets.status, 'closed'),
          ),
        ),
      );
    return row?.n ?? 0;
  }

  /** Ids of the tickets the sweep closes. */
  async dueForSweep(): Promise<string[]> {
    const rows = await this.db
      .select({ id: supportTickets.id })
      .from(supportTickets)
      .where(DUE_FOR_SWEEP);
    return rows.map((r) => r.id);
  }

  /** The ticket, locked, if it is still due for the sweep. */
  async lockIfDue(db: DbOrTx, ticketId: string): Promise<TicketRow | null> {
    const [row] = await db
      .select()
      .from(supportTickets)
      .where(and(eq(supportTickets.id, ticketId), DUE_FOR_SWEEP))
      .limit(1)
      .for('update');
    return row ?? null;
  }

  /**
   * The admin panel's audit log (legacy admin_log, which the admin_support_*
   * functions called): writes the platform area's admin_actions table.
   */
  async logAdminAction(
    db: DbOrTx,
    a: {
      actor: string;
      action: string;
      ticket: TicketRow;
      summary: string;
    },
  ) {
    await db.insert(adminActions).values({
      actor: a.actor,
      action: a.action,
      targetType: 'ticket',
      targetId: a.ticket.id,
      targetName: `#${a.ticket.number} ${a.ticket.subject}`,
      summary: left(a.summary, 500),
    });
  }
}
