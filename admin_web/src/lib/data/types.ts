/** What the panel works with. Field names follow the Supabase columns, in camelCase. */

export type PlanId = "free" | "pro";
export type ClubStatus = "active" | "suspended";

export interface Club {
  id: string;
  name: string;
  city: string;
  plan: PlanId;
  status: ClubStatus;
  trialEndsAt: string | null;
  planExpiresAt: string | null;
  createdAt: string;
  ownerName: string;
  ownerEmail: string;
  ownerPhone: string;
  inviteCode: string;
  members: number;
  matches: number;
  matchesThisMonth: number;
  tournaments: number;
  moneyIn: number;
  moneyOut: number;
  lastActivity: string;
  pendingPayments: number;
  notes: string;
}

/** Pro (paid, not expired), Trial, Free or Expired: what the club actually has today. */
export type ClubAccess = "PRO" | "TRIAL" | "FREE" | "EXPIRED";

export interface Member {
  id: string;
  clubId: string;
  clubName: string;
  name: string;
  phone: string;
  role: "owner" | "admin" | "treasurer" | "scorer" | "member" | "supporter";
  status: "active" | "inactive";
  monthlyFee: number;
  joinedOn: string;
  hasAccount: boolean;
  /** Their sign-in (auth user id) when they joined the app. */
  userId: string | null;
  email: string;
}

/** One club an account is in (from its roster row). */
export interface UserClub {
  memberId: string;
  clubId: string;
  clubName: string;
  city: string;
  role: Member["role"];
  status: Member["status"];
  clubStatus: ClubStatus;
  joinedOn: string;
  /** They made the club in the app. */
  createdIt: boolean;
}

/** An account that signed up to the app (auth.users), with its clubs. */
export interface AppUser {
  id: string;
  name: string;
  email: string;
  phone: string;
  /** How they sign in: email, google, phone… */
  providers: string[];
  createdAt: string;
  lastSignInAt: string | null;
  /** Devices signed in right now. */
  devices: number;
  isAdmin: boolean;
  clubs: UserClub[];
}

/** A device someone is signed in on, from the app's sign-in security. */
export interface UserSession {
  id: string;
  deviceName: string;
  platform: string;
  os: string;
  appVersion: string;
  /** How they signed in: email code, Google, … */
  method: string;
  ip: string;
  /** "Lahore, PK" when the address could be placed. */
  place: string;
  createdAt: string;
  lastSeenAt: string | null;
  isNewDevice: boolean;
  /** They confirmed a new device was theirs. */
  reviewed: boolean;
}

export interface SignInEvent {
  kind: "signed_in" | "signed_out" | "signed_out_remote" | "not_me" | "code_sent" | "wrong_code" | (string & {});
  at: string;
  deviceName: string;
  platform: string;
  method: string;
  ip: string;
  place: string;
  isNewDevice: boolean;
  times: number;
  /** Who ended it, for a sign-out from elsewhere ("admin" when it was the panel). */
  byDevice: string;
}

export interface UserDevices {
  sessions: UserSession[];
  history: SignInEvent[];
}

export interface Match {
  id: string;
  clubId: string;
  clubName: string;
  tournament: string | null;
  teamA: string;
  teamB: string;
  format: string;
  overs: number;
  ballType: string;
  venue: string;
  startsAt: string;
  status: "upcoming" | "live" | "completed";
  scoreA: string;
  scoreB: string;
  result: string;
  isPublic: boolean;
  streaming: boolean;
  viewers: number;
  publicCode: string | null;
  kind: "match" | "practice";
}

/** The app's tournament formats (fixtures are drawn in the app to match). */
export type TournamentFormat = "league" | "double_league" | "groups_knockout" | "knockout" | "double_knockout" | "ipl" | "super" | "custom";

/** The names the app shows for each format. */
export const TOURNAMENT_FORMAT: Record<TournamentFormat, string> = {
  league: "League",
  double_league: "Double league",
  groups_knockout: "Groups + knockout",
  knockout: "Single knockout",
  double_knockout: "Double knockout",
  ipl: "IPL style",
  super: "Super league",
  custom: "Custom",
};

