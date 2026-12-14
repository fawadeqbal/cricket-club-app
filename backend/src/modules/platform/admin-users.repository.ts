import { Injectable } from '@nestjs/common';
import { desc, eq, sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';
import { profiles, users } from '../../database/schema/index.js';
import type { Keyset } from './paging.js';

/** One club a person is in, from their roster row (legacy admin_users().clubs). */
export interface UserClubView {
  memberId: string;
  clubId: string;
  clubName: string;
  city: string;
  role: string;
  status: string;
  clubStatus: string;
  joinedOn: string;
  /** They made the club in the app. */
  createdIt: boolean;
}

const u = users;

/** Every account (auth.users), read for the admin panel's Users page. */
@Injectable()
export class AdminUsersRepository {
  /** Newest account first (legacy admin_users: order by created_at desc). */
  list(db: DbOrTx, limit: number, after?: Keyset) {
    return db
      .select({
        id: u.id,
        email: sql<string>`coalesce(${u.email}::text, '')`,
        phone: sql<string>`coalesce(nullif(${profiles.phone}, ''), ${u.phone}::text, '')`,
        name: sql<string>`coalesce(
          nullif(${profiles.name}, ''),
          nullif(${u.rawUserMetaData} ->> 'name', ''),
          nullif(${u.rawUserMetaData} ->> 'full_name', ''),
          (select cm.name from club_members cm where cm.profile_id = ${u.id} order by cm.created_at, cm.id limit 1),
          split_part(coalesce(${u.email}::text, ''), '@', 1))`,
        rawAppMetaData: u.rawAppMetaData,
        createdAt: u.createdAt,
        lastSignInAt: u.lastSignInAt,
        devices: sql<number>`(select count(*)::int from auth.sessions s where s.user_id = ${u.id} and (s.not_after is null or s.not_after > now()))`,
        isAdmin: sql<boolean>`exists (select 1 from platform_admins a where a.user_id = ${u.id})`,
        clubs: sql<UserClubView[]>`coalesce((
          select jsonb_agg(jsonb_build_object(
              'memberId', cm.id, 'clubId', c.id, 'clubName', c.name, 'city', c.city, 'role', cm.role,
              'status', cm.status, 'clubStatus', c.status, 'joinedOn', cm.joined_on,
              'createdIt', coalesce(c.created_by = ${u.id}, false))
            order by (cm.role = 'owner') desc, c.name, c.id)
          from club_members cm join clubs c on c.id = cm.club_id
          where cm.profile_id = ${u.id}), '[]'::jsonb)`,
        cursorAt: sql<string>`${u.createdAt}::text`,
      })
      .from(u)
      .leftJoin(profiles, eq(profiles.id, u.id))
      .where(
        after
          ? sql`(${u.createdAt}, ${u.id}) < (${after.at}::timestamptz, ${after.id}::uuid)`
          : undefined,
      )
      .orderBy(desc(u.createdAt), desc(u.id))
      .limit(limit);
  }
}
