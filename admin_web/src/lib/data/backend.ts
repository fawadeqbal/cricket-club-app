import type {
  Admin,
  AdminAction,
  AdminRole,
  AppUser,
  Announcement,
  BillingEvent,
  Club,
  ClubDetail,
  CheckResult,
  Dashboard,
  EmailSettingsInput,
  FundGoal,
  IntegrationKind,
  Integrations,
  MarketingReport,
  MarketingVisitsPage,
  MarketingVisitsQuery,
  Match,
  Member,
  Payment,
  PayInfo,
  Plan,
  PromoCode,
  Referral,
  ReferralSettings,
  LiveSwitches,
  Player,
  SiteSettings,
  Stream,
  SupportThread,
  SupportTicket,
  Team,
  TicketPriority,
  TicketStatus,
  Tournament,
  Transaction,
  UserDevices,
} from "./types";

export type MemberInput = Pick<Member, "clubId" | "name" | "phone" | "role" | "status" | "monthlyFee"> & { id?: string };
export type PlayerInput = Pick<Player, "clubId" | "name" | "role" | "teamId" | "phone" | "status"> & { id?: string };
export type TeamInput = Pick<Team, "clubId" | "name" | "shortName" | "color" | "isOwn"> & { id?: string };
export type MatchInput = Pick<
  Match,
  "clubId" | "teamA" | "teamB" | "format" | "overs" | "ballType" | "venue" | "startsAt" | "status" | "result" | "isPublic" | "kind"
> & { id?: string };
export type TournamentInput = Pick<
  Tournament,
  "clubId" | "name" | "format" | "overs" | "ballType" | "startDate" | "entryFee" | "isPublic" | "organiserName"
> & { id?: string };
export type PromoInput = Pick<PromoCode, "code" | "kind" | "value" | "appliesTo" | "firstPaymentOnly" | "maxUses" | "expiresAt" | "active" | "note"> & {
  id?: string;
};
export type AnnouncementInput = Pick<Announcement, "title" | "body" | "kind" | "audience" | "ownersOnly" | "action" | "url" | "promoCode" | "published"> & {
  id?: string;
};

/** The Integrations page: email, push and Facebook keys, kept (sealed) by the API. */
export interface IntegrationsBackend {
  get(): Promise<Integrations>;
  saveEmail(x: EmailSettingsInput): Promise<Integrations>;
  /** The Firebase service account key file's text. */
  savePush(serviceAccount: string): Promise<Integrations>;
  /** A left-out secret keeps the saved one (same app only). */
  saveFacebook(x: { appId: string; appSecret?: string }): Promise<Integrations>;
  /** Forgets this page's keys: the server's .env settings apply again. */
  remove(kind: IntegrationKind): Promise<Integrations>;
  /** Email: one test message (to the signed-in owner unless `to`); push: a Google sign-in; Facebook: the app's token. */
  test(kind: IntegrationKind, to?: string): Promise<CheckResult>;
}

/**
 * Everything the panel reads and writes. Three implementations: Supabase (the
 * real data, through RLS and the admin_* functions), the NestJS API (backend/,
 * the same data after the move) and sample data in memory.
 */
export interface Backend {
  demo: boolean;
  dashboard(days: number): Promise<Dashboard>;
  /** admin → Marketing site: visits to the website and what they did. */
  siteReport(days: number): Promise<MarketingReport>;
  siteVisits(q: MarketingVisitsQuery): Promise<MarketingVisitsPage>;
  clubs(): Promise<Club[]>;
  club(id: string): Promise<ClubDetail>;
  updateClub(id: string, patch: { name: string; city: string }): Promise<void>;
  setNotes(id: string, notes: string): Promise<void>;
  setPlan(id: string, plan: "free" | "pro", expires: string | null, note: string): Promise<void>;
  extendTrial(id: string, days: number): Promise<void>;
  setStatus(id: string, status: "active" | "suspended", reason: string): Promise<void>;
  recordPayment(id: string, amount: number, note: string): Promise<void>;
  deleteClub(id: string): Promise<void>;