export interface Tournament {
  id: string;
  clubId: string;
  clubName: string;
  name: string;
  format: TournamentFormat;
  overs: number;
  teams: number;
  matchesPlayed: number;
  matchesTotal: number;
  startDate: string;
  entryFee: number;
  isPublic: boolean;
  organiserName: string;
  ballType: string;
}

export interface Payment {
  id: string;
  clubId: string;
  clubName: string;
  period: "month" | "year";
  amount: number;
  method: string;
  payerName: string;
  payerNumber: string;
  status: "pending" | "approved" | "rejected";
  rejectReason: string;
  proUntil: string | null;
  createdAt: string;
  decidedAt: string | null;
  receiptPath: string;
  /** Before the code: the plan price. */
  listPrice: number;
  discount: number;
  /** The promo or invite code used, or "". */
  code: string;
  /** The club whose invite code was used. */
  referrerName: string;
  /** Things to look at before approving (same payer number as another club, ...). */
  reviewNotes: string[];
}

/** A promo code made in the panel. */
export interface PromoCode {
  id: string;
  code: string;
  kind: "percent" | "amount" | "days";
  value: number;
  appliesTo: "month" | "year" | "both";
  firstPaymentOnly: boolean;
  maxUses: number | null;
  expiresAt: string | null;
  active: boolean;
  note: string;
  createdAt: string;
  /** Approved payments and free-days uses. */
  used: number;
  pending: number;
  /** PKR taken off approved payments. */
  given: number;
}

/** A club that paid with another club's invite code. */
export interface Referral {
  id: string;
  referrerId: string;
  referrerName: string;
  referredId: string;
  referredName: string;
  status: "pending" | "approved" | "rejected" | "rewarded";
  discount: number;
  rewardDays: number | null;
  at: string;
}

/** Platform-wide live switches (app_settings). */
export interface LiveSwitches {
  /** Live video on club websites and in the app's website row. Off saves the relay's upload per viewer. */
  websiteVideo: boolean;
}

export interface ReferralSettings {
  on: boolean;
  rewardDays: number;
  discountPct: number;
  /** Rewards a club can earn in a year. */
  maxPerYear: number;
}

export interface Plan {
  id: PlanId;
  name: string;
  priceMonth: number;
  priceYear: number;
  trialDays: number;
  /** Days Pro keeps working after it ends (Pro only). */
  graceDays: number;
  maxMembers: number | null;
  maxMatchesMonth: number | null;
  maxActiveTournaments: number | null;
  maxTournamentTeams: number | null;
  exports: boolean;
  fundGoals: boolean;
  autoReminders: boolean;
  liveStream: boolean;
  playerStats: boolean;
  brackets: boolean;
  clubs: number;
}

export interface DashboardDay {
  day: string;
  newClubs: number;
  matches: number;
  revenue: number;
  activeClubs: number;
}

export interface Dashboard {
  generatedAt: string;
  clubs: { total: number; pro: number; trial: number; free: number; suspended: number };
  current: { newClubs: number; matches: number; revenue: number; activeClubs: number; liveViewers: number };
  previous: { newClubs: number; matches: number; revenue: number; activeClubs: number; liveViewers: number };
  mrr: number;
  /** supportToAnswer: support tickets open, or with a reply nobody has read yet. */
  queues: { paymentsToCheck: number; trialsEndingSoon: number; proExpiringSoon: number; liveNow: number; supportToAnswer: number };
  daily: DashboardDay[];
  topCities: { label: string; value: number }[];
}

export interface Page<T> {
  items: T[];
  total: number;
}

export interface ClubDetail {
  club: Club;
  members: Member[];
  matches: Match[];
  payments: Payment[];
  tournaments: Tournament[];
  billing: BillingEvent[];
  teams: Team[];
}

export interface Player {
  id: string;
  clubId: string;
  clubName: string;
  name: string;
  role: "" | "batter" | "bowler" | "allrounder" | "keeper";
  team: string | null;
  teamId: string | null;
  phone: string;
  status: "active" | "inactive" | "merged";
  createdAt: string;
}

export interface Team {
  id: string;
  clubId: string;
  clubName: string;
  name: string;
  shortName: string;
  color: string;
  isOwn: boolean;
  players: number;
  createdAt: string;
}

