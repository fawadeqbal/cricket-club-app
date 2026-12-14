import { Injectable } from '@nestjs/common';
import { asc, desc, eq, sql } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import type { DbOrTx } from '../../database/database.types.js';
import {
  auditLog,
  billingEvents,
  clubMembers,
  clubs,
  matches,
  paymentRequests,
  teams,
  tournaments,
  users,
} from '../../database/schema/index.js';
import type { Keyset } from './paging.js';

const c = clubs;
/**
 * `clubs.id` for the subqueries below. In a one-table select Drizzle prints a
 * bare column without its table (`"id"`), which inside a subquery would name
 * the subquery's own `id`; a nested fragment keeps `"clubs"."id"`.
 */
const clubId = sql`${c.id}`;
const clubCreatedAt = sql`${c.createdAt}`;
const owner = sql`cm.club_id = ${clubId} and cm.role = 'owner'`;

/**
 * One club with the numbers the panel's Clubs list shows (legacy admin_clubs(),
 * plus the invite code and the owner's phone the panel read from `clubs`).
 */
const summary = {
  id: c.id,
  name: c.name,
  city: c.city,
  plan: c.plan,
  status: c.status,
  suspendedReason: c.suspendedReason,
  trialEndsAt: c.trialEndsAt,
  trialStartedAt: c.trialStartedAt,
  planExpiresAt: c.planExpiresAt,
  createdAt: c.createdAt,
  notes: c.notes,
  inviteCode: c.inviteCode,
  ownerName: sql<
    string | null
  >`(select cm.name from club_members cm where ${owner} order by cm.created_at, cm.id limit 1)`,
  ownerEmail: sql<
    string | null
  >`(select u.email::text from club_members cm join auth.users u on u.id = cm.profile_id where ${owner} order by cm.created_at, cm.id limit 1)`,
  ownerPhone: sql<
    string | null
  >`(select cm.phone from club_members cm where ${owner} order by cm.created_at, cm.id limit 1)`,
  members: sql<number>`(select count(*)::int from club_members cm where cm.club_id = ${clubId} and cm.status = 'active')`,
  transactions: sql<number>`(select count(*)::int from transactions t where t.club_id = ${clubId} and t.status = 'active')`,
  moneyInPkr:
    sql<number>`(select coalesce(sum(t.amount_pkr), 0)::bigint from transactions t where t.club_id = ${clubId} and t.status = 'active' and t.direction = 'in')`.mapWith(
      Number,
    ),
  moneyOutPkr:
    sql<number>`(select coalesce(sum(t.amount_pkr), 0)::bigint from transactions t where t.club_id = ${clubId} and t.status = 'active' and t.direction = 'out')`.mapWith(
      Number,
    ),
  matches: sql<number>`(select count(*)::int from matches m where m.club_id = ${clubId})`,
  // Supabase ran in UTC: "this month" starts at midnight UTC on the 1st.
  matchesThisMonth: sql<number>`(select count(*)::int from matches m where m.club_id = ${clubId} and m.starts_at >= date_trunc('month', now(), 'UTC'))`,
  tournaments: sql<number>`(select count(*)::int from tournaments t where t.club_id = ${clubId})`,
  lastActivity:
    sql<Date>`greatest((select max(t.created_at) from transactions t where t.club_id = ${clubId}), (select max(m.updated_at) from matches m where m.club_id = ${clubId}), ${clubCreatedAt})`.mapWith(
      c.createdAt,
    ),
  pendingPayments: sql<number>`(select count(*)::int from payment_requests p where p.club_id = ${clubId} and p.status = 'pending')`,
};

const referrer = alias(clubs, 'referrer');

/**
 * Every club, read across tenants for the admin panel, and the few club
 * changes the panel makes. Writes to `clubs` and `audit_log` (clubs area
 * tables) mirror what the legacy admin_* functions and the "platform edits
 * clubs" policy did.
 */
@Injectable()
export class AdminClubsRepository {
  /** Newest club first (legacy admin_clubs: order by created_at desc). */
  list(db: DbOrTx, limit: number, after?: Keyset) {
    return db
      .select({ club: summary, cursorAt: sql<string>`${c.createdAt}::text` })
      .from(c)
      .where(
        after
          ? sql`(${c.createdAt}, ${c.id}) < (${after.at}::timestamptz, ${after.id}::uuid)`
          : undefined,
      )
      .orderBy(desc(c.createdAt), desc(c.id))
      .limit(limit);
  }

  async summary(db: DbOrTx, clubId: string) {
    const [row] = await db
      .select(summary)
      .from(c)
      .where(eq(c.id, clubId))
      .limit(1);
    return row;
  }

  /** The roster, by name (`club_members` with the club's name). */
  members(db: DbOrTx, clubId: string) {
    return db
      .select({ m: clubMembers, clubName: clubs.name, email: users.email })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .leftJoin(users, eq(users.id, clubMembers.profileId))
      .where(eq(clubMembers.clubId, clubId))
      .orderBy(asc(clubMembers.name), asc(clubMembers.id));
  }