  /** Every account that signed up to the app, with its clubs. */
  users(): Promise<AppUser[]>;
  members(): Promise<Member[]>;
  saveMember(m: MemberInput): Promise<void>;
  deleteMember(id: string): Promise<void>;
  /** The devices a person is signed in on and their sign-in history; null while the database doesn't have them yet. */
  userDevices(userId: string): Promise<UserDevices | null>;
  /** Signs a person out of one device, or of every device without `sessionId`. Returns how many. */
  signOutDevices(userId: string, name: string, sessionId?: string): Promise<number>;
  players(): Promise<Player[]>;
  savePlayer(p: PlayerInput): Promise<void>;
  deletePlayer(id: string): Promise<void>;
  teams(): Promise<Team[]>;
  saveTeam(t: TeamInput): Promise<void>;
  deleteTeam(id: string): Promise<void>;

  matches(): Promise<Match[]>;
  saveMatch(m: MatchInput): Promise<void>;
  deleteMatch(id: string): Promise<void>;
  tournaments(): Promise<Tournament[]>;
  saveTournament(t: TournamentInput): Promise<void>;
  deleteTournament(id: string): Promise<void>;
  streams(): Promise<Stream[]>;
  stopStream(id: string): Promise<void>;

  payments(): Promise<Payment[]>;
  decidePayment(id: string, approve: boolean, reason: string): Promise<void>;
  /** A link to a payment's receipt photo, or null without one. */
  receiptUrl(p: Pick<Payment, "id" | "receiptPath">): Promise<string | null>;
  billing(): Promise<BillingEvent[]>;
  plans(): Promise<Plan[]>;
  savePlan(p: Plan): Promise<void>;
  payInfo(): Promise<PayInfo>;
  savePayInfo(p: PayInfo): Promise<void>;
  promoCodes(): Promise<PromoCode[]>;
  savePromo(p: PromoInput): Promise<void>;
  deletePromo(id: string): Promise<void>;
  referrals(): Promise<Referral[]>;
  referralSettings(): Promise<ReferralSettings>;
  saveReferralSettings(r: ReferralSettings): Promise<void>;
  liveSwitches(): Promise<LiveSwitches>;
  saveLiveSwitches(v: LiveSwitches): Promise<void>;
  transactions(): Promise<Transaction[]>;
  voidTransaction(id: string, reason: string): Promise<void>;
  fundGoals(): Promise<FundGoal[]>;

  announcements(): Promise<Announcement[]>;
  saveAnnouncement(a: AnnouncementInput): Promise<void>;
  deleteAnnouncement(id: string): Promise<void>;
  /** How many people an announcement would reach. */
  announcementReach(audience: Announcement["audience"], ownersOnly: boolean): Promise<number>;
  /** Sends it to the signed-in admin only, marked [Test]. */
  testAnnouncement(a: AnnouncementInput): Promise<void>;
  siteSettings(): Promise<SiteSettings>;
  saveSiteSettings(s: Omit<SiteSettings, "updatedAt">): Promise<void>;

  /** Help and support: every ticket, newest activity first. */
  supportTickets(): Promise<SupportTicket[]>;
  /** One ticket with its conversation; opening it marks their messages read. */
  supportThread(id: string): Promise<SupportThread>;
  /**
   * Answer a ticket. Without `status` an open or in-progress ticket moves to
   * waiting on user; with it, it moves there (reply and resolve). Refused on a closed ticket.
   */
  supportReply(id: string, body: string, files: { path: string; name: string }[], status?: TicketStatus | null): Promise<SupportThread>;
  supportSet(id: string, patch: { status?: TicketStatus; priority?: TicketPriority }): Promise<SupportThread>;
  /** Puts a file in the ticket's folder, ready to send with a reply. */
  supportUpload(ticket: Pick<SupportThread, "id" | "fileKey">, file: File): Promise<{ path: string; name: string }>;
  /** A short-lived link to a ticket's file. */
  supportFileUrl(path: string): Promise<string | null>;

  /**
   * The owner's keys for email, push notifications and the Facebook app. Only
   * the NestJS API keeps them: null on Supabase, where they live in its dashboard.
   */
  integrations: IntegrationsBackend | null;

  team(): Promise<Admin[]>;
  addAdmin(email: string, role: AdminRole): Promise<void>;
  removeAdmin(userId: string): Promise<void>;
  auditLog(): Promise<AdminAction[]>;
  log(action: string, target: { type: string; id: string; name: string }, summary: string): Promise<void>;
}
