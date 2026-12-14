/**
 * Roles and what each may do. This replaces the database's row-level security
 * (supabase/migrations: has_club_role, is_club_member, is_platform_admin):
 * every rule there is one permission here, checked by AccessGuard.
 */

export const CLUB_ROLES = [
  'owner',
  'admin',
  'treasurer',
  'scorer',
  'member',
  'supporter',
] as const;
export type ClubRole = (typeof CLUB_ROLES)[number];

export const PLATFORM_ROLES = ['owner', 'billing', 'support'] as const;
export type PlatformRole = (typeof PLATFORM_ROLES)[number];

/** What a member of a club may do in that club. */
export const ClubPermission = {
  /** See the club and its data: every active member (legacy is_club_member). */
  View: 'club:view',
  /** Change the club's own settings: owner. */
  Update: 'club:update',
  /** Add and edit members: owner, admin, treasurer. */
  MembersManage: 'members:manage',
  /** Remove members: owner. */
  MembersRemove: 'members:remove',
  /** Ledger, supporters, fund goals, custom categories: owner, admin, treasurer. */
  MoneyManage: 'money:manage',
  /** Fee plans and dues: owner, treasurer. */
  FeesManage: 'fees:manage',
  /** The club's audit log: owner, admin, treasurer. */
  AuditView: 'audit:view',
  /** Teams and players: owner, admin, treasurer, scorer. */
  SquadManage: 'squad:manage',
  /** Delete teams and players: owner, admin. */
  SquadDelete: 'squad:delete',
  /** Create, edit and score matches (ball events): owner, admin, scorer. */
  MatchesScore: 'matches:score',
  /** Delete matches: owner, admin. */
  MatchesDelete: 'matches:delete',
  /** Answer availability for any member (everyone answers for themselves): owner, admin. */
  AvailabilityManage: 'availability:manage',
  /** Tournaments and their teams: owner, admin. */
  TournamentsManage: 'tournaments:manage',
  /** Fixtures and results: owner, admin, scorer. */
  FixturesManage: 'fixtures:manage',
  /** Cameras, stream destinations, the club's always-on camera: owner, admin, scorer. */
  LiveManage: 'live:manage',
  /** Club logo: owner, admin, treasurer, scorer. */
  LogoManage: 'logo:manage',
  /** Store subscriptions: owner. */
  SubscriptionsView: 'subscriptions:view',
  /** Pro payments and receipts, promo codes, referrals: owner, admin, treasurer. */
  PaymentsManage: 'payments:manage',
} as const;
export type ClubPermission =
  (typeof ClubPermission)[keyof typeof ClubPermission];

const P = ClubPermission;
const MANAGERS = [
  P.View,
  P.MembersManage,
  P.MoneyManage,
  P.AuditView,
  P.SquadManage,
  P.LogoManage,
  P.PaymentsManage,
];

export const CLUB_ROLE_PERMISSIONS: Record<
  ClubRole,
  ReadonlySet<ClubPermission>
> = {
  owner: new Set(Object.values(P)),
  admin: new Set([
    ...MANAGERS,
    P.SquadDelete,
    P.MatchesScore,
    P.MatchesDelete,
    P.AvailabilityManage,
    P.TournamentsManage,
    P.FixturesManage,
    P.LiveManage,
  ]),
  treasurer: new Set([...MANAGERS, P.FeesManage]),
  scorer: new Set([
    P.View,
    P.SquadManage,
    P.MatchesScore,
    P.FixturesManage,
    P.LiveManage,
    P.LogoManage,
  ]),
  member: new Set([P.View]),
  supporter: new Set([P.View]),
};

/** Permissions that only read: still allowed while a club is suspended. */
export const CLUB_READ_PERMISSIONS: ReadonlySet<ClubPermission> = new Set([
  P.View,
  P.AuditView,
  P.SubscriptionsView,
]);

/** What a platform admin (the people who run the service) may do across all clubs. */
export const PlatformPermission = {
  /** Every admin: dashboards, lists of every club's data, audit, analytics. */
  View: 'platform:view',
  /** Change any club's data, suspend clubs, notes: owner, support. */
  ClubsManage: 'platform:clubs:manage',
  /** Delete a club: owner. */
  ClubsDelete: 'platform:clubs:delete',
  /** Club plans, trials, payments to check, promo codes, billing events: owner, billing. */
  BillingManage: 'platform:billing:manage',
  /** The plan catalogue and prices: owner. */
  PlansManage: 'platform:plans:manage',
  /** App settings (download link, payment accounts, site config): owner, support. */
  SettingsManage: 'platform:settings:manage',
  /** Add and remove admins: owner. */
  AdminsManage: 'platform:admins:manage',
  /** Announcements: owner, support. */
  AnnouncementsManage: 'platform:announcements:manage',
  /** People's sign-ins and devices: owner, support. */
  UsersManage: 'platform:users:manage',
  /** Stop streams, manage cameras: owner, support. */
  StreamsManage: 'platform:streams:manage',
  /** Answer support tickets: owner, support. */
  SupportManage: 'platform:support:manage',
  /** Keys of outside services (email, push, Facebook) on the Integrations page: owner. */
  IntegrationsManage: 'platform:integrations:manage',
} as const;
export type PlatformPermission =
  (typeof PlatformPermission)[keyof typeof PlatformPermission];

const Q = PlatformPermission;
export const PLATFORM_ROLE_PERMISSIONS: Record<
  PlatformRole,
  ReadonlySet<PlatformPermission>
> = {
  owner: new Set(Object.values(Q)),
  billing: new Set([Q.View, Q.BillingManage]),
  support: new Set([
    Q.View,
    Q.ClubsManage,
    Q.SettingsManage,
    Q.AnnouncementsManage,
    Q.UsersManage,
    Q.StreamsManage,
    Q.SupportManage,
  ]),
};

export const clubRoleCan = (
  role: ClubRole,
  permission: ClubPermission,
): boolean => CLUB_ROLE_PERMISSIONS[role]?.has(permission) ?? false;

export const platformRoleCan = (
  role: PlatformRole | null | undefined,
  permission: PlatformPermission,
): boolean =>
  !!role && (PLATFORM_ROLE_PERMISSIONS[role]?.has(permission) ?? false);