export interface BillingEvent {
  id: string;
  clubId: string;
  clubName: string;
  kind: string;
  amount: number;
  note: string;
  at: string;
}

export interface Transaction {
  id: string;
  clubId: string;
  clubName: string;
  direction: "in" | "out";
  amount: number;
  date: string;
  category: string;
  partyName: string;
  method: string;
  note: string;
  status: "active" | "void";
  voidReason: string;
  createdAt: string;
}

export interface FundGoal {
  id: string;
  clubId: string;
  clubName: string;
  title: string;
  target: number;
  raised: number;
  deadline: string | null;
}

export interface Announcement {
  id: string;
  title: string;
  body: string;
  /** news: a feature or tip; offer: a deal, with a button and maybe a code. */
  kind: "news" | "offer";
  /** Clubs on a Pro trial count as "trial", not "pro". */
  audience: "all" | "free" | "trial" | "pro";
  /** Only the club owner, admins and treasurer (the people who pay). */
  ownersOnly: boolean;
  /** The alert's button: Get Pro, Invite clubs, a web page, or none. */
  action: "" | "pro" | "invite" | "url";
  url: string;
  promoCode: string;
  published: boolean;
  createdAt: string;
  /** People it reached when published; null until then. */
  sentCount: number | null;
  sentAt: string | null;
}

export interface SiteSettings {
  apkUrl: string;
  playUrl: string;
  appVersion: string;
  apkSize: string;
  updatedAt: string | null;
}

/** Where a service's keys come from: this panel's Integrations page, the server's .env, or nowhere. */
export type IntegrationSource = "panel" | "server" | "none";
export type IntegrationKind = "email" | "push" | "facebook";

/**
 * The owner's keys for the outside services (Integrations page). Secrets are
 * never sent back: only whether one is saved.
 */
export interface Integrations {
  email: {
    source: IntegrationSource;
    host: string;
    port: number;
    secure: boolean;
    user: string;
    from: string;
    passwordSet: boolean;
    updatedAt: string | null;
  };
  push: { source: IntegrationSource; projectId: string; clientEmail: string; updatedAt: string | null };
  /** `redirectUrl` goes in the Meta app's Valid OAuth Redirect URIs. */
  facebook: { source: IntegrationSource; appId: string; secretSet: boolean; redirectUrl: string; updatedAt: string | null };
}

/** The SMTP server. A left-out password keeps the saved one (same server and user only). */
export interface EmailSettingsInput {
  host: string;
  port: number;
  secure: boolean;
  user: string;
  password?: string;
  from: string;
}

/** A test button's answer: it works, or the service's reason. */
export interface CheckResult {
  ok: boolean;
  error?: string;
}

export interface PayMethod {
  kind: string;
  title: string;
  accountName: string;
  accountNumber: string;
}

export interface PayInfo {
  methods: PayMethod[];
  note: string;
  whatsapp: string;
}

export interface Stream {
  id: string;
  clubId: string;
  clubName: string;
  matchId: string;
  title: string;
  subtitle: string;
  state: "waiting" | "live" | "reconnecting" | "ended";
  destination: string | null;
  destinationKind: string | null;
  device: string;
  battery: number | null;
  cameraSeenAt: string | null;
  relayState: string;
  liveSince: string | null;
  stopRequested: boolean;
  createdAt: string;
  endedAt: string | null;
  /** From Facebook while on air: watching now, and the most at once. */
  viewers: number | null;
  peak: number | null;
}

export type AdminRole = "owner" | "billing" | "support";

export interface Admin {
  userId: string;
  email: string;
  name: string;
  role: AdminRole;
  createdAt: string;
  lastSignInAt: string | null;
}

export interface AdminAction {
  id: string;
  at: string;
  actor: string;
  action: string;
  targetType: string;
  targetId: string;
  targetName: string;
  summary: string;
}

// -------------------------------------------------------------- support
/** Help and support tickets: from the app (More → Help and support) or the website's Contact us form. */
export type TicketStatus = "open" | "in_progress" | "waiting_on_user" | "resolved" | "closed";
export type TicketPriority = "low" | "normal" | "high" | "urgent";
export type TicketCategory = "general" | "account" | "billing" | "scoring" | "live" | "bug" | "other";
export type TicketSource = "app" | "website";

