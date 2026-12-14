import type {
  auditLog,
  categories,
  clubMembers,
  clubs,
  dues,
  feePlans,
  fundGoals,
  supporters,
  transactions,
} from '../../database/schema/index.js';
import type { ClubRole } from '../access/permissions.js';

/**
 * What the API answers for the clubs area. Rows come from Drizzle with
 * camelCase keys already (the same columns as the Supabase tables).
 */

export type ClubRow = typeof clubs.$inferSelect;
export type MemberRow = typeof clubMembers.$inferSelect;
export type TransactionRow = typeof transactions.$inferSelect;
export type FundGoalRow = typeof fundGoals.$inferSelect;
export type SupporterRow = typeof supporters.$inferSelect;
export type CategoryRow = typeof categories.$inferSelect;
export type FeePlanRow = typeof feePlans.$inferSelect;
export type DueRow = typeof dues.$inferSelect;
export type AuditRow = typeof auditLog.$inferSelect;

/** The caller's own member row in the club, when they have one. */
export interface MembershipView {
  memberId: string;
  role: ClubRole;
}

/**
 * A club as its members read it (legacy `select * from clubs`). `notes` are
 * the admin panel's private notes: only platform admins get them.
 */
export interface ClubView {
  id: string;
  name: string;
  city: string;
  logoUrl: string | null;
  plan: string;
  planExpiresAt: Date | null;
  trialEndsAt: Date | null;
  trialStartedAt: Date | null;
  inviteCode: string;
  referralCode: string | null;
  referredBy: string | null;
  createdBy: string | null;
  createdAt: Date;
  status: string;
  suspendedReason: string | null;
  admissionFeePkr: number;
  defaultFeePeriod: string;
  monthlyFeePkr: number;
  weeklyFeePkr: number;
  notes?: string;
  membership: MembershipView | null;
}

export function toClubView(
  row: ClubRow,
  membership: MembershipView | null,
  withNotes: boolean,
): ClubView {
  const { notes, ...rest } = row;
  return {
    ...rest,
    ...(withNotes ? { notes } : {}),
    membership,
  };
}

/** One entry of the signed-in person's club list (legacy myClubs()). */
export interface MyClubView {
  clubId: string;
  name: string;
  city: string;
  logoUrl: string | null;
  status: string;
  plan: string;
  memberId: string;
  role: string;
}

export type MemberView = MemberRow;
/** A member in the admin panel's list of every club's members. */
export type AdminMemberView = MemberRow & { clubName: string };

export type TransactionView = TransactionRow;
export type AdminTransactionView = TransactionRow & { clubName: string };

/** A fund goal with what has been raised towards it (active money in). */
export type FundGoalView = FundGoalRow & { raisedPkr: number };
export type AdminFundGoalView = FundGoalView & { clubName: string };

export type SupporterView = SupporterRow;
export type FeePlanView = FeePlanRow;
export type DueView = DueRow;

/** A ledger category: the defaults everybody has (clubId null) and the club's own. */
export type CategoryView = CategoryRow & { isDefault: boolean };

export const toCategoryView = (row: CategoryRow): CategoryView => ({
  ...row,
  isDefault: row.clubId === null,
});

/**
 * One change in the club's audit trail. `before` and `after` are the row as
 * the database stored it (snake_case keys, like the legacy to_jsonb(row)).
 */
export interface AuditEntryView {
  id: string;
  clubId: string | null;
  tableName: string;
  rowId: string | null;
  action: string;
  before: unknown;
  after: unknown;
  actor: string | null;
  at: Date;
}

export const toAuditEntryView = (row: AuditRow): AuditEntryView => ({
  ...row,
  id: row.id.toString(),
});

/** What the website's invite page shows (legacy public_invite). */
export interface PublicInviteView {
  code: string;
  club: string;
  city: string;
  logo: string | null;
  discountPct: number;
}

/** Answer of POST /clubs/join. */
export interface JoinResultView {
  clubId: string;
  memberId: string;
  /** joined: a new member row; linked: an existing row with the same phone; member: already in the club. */
  result: 'joined' | 'linked' | 'member';
}

/** Answer of a logo upload. */
export interface LogoView {
  path: string;
  url: string;
}
