import { Injectable } from '@nestjs/common';
import { and, asc, count, desc, eq, isNull, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { clubMembers, clubs } from '../../database/schema/index.js';
import type { AdminMemberView, MemberRow } from './clubs.views.js';
import { cursorAt, olderThan } from './paging.js';

export type NewMember = typeof clubMembers.$inferInsert;
export type MemberChanges = Partial<
  Pick<
    NewMember,
    | 'name'
    | 'phone'
    | 'role'
    | 'status'
    | 'monthlyFee'
    | 'feePeriod'
    | 'feePlans'
    | 'admissionFee'
    | 'admissionWaived'
    | 'joinedOn'
    | 'profileId'
  >
>;

@Injectable()
export class MembersRepository {
  /** Every member of the club, by name (legacy order('name')). */
  listByClub(db: DbOrTx, clubId: string): Promise<MemberRow[]> {
    return db
      .select()
      .from(clubMembers)
      .where(eq(clubMembers.clubId, clubId))
      .orderBy(asc(clubMembers.name), asc(clubMembers.id));
  }

  async findById(db: DbOrTx, id: string): Promise<MemberRow | undefined> {
    const [row] = await db
      .select()
      .from(clubMembers)
      .where(eq(clubMembers.id, id))
      .limit(1);
    return row;
  }

  async findInClub(
    db: DbOrTx,
    clubId: string,
    id: string,
  ): Promise<MemberRow | undefined> {
    const [row] = await db
      .select()
      .from(clubMembers)
      .where(and(eq(clubMembers.id, id), eq(clubMembers.clubId, clubId)))
      .limit(1);
    return row;
  }

  /** The person's row in the club, whatever its status. */
  async findByProfile(
    db: DbOrTx,
    clubId: string,
    profileId: string,
  ): Promise<MemberRow | undefined> {
    const [row] = await db
      .select()
      .from(clubMembers)
      .where(
        and(
          eq(clubMembers.clubId, clubId),
          eq(clubMembers.profileId, profileId),
        ),
      )
      .limit(1);
    return row;
  }

  /** A row without a sign-in that has exactly this phone (legacy join_club). */
  async findUnlinkedByPhone(
    db: DbOrTx,
    clubId: string,
    phone: string,
  ): Promise<MemberRow | undefined> {
    const [row] = await db
      .select()
      .from(clubMembers)
      .where(
        and(
          eq(clubMembers.clubId, clubId),
          isNull(clubMembers.profileId),
          eq(clubMembers.phone, phone),
        ),
      )
      .limit(1);
    return row;
  }

  async countActive(db: DbOrTx, clubId: string): Promise<number> {
    const [row] = await db
      .select({ n: count() })
      .from(clubMembers)
      .where(
        and(eq(clubMembers.clubId, clubId), eq(clubMembers.status, 'active')),
      );
    return row?.n ?? 0;
  }

  /**
   * Holds new members of this club back until the transaction ends, so two
   * at once can't both pass the plan's member limit.
   */
  async lockNewMembers(db: DbOrTx, clubId: string): Promise<void> {
    await db.execute(
      sql`select pg_advisory_xact_lock(hashtextextended(${`club-members:${clubId}`}, 0))`,
    );
  }

  /** Inserts the row; undefined when a row with its id already exists. */
  async insert(db: DbOrTx, values: NewMember): Promise<MemberRow | undefined> {
    const [row] = await db
      .insert(clubMembers)
      .values(values)
      .onConflictDoNothing({ target: clubMembers.id })
      .returning();
    return row;
  }

  async update(
    db: DbOrTx,
    id: string,
    set: MemberChanges,
  ): Promise<MemberRow | undefined> {
    const [row] = await db
      .update(clubMembers)
      .set({ ...set, updatedAt: new Date() })
      .where(eq(clubMembers.id, id))
      .returning();
    return row;
  }

  async delete(db: DbOrTx, id: string): Promise<void> {
    await db.delete(clubMembers).where(eq(clubMembers.id, id));
  }

  /** Every club's members, newest first (the admin panel's Members page). */
  async adminList(
    db: DbOrTx,
    limit: number,
    cursor: string | undefined,
  ): Promise<(AdminMemberView & { cursorAt: string })[]> {
    return db
      .select({
        id: clubMembers.id,
        clubId: clubMembers.clubId,
        profileId: clubMembers.profileId,
        name: clubMembers.name,
        phone: clubMembers.phone,
        role: clubMembers.role,
        status: clubMembers.status,
        monthlyFee: clubMembers.monthlyFee,
        joinedOn: clubMembers.joinedOn,
        createdAt: clubMembers.createdAt,
        updatedAt: clubMembers.updatedAt,
        feePeriod: clubMembers.feePeriod,
        feePlans: clubMembers.feePlans,
        admissionFee: clubMembers.admissionFee,
        admissionWaived: clubMembers.admissionWaived,
        clubName: clubs.name,
        cursorAt: cursorAt(clubMembers.createdAt),
      })
      .from(clubMembers)
      .innerJoin(clubs, eq(clubs.id, clubMembers.clubId))
      .where(olderThan(clubMembers.createdAt, clubMembers.id, cursor))
      .orderBy(desc(clubMembers.createdAt), desc(clubMembers.id))
      .limit(limit + 1);
  }
}