  /** The latest 300 matches, newest first. */
  matches(db: DbOrTx, clubId: string) {
    return db
      .select({
        id: matches.id,
        clubId: matches.clubId,
        clubName: clubs.name,
        tournamentId: matches.tournamentId,
        tournament: tournaments.name,
        kind: matches.kind,
        teamA: matches.teamA,
        teamB: matches.teamB,
        format: matches.format,
        overs: matches.overs,
        ballType: matches.ballType,
        venue: matches.venue,
        startsAt: matches.startsAt,
        status: matches.status,
        result: matches.result,
        isPublic: matches.isPublic,
        shortId: matches.shortId,
        summary: sql<unknown>`${matches.publicCard} -> 'summary'`,
      })
      .from(matches)
      .innerJoin(clubs, eq(clubs.id, matches.clubId))
      .leftJoin(tournaments, eq(tournaments.id, matches.tournamentId))
      .where(eq(matches.clubId, clubId))
      .orderBy(desc(matches.startsAt), desc(matches.id))
      .limit(300);
  }

  /** Pro payments, newest first, with the name of the club whose invite code was used. */
  payments(db: DbOrTx, clubId: string) {
    return db
      .select({
        p: paymentRequests,
        clubName: clubs.name,
        referrerName: referrer.name,
      })
      .from(paymentRequests)
      .innerJoin(clubs, eq(clubs.id, paymentRequests.clubId))
      .leftJoin(referrer, eq(referrer.id, paymentRequests.referrerClubId))
      .where(eq(paymentRequests.clubId, clubId))
      .orderBy(desc(paymentRequests.createdAt), desc(paymentRequests.id));
  }

  tournaments(db: DbOrTx, clubId: string) {
    const t = tournaments;
    return db
      .select({
        id: t.id,
        clubId: t.clubId,
        clubName: clubs.name,
        name: t.name,
        format: t.format,
        overs: t.overs,
        ballType: t.ballType,
        startDate: t.startDate,
        entryFeePkr: t.entryFeePkr,
        isPublic: t.isPublic,
        organiserName: t.organiserName,
        teams: sql<number>`(select count(*)::int from tournament_teams tt where tt.tournament_id = ${t.id})`,
        matchesPlayed: sql<number>`(select count(*)::int from matches m where m.tournament_id = ${t.id} and m.status = 'completed')`,
        matchesTotal: sql<number>`(select count(*)::int from matches m where m.tournament_id = ${t.id})`,
      })
      .from(t)
      .innerJoin(clubs, eq(clubs.id, t.clubId))
      .where(eq(t.clubId, clubId))
      .orderBy(desc(t.startDate), desc(t.createdAt));
  }

  /** The latest 200 billing events. */
  billing(db: DbOrTx, clubId: string) {
    const b = billingEvents;
    return db
      .select({
        id: b.id,
        clubId: b.clubId,
        clubName: clubs.name,
        kind: b.kind,
        amountPkr: b.amountPkr,
        note: b.note,
        actor: b.actor,
        at: b.at,
      })
      .from(b)
      .innerJoin(clubs, eq(clubs.id, b.clubId))
      .where(eq(b.clubId, clubId))
      .orderBy(desc(b.at), desc(b.id))
      .limit(200);
  }

  /** Teams by name, with how many players each has. */
  teams(db: DbOrTx, clubId: string) {
    return db
      .select({
        id: teams.id,
        clubId: teams.clubId,
        clubName: clubs.name,
        name: teams.name,
        shortName: teams.shortName,
        color: teams.color,
        isOwn: teams.isOwn,
        players: sql<number>`(select count(*)::int from players p where p.team_id = ${teams.id})`,
        createdAt: teams.createdAt,
      })
      .from(teams)
      .innerJoin(clubs, eq(clubs.id, teams.clubId))
      .where(eq(teams.clubId, clubId))
      .orderBy(asc(teams.name), asc(teams.id));
  }

  /** Name and city (the "platform edits clubs" policy; plan fields stay with billing). */
  async rename(
    db: DbOrTx,
    clubId: string,
    set: { name?: string; city?: string },
  ) {
    const [row] = await db
      .update(c)
      .set(set)
      .where(eq(c.id, clubId))
      .returning({ id: c.id, name: c.name, city: c.city });
    return row;
  }

  /** The club's status, locked until the transaction ends. */
  async lockStatus(db: DbOrTx, clubId: string) {
    const [row] = await db
      .select({ status: c.status })
      .from(c)
      .where(eq(c.id, clubId))
      .for('update');
    return row;
  }

  async setStatus(
    db: DbOrTx,
    clubId: string,
    status: string,
    reason: string | null,
  ) {
    const [row] = await db
      .update(c)
      .set({ status, suspendedReason: reason })
      .where(eq(c.id, clubId))
      .returning({
        id: c.id,
        status: c.status,
        suspendedReason: c.suspendedReason,
      });
    return row!;
  }

  async setNotes(db: DbOrTx, clubId: string, notes: string) {
    const [row] = await db
      .update(c)
      .set({ notes })
      .where(eq(c.id, clubId))
      .returning({ id: c.id, notes: c.notes });
    return row;
  }

  /**
   * Deletes the club; its rows in other tables go with it (foreign keys
   * cascade). The club's change log has no foreign key, so it is cleared
   * here, as legacy admin_delete_club() did. Returns the club's name, or null.
   */
  async delete(db: DbOrTx, clubId: string): Promise<string | null> {
    const [row] = await db
      .delete(c)
      .where(eq(c.id, clubId))
      .returning({ name: c.name });
    if (!row) return null;
    await db.delete(auditLog).where(eq(auditLog.clubId, clubId));
    return row.name;
  }
}
