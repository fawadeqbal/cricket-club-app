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
}

export interface Tournament {
  id: string;
  clubId: string;
  clubName: string;
  name: string;
  format: "league" | "groups_knockout" | "knockout";
  overs: number;
  teams: number;
  matchesPlayed: number;
  matchesTotal: number;
  startDate: string;
  entryFee: number;
  isPublic: boolean;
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
}

export interface Plan {
  id: PlanId;
  name: string;
  priceMonth: number;
  priceYear: number;
  trialDays: number;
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

export interface AuditRow {
  id: string;
  at: string;
  actor: string;
  action: string;
  target: string;
  summary: string;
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
  queues: { paymentsToCheck: number; trialsEndingSoon: number; proExpiringSoon: number; liveNow: number };
  daily: DashboardDay[];
  topCities: { label: string; value: number }[];
}

export interface Page<T> {
  items: T[];
  total: number;
}