/** One row of admin_support_tickets(). */
export interface SupportTicket {
  id: string;
  number: number;
  subject: string;
  category: TicketCategory;
  status: TicketStatus;
  priority: TicketPriority;
  source: TicketSource;
  name: string;
  email: string;
  phone: string;
  userId: string | null;
  clubId: string | null;
  clubName: string;
  createdAt: string;
  updatedAt: string;
  lastMessageAt: string;
  /** Who wrote last. */
  lastFrom: "user" | "admin";
  /** Their messages no admin has opened yet. */
  adminUnread: number;
  messages: number;
  files: number;
  /** The start of the last message. */
  preview: string;
}

/** A file on a message, in the private support-files bucket. */
export interface SupportFile {
  path: string;
  name: string;
  size: number;
  type: string;
}

export interface SupportMessage {
  id: string;
  fromAdmin: boolean;
  /** event: a change of state; its body is the new status. */
  kind: "message" | "event";
  body: string;
  files: SupportFile[];
  at: string;
  author: string;
}

/** admin_support_thread(id): the ticket and its whole conversation. */
export interface SupportThread {
  id: string;
  number: number;
  subject: string;
  category: TicketCategory;
  status: TicketStatus;
  priority: TicketPriority;
  source: TicketSource;
  name: string;
  email: string;
  phone: string;
  clubId: string | null;
  clubName: string;
  userId: string | null;
  /** The ticket's folder in support-files: t/<fileKey>/… */
  fileKey: string;
  createdAt: string;
  updatedAt: string;
  lastMessageAt: string;
  resolvedAt: string | null;
  closedAt: string | null;
  messages: SupportMessage[];
}

// ------------------------------------------------------- marketing site
/** admin_site_report(days): admin → Marketing site (the same report as Vibe's). */
export interface MarketingTotals {
  visitors: number;
  visits: number;
  pageViews: number;
  engagedVisits: number;
  /** Visits that pressed a Download or Google Play button. */
  clickedVisits: number;
  clicks: number;
  /** Visits where the APK download started or Google Play opened. */
  downloadedVisits: number;
  downloads: number;
  medianSeconds: number;
  /** Every new club in the app in the period, from the site or not. */
  newClubs: number;
}
export interface MarketingNamed {
  name: string;
  visitors: number;
}
export type VisitOutcome = "downloaded" | "clicked" | "reading" | "left";
export interface MarketingReport {
  days: number;
  generatedAt: string;
  totals: MarketingTotals;
  previous: MarketingTotals;
  daily: { day: string; visitors: number; visits: number; clicked: number; downloaded: number }[];
  sources: { source: string; medium: string; visitors: number; visits: number; clicked: number; downloaded: number }[];
  campaigns: { campaign: string; source: string; medium: string; visitors: number; visits: number; clicked: number; downloaded: number }[];
  pages: { path: string; visits: number; clicked: number; downloaded: number }[];
  buttons: { button: string; target: string | null; clicks: number; downloaded: number }[];
  countries: { country: string; visitors: number; regions: MarketingNamed[] }[];
  cities: { city: string; country: string | null; visitors: number }[];
  devices: { device: MarketingNamed[]; os: MarketingNamed[]; browser: MarketingNamed[]; lang: MarketingNamed[]; site: MarketingNamed[] };
  live: {
    now: number;
    recent: {
      at: string;
      country: string | null;
      region: string | null;
      city: string | null;
      source: string;
      path: string;
      did: VisitOutcome;
      button: string | null;
    }[];
  };
}
export interface MarketingVisit {
  at: string;
  startedAt: string;
  country: string | null;
  region: string | null;
  city: string | null;
  source: string;
  medium: string;
  campaign: string | null;
  path: string;
  device: string;
  os: string;
  browser: string;
  lang: string | null;
  pages: number;
  seconds: number;
  did: VisitOutcome;
  button: string | null;
}
export interface MarketingVisitsPage {
  items: MarketingVisit[];
  total: number;
  page: number;
  pageSize: number;
  counts: Record<"all" | VisitOutcome, number>;
  sources: string[];
}
export interface MarketingVisitsQuery {
  days: number;
  page: number;
  pageSize: number;
  did?: VisitOutcome;
  source?: string;
  q?: string;
}
