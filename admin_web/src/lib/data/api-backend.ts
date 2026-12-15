import { format } from "@/lib/format";

import type { ApiClient } from "./api-client";
import type { Backend } from "./backend";
import { promoSummary } from "./promo";
import type {
  Admin,
  AdminAction,
  AppUser,
  Announcement,
  BillingEvent,
  CheckResult,
  Club,
  Dashboard,
  FundGoal,
  Integrations,
  MarketingReport,
  MarketingVisitsPage,
  Match,
  Member,
  Payment,
  Plan,
  Player,
  PromoCode,
  Referral,
  SignInEvent,
  Stream,
  SupportFile,
  SupportThread,
  SupportTicket,
  Team,
  Tournament,
  Transaction,
  UserSession,
} from "./types";

/* eslint-disable @typescript-eslint/no-explicit-any -- the API's JSON is mapped to the panel's types right here */
type Row = Record<string, any>;

const s = (v: unknown) => (v == null ? "" : String(v));
const n = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);
/** A count when there is one (Facebook sends viewers only while on air). */
const num = (v: unknown) => (v == null || v === "" || Number.isNaN(Number(v)) ? null : Number(v));
const iso = (v: unknown) => (v == null ? null : String(v));

/** ARGB int (how the app stores colours) ↔ #rrggbb. */
const hex = (argb: unknown) => `#${(n(argb) & 0xffffff).toString(16).padStart(6, "0")}`;
const argb = (h: string) => 0xff000000 + parseInt(h.replace("#", "").slice(0, 6) || "157a5c", 16);
const q = (o: Record<string, string | number | boolean | null | undefined>) => {
  const p = new URLSearchParams();
  for (const [k, v] of Object.entries(o)) if (v != null && v !== "") p.set(k, String(v));
  const t = p.toString();
  return t ? `?${t}` : "";
};
const id = (v: string) => encodeURIComponent(v);

export const toClub = (r: Row): Club => ({
  id: r.id,
  name: s(r.name),
  city: s(r.city),
  plan: r.plan === "pro" ? "pro" : "free",
  status: r.status === "suspended" ? "suspended" : "active",
  trialEndsAt: iso(r.trialEndsAt),
  planExpiresAt: iso(r.planExpiresAt),
  createdAt: r.createdAt,
  ownerName: s(r.ownerName),
  ownerEmail: s(r.ownerEmail),
  ownerPhone: s(r.ownerPhone),
  inviteCode: s(r.inviteCode),
  members: n(r.members),
  matches: n(r.matches),
  matchesThisMonth: n(r.matchesThisMonth),
  tournaments: n(r.tournaments),
  moneyIn: n(r.moneyInPkr),
  moneyOut: n(r.moneyOutPkr),
  lastActivity: r.lastActivity ?? r.createdAt,
  pendingPayments: n(r.pendingPayments),
  notes: s(r.notes),
});

export const toMember = (r: Row): Member => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  name: s(r.name),
  phone: s(r.phone),
  role: r.role,
  status: r.status,
  monthlyFee: n(r.monthlyFee),
  joinedOn: s(r.joinedOn),
  hasAccount: !!r.profileId,
  userId: r.profileId ?? null,
  email: s(r.email),
});

const place = (r: Row) => [r.city, r.country].filter(Boolean).join(", ");
const toSession = (r: Row): UserSession => ({
  id: s(r.sessionId),
  deviceName: s(r.deviceName),
  platform: s(r.platform),
  os: s(r.os),
  appVersion: s(r.appVersion),
  method: s(r.method),
  ip: s(r.ip),
  place: place(r),
  createdAt: r.createdAt,
  lastSeenAt: r.lastSeenAt ?? null,
  isNewDevice: !!r.isNewDevice,
  reviewed: !!r.reviewed,
});
const toSignIn = (r: Row): SignInEvent => ({
  kind: s(r.kind),
  at: r.at,
  deviceName: s(r.deviceName),
  platform: s(r.platform),
  method: s(r.method),
  ip: s(r.ip),
  place: place(r),
  isNewDevice: !!r.isNewDevice,
  times: n(r.times) || 1,
  byDevice: s(r.byDevice),
});

/** "123/4 (18.2)" from the public card's summary side. */
const score = (side: Row | undefined) => (side?.score ? `${side.score}${side.overs ? ` (${side.overs})` : ""}` : "");
export const toMatch = (r: Row): Match => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  tournament: r.tournamentName ?? r.tournament ?? null,
  teamA: s(r.teamA),
  teamB: s(r.teamB),
  format: s(r.format),
  overs: n(r.overs),
  ballType: s(r.ballType),
  venue: s(r.venue),
  startsAt: r.startsAt,
  status: r.status,
  scoreA: score(r.summary?.a),
  scoreB: score(r.summary?.b),
  result: s(r.result),
  isPublic: !!r.isPublic,
  streaming: false,
  viewers: 0,
  publicCode: r.shortId ?? null,
  kind: r.kind === "practice" ? "practice" : "match",
});

export const toTournament = (r: Row): Tournament => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  name: s(r.name),
  format: r.format,
  overs: n(r.overs),
  teams: n(r.teamCount ?? r.teams),
  matchesPlayed: n(r.matchesPlayed),
  matchesTotal: n(r.matchesTotal),
  startDate: s(r.startDate),
  entryFee: n(r.entryFeePkr),
  isPublic: !!r.isPublic,
  organiserName: s(r.organiserName),
  ballType: s(r.ballType),
});

export const toPayment = (r: Row): Payment => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  period: r.period,
  amount: n(r.amountPkr),
  method: s(r.method),
  payerName: s(r.payerName),
  payerNumber: s(r.payerNumber),
  status: r.status,
  rejectReason: s(r.rejectReason),
  proUntil: iso(r.proUntil),
  createdAt: r.createdAt,
  decidedAt: iso(r.decidedAt),
  receiptPath: s(r.receiptPath),
  listPrice: r.listPricePkr == null ? n(r.amountPkr) : n(r.listPricePkr),
  discount: n(r.discountPkr),
  code: s(r.code),
  referrerName: s(r.referrerName),
  reviewNotes: Array.isArray(r.reviewNotes) ? r.reviewNotes.map(s) : [],
});

const toBilling = (r: Row): BillingEvent => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  kind: s(r.kind),
  amount: n(r.amountPkr),
  note: s(r.note),
  at: r.at,
});

export const toTeam = (r: Row): Team => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  name: s(r.name),
  shortName: s(r.shortName),
  color: hex(r.color),
  isOwn: !!r.isOwn,
  players: n(r.players),
  createdAt: r.createdAt,
});

const toPlan = (r: Row): Plan => ({
  id: r.id,
  name: s(r.name),
  priceMonth: n(r.priceMonthPkr),
  priceYear: n(r.priceYearPkr),
  trialDays: n(r.trialDays ?? 7),
  graceDays: n(r.graceDays ?? 3),
  maxMembers: r.maxMembers ?? null,
  maxMatchesMonth: r.maxMatchesMonth ?? null,
  maxActiveTournaments: r.maxActiveTournaments ?? null,
  maxTournamentTeams: r.maxTournamentTeams ?? null,
  exports: !!r.exports,
  fundGoals: !!r.fundGoals,
  autoReminders: !!r.autoReminders,
  liveStream: !!r.liveStream,
  playerStats: !!r.playerStats,
  brackets: !!r.brackets,
  clubs: n(r.clubs),
});

const toTicket = (r: Row): SupportTicket => ({
  id: r.id,
  number: n(r.number),
  subject: s(r.subject),
  category: r.category ?? "general",
  status: r.status ?? "open",
  priority: r.priority ?? "normal",
  source: r.source === "website" ? "website" : "app",
  name: s(r.name),
  email: s(r.email),
  phone: s(r.phone),
  userId: r.userId ?? null,
  clubId: r.clubId ?? null,
  clubName: s(r.clubName),
  createdAt: r.createdAt,
  updatedAt: r.updatedAt ?? r.createdAt,
  lastMessageAt: r.lastMessageAt ?? r.createdAt,
  lastFrom: r.lastFrom === "admin" ? "admin" : "user",
  adminUnread: n(r.adminUnread),
  messages: n(r.messages),
  files: n(r.files),
  preview: s(r.preview),
});

const toFile = (f: Row | string): SupportFile =>
  typeof f === "string"
    ? { path: f, name: f.split("/").pop() || "file", size: 0, type: "" }
    : { path: s(f.path), name: s(f.name) || s(f.path).split("/").pop() || "file", size: n(f.size), type: s(f.type) };
export const toThread = (r: Row): SupportThread => ({
  id: r.id,
  number: n(r.number),
  subject: s(r.subject),
  category: r.category ?? "general",
  status: r.status ?? "open",
  priority: r.priority ?? "normal",
  source: r.source === "website" ? "website" : "app",
  name: s(r.name),
  email: s(r.email),
  phone: s(r.phone),
  clubId: r.clubId ?? null,
  clubName: s(r.clubName),
  userId: r.userId ?? null,
  fileKey: s(r.fileKey),
  createdAt: r.createdAt,
  updatedAt: r.updatedAt ?? r.createdAt,
  lastMessageAt: r.lastMessageAt ?? r.createdAt,
  resolvedAt: r.resolvedAt ?? null,
  closedAt: r.closedAt ?? null,
  messages: (Array.isArray(r.messages) ? r.messages : []).map((m: Row) => ({
    id: s(m.id),
    fromAdmin: !!m.fromAdmin,
    kind: m.kind === "event" ? "event" : "message",
    body: s(m.body),
    files: (Array.isArray(m.files) ? m.files : []).map(toFile),
    at: m.at,
    author: s(m.author),
  })),
});

const toStream = (r: Row): Stream => ({
  id: r.id,
  clubId: r.clubId,
  clubName: s(r.clubName),
  matchId: s(r.matchId),
  title: s(r.title),
  subtitle: s(r.subtitle),
  state: r.state,
  destination: r.destination ?? null,
  destinationKind: r.destinationKind ?? null,
  device: s(r.camera?.device ?? r.camera?.model),
  battery: r.camera?.battery != null ? n(r.camera.battery) : null,
  cameraSeenAt: iso(r.cameraSeenAt),
  relayState: s(r.relay?.state),
  liveSince: iso(r.liveSince),
  stopRequested: !!r.stopRequested,
  createdAt: r.createdAt,
  endedAt: iso(r.endedAt),
  viewers: num(r.fans?.viewers),
  peak: num(r.fans?.peak),
});

const dashboardNumbers = (x: Row = {}) => ({
  newClubs: n(x.newClubs),
  matches: n(x.matches),
  revenue: n(x.revenuePkr),
  activeClubs: n(x.activeClubs),
  liveViewers: n(x.liveViewers),
});
export const toDashboard = (d: Row): Dashboard => ({
  generatedAt: d.generatedAt,
  clubs: { total: n(d.clubs?.total), pro: n(d.clubs?.pro), trial: n(d.clubs?.trial), free: n(d.clubs?.free), suspended: n(d.clubs?.suspended) },
  current: dashboardNumbers(d.current),
  previous: dashboardNumbers(d.previous),
  mrr: n(d.mrrPkr),
  queues: {
    paymentsToCheck: n(d.queues?.paymentsToCheck),
    trialsEndingSoon: n(d.queues?.trialsEndingSoon),
    proExpiringSoon: n(d.queues?.proExpiringSoon),
    liveNow: n(d.queues?.liveNow),
    supportToAnswer: n(d.queues?.supportToAnswer),
  },
  daily: (d.daily ?? []).map((x: Row) => ({
    day: s(x.day),
    newClubs: n(x.newClubs),
    matches: n(x.matches),
    revenue: n(x.revenuePkr),
    activeClubs: n(x.activeClubs),
  })),
  topCities: (d.topCities ?? []).map((c: Row) => ({ label: s(c.label), value: n(c.value) })),
});

/**
 * The panel on the NestJS API (backend/). The API checks every role itself
 * (`@RequirePlatform` / `@RequireClub` with a platform permission), so a refused
 * change comes back as 403 with the API's own message. Lists that the API pages
 * are read page by page up to the newest 1,000 rows, as on Supabase.
 */
export function apiBackend(api: ApiClient): Backend {
  // Names of things already listed, for the audit log when they are deleted (the API has no single-row read for some).
  const names = new Map<string, string>();
  const remember = <T extends { id: string }>(rows: T[], name: (r: T) => string) => {
    for (const r of rows) names.set(r.id, name(r));
    return rows;
  };

  const log = (action: string, t: { type: string; id: string; name: string }, summary: string) =>
    api
      .post("/admin/log", { action, targetType: t.type, targetId: t.id, targetName: t.name, summary })
      .then(() => undefined)
      .catch(() => undefined);
  const clubName = async (clubId: string) => {
    const known = names.get(clubId);
    if (known != null) return known;
    try {
      const d = await api.get<Row>(`/admin/clubs/${id(clubId)}`);
      names.set(clubId, s(d.club?.name));
      return s(d.club?.name);
    } catch {
      return "";
    }
  };

  const clubs = async () => remember((await api.all<Row>("/admin/clubs")).map(toClub), (c) => c.name);

  return {
    demo: false,
    dashboard: async (days) => toDashboard(await api.get<Row>(`/admin/dashboard${q({ days })}`)),
    // The site report and visits are the legacy functions' JSON, already camelCase.
    siteReport: (days) => api.get<MarketingReport>(`/admin/site/report${q({ days })}`),
    siteVisits: (x) =>
      api.get<MarketingVisitsPage>(`/admin/site/visits${q({ days: x.days, page: x.page, pageSize: x.pageSize, did: x.did, source: x.source, q: x.q })}`),
    clubs,
    club: async (clubId) => {
      const d = await api.get<Row>(`/admin/clubs/${id(clubId)}`);
      names.set(clubId, s(d.club?.name));
      return {
        club: toClub(d.club),
        members: (d.members ?? []).map(toMember),
        matches: (d.matches ?? []).map(toMatch),
        payments: (d.payments ?? []).map(toPayment),
        tournaments: (d.tournaments ?? []).map(toTournament),
        billing: (d.billing ?? []).map(toBilling),
        teams: (d.teams ?? []).map(toTeam),
      };
    },
    updateClub: async (clubId, patch) => {
      await api.patch(`/admin/clubs/${id(clubId)}`, { name: patch.name.trim(), city: patch.city.trim() });
      names.set(clubId, patch.name.trim());
      await log("club.update", { type: "club", id: clubId, name: patch.name }, `Name and city: ${patch.name}, ${patch.city}`);
    },
    setNotes: async (clubId, notes) => {
      await api.put(`/admin/clubs/${id(clubId)}/notes`, { notes });
      await log("club.notes", { type: "club", id: clubId, name: await clubName(clubId) }, notes.slice(0, 120));
    },
    // Plan and trial changes are logged by the API (billing events → admin actions), as the SQL did.
    setPlan: async (clubId, plan, expires, note) => {
      await api.post(`/admin/clubs/${id(clubId)}/plan`, { plan, expiresAt: expires, note });
    },
    extendTrial: async (clubId, days) => {
      await api.post(`/admin/clubs/${id(clubId)}/trial`, { days });
    },
    setStatus: async (clubId, status, reason) => {
      await api.put(`/admin/clubs/${id(clubId)}/status`, { status, reason: reason || null });
      await log(status === "suspended" ? "club.suspend" : "club.reactivate", { type: "club", id: clubId, name: await clubName(clubId) }, reason);
    },
    recordPayment: async (clubId, amount, note) => {
      await api.post("/admin/billing-events", { clubId, kind: "payment", amountPkr: amount, note });
    },
    // The panel already made the admin type DELETE; the API wants it said again.
    deleteClub: async (clubId) => {
      await api.del(`/admin/clubs/${id(clubId)}${q({ confirm: "DELETE" })}`);
    },

    users: async () =>
      (await api.all<Row>("/admin/users")).map((r): AppUser => ({
        id: r.id,
        name: s(r.name),
        email: s(r.email),
        phone: s(r.phone),
        providers: Array.isArray(r.providers) ? r.providers.map(s) : [],
        createdAt: r.createdAt,
        lastSignInAt: r.lastSignInAt ?? null,
        devices: n(r.devices),
        isAdmin: !!r.isAdmin,
        clubs: (Array.isArray(r.clubs) ? r.clubs : []).map((c: Row) => ({
          memberId: s(c.memberId),
          clubId: s(c.clubId),
          clubName: s(c.clubName),
          city: s(c.city),
          role: c.role ?? "member",
          status: c.status === "inactive" ? "inactive" : "active",
          clubStatus: c.clubStatus === "suspended" ? "suspended" : "active",
          joinedOn: s(c.joinedOn),
          createdIt: !!c.createdIt,
        })),
      })),
    members: async () => remember((await api.all<Row>("/members")).map(toMember), (m) => m.name),
    saveMember: async (m) => {
      const body = { name: m.name.trim(), phone: m.phone.trim(), role: m.role, status: m.status, monthlyFee: m.monthlyFee };
      const saved = m.id ? await api.patch<Row>(`/members/${id(m.id)}`, body) : await api.post<Row>(`/clubs/${id(m.clubId)}/members`, body);
      names.set(saved.id, m.name.trim());
      await log(m.id ? "member.update" : "member.add", { type: "member", id: saved.id, name: m.name }, `${await clubName(m.clubId)} · ${m.role}`);
    },
    deleteMember: async (memberId) => {
      const name = names.get(memberId) ?? "";
      await api.del(`/members/${id(memberId)}`);
      await log("member.delete", { type: "member", id: memberId, name }, "");
    },
    userDevices: async (userId) => {
      const d = await api.get<Row>(`/admin/users/${id(userId)}/sessions`);
      return { sessions: (d.sessions ?? []).map(toSession), history: (d.history ?? []).map(toSignIn) };
    },
    signOutDevices: async (userId, name, sessionId) => {
      const r = await api.del<{ ended: number }>(`/admin/users/${id(userId)}/sessions${sessionId ? `/${id(sessionId)}` : ""}`);
      const ended = n(r?.ended);
      await log("user.sign_out", { type: "user", id: userId, name }, sessionId ? "Signed out of one device" : `Signed out of every device (${ended})`);
      return ended;
    },
    players: async () =>
      remember(
        (await api.all<Row>("/players")).map((r): Player => ({
          id: r.id,
          clubId: r.clubId,
          clubName: s(r.clubName),
          name: s(r.name),
          role: r.role ?? "",
          team: r.teamName ?? null,
          teamId: r.teamId ?? null,
          phone: s(r.phone),
          status: r.status,
          createdAt: r.createdAt,
        })),
        (p) => p.name,
      ),
    savePlayer: async (p) => {
      const body = { name: p.name.trim(), role: p.role, teamId: p.teamId || null, phone: p.phone.trim() || null, status: p.status };
      const saved = p.id ? await api.patch<Row>(`/players/${id(p.id)}`, body) : await api.post<Row>(`/clubs/${id(p.clubId)}/players`, body);
      names.set(saved.id, p.name.trim());
      await log(p.id ? "player.update" : "player.add", { type: "player", id: saved.id, name: p.name }, await clubName(p.clubId));
    },
    deletePlayer: async (playerId) => {
      const name = names.get(playerId) ?? s((await api.get<Row>(`/players/${id(playerId)}`).catch(() => null))?.name);
      await api.del(`/players/${id(playerId)}`);
      await log("player.delete", { type: "player", id: playerId, name }, "");
    },
    teams: async () => remember((await api.all<Row>("/teams")).map(toTeam), (t) => t.name),
    saveTeam: async (t) => {
      const body = { name: t.name.trim(), shortName: t.shortName.trim(), color: argb(t.color), isOwn: t.isOwn };
      const saved = t.id ? await api.patch<Row>(`/teams/${id(t.id)}`, body) : await api.post<Row>(`/clubs/${id(t.clubId)}/teams`, body);
      names.set(saved.id, t.name.trim());
      await log(t.id ? "team.update" : "team.add", { type: "team", id: saved.id, name: t.name }, await clubName(t.clubId));
    },
    deleteTeam: async (teamId) => {
      const name = names.get(teamId) ?? s((await api.get<Row>(`/teams/${id(teamId)}`).catch(() => null))?.name);
      await api.del(`/teams/${id(teamId)}`);
      await log("team.delete", { type: "team", id: teamId, name }, "");
    },

    matches: async () => {
      const [rows, cams] = await Promise.all([api.all<Row>("/matches"), api.get<Row[]>("/admin/streams").catch(() => [] as Row[])]);
      // Streams on air now, by match, with Facebook's "watching now".
      const onAir = new Map<string, number>();
      for (const c of cams)
        if (c.state === "live" || c.state === "reconnecting") onAir.set(c.matchId, (onAir.get(c.matchId) ?? 0) + (num(c.fans?.viewers) ?? 0));
      return remember(
        rows.map((r) => ({ ...toMatch(r), streaming: onAir.has(r.id), viewers: onAir.get(r.id) ?? 0 })),
        (m) => `${m.teamA} v ${m.teamB}`,
      );
    },
    saveMatch: async (m) => {
      const body = {
        teamA: m.teamA.trim(),
        teamB: m.teamB.trim(),
        format: m.format,
        overs: m.overs,
        ballType: m.ballType,
        venue: m.venue.trim(),
        startsAt: m.startsAt,
        status: m.status,
        result: m.result.trim(),
        isPublic: m.isPublic,
        kind: m.kind,
      };
      const saved = m.id ? await api.patch<Row>(`/matches/${id(m.id)}`, body) : await api.post<Row>(`/clubs/${id(m.clubId)}/matches`, body);
      const name = `${m.teamA} v ${m.teamB}`;
      names.set(saved.id, name);
      await log(m.id ? "match.update" : "match.add", { type: "match", id: saved.id, name }, `${await clubName(m.clubId)} · ${m.status}`);
    },
    deleteMatch: async (matchId) => {
      let name = names.get(matchId);
      if (name == null) {
        const r = await api.get<Row>(`/matches/${id(matchId)}`).catch(() => null);
        name = r ? `${s(r.teamA)} v ${s(r.teamB)}` : "";
      }
      await api.del(`/matches/${id(matchId)}`);
      await log("match.delete", { type: "match", id: matchId, name }, "");
    },
    tournaments: async () => remember((await api.all<Row>("/tournaments")).map(toTournament), (t) => t.name),
    saveTournament: async (t) => {
      const body = {
        name: t.name.trim(),
        overs: t.overs,
        ballType: t.ballType,
        startDate: t.startDate,
        entryFeePkr: t.entryFee,
        isPublic: t.isPublic,
        organiserName: t.organiserName.trim(),
      };
      // The club and the format stay as they are: fixtures follow the format.
      const saved = t.id
        ? await api.patch<Row>(`/tournaments/${id(t.id)}`, body)
        : await api.post<Row>(`/clubs/${id(t.clubId)}/tournaments`, { ...body, format: t.format });
      names.set(saved.id, t.name.trim());
      await log(t.id ? "tournament.update" : "tournament.add", { type: "tournament", id: saved.id, name: t.name }, await clubName(t.clubId));
    },
    deleteTournament: async (tournamentId) => {
      const name = names.get(tournamentId) ?? s((await api.get<Row>(`/tournaments/${id(tournamentId)}`).catch(() => null))?.name);
      await api.del(`/tournaments/${id(tournamentId)}`);
      await log("tournament.delete", { type: "tournament", id: tournamentId, name }, "");
    },
    streams: async () => (await api.get<Row[]>("/admin/streams")).map(toStream),
    stopStream: async (cameraId) => {
      await api.post(`/admin/streams/${id(cameraId)}/stop`);
    },

    payments: async () => (await api.all<Row>("/admin/payments")).map(toPayment),
    decidePayment: async (paymentId, approve, reason) => {
      if (approve) await api.post(`/admin/payments/${id(paymentId)}/approve`);
      else await api.post(`/admin/payments/${id(paymentId)}/reject`, { reason });
    },
    receiptUrl: async (p) => (p.receiptPath ? api.blobUrl(`/admin/payments/${id(p.id)}/receipt`).catch(() => null) : null),
    billing: async () => (await api.all<Row>("/admin/billing-events")).map(toBilling),
    plans: async () => (await api.get<Row[]>("/admin/plans")).map(toPlan),
    savePlan: async (p) => {
      await api.patch(`/admin/plans/${id(p.id)}`, {
        name: p.name,
        priceMonthPkr: p.priceMonth,
        priceYearPkr: p.priceYear,
        trialDays: p.trialDays,
        ...(p.id === "pro" ? { graceDays: p.graceDays } : {}),
        maxMembers: p.maxMembers,
        maxMatchesMonth: p.maxMatchesMonth,
        maxActiveTournaments: p.maxActiveTournaments,
        maxTournamentTeams: p.maxTournamentTeams,
        exports: p.exports,
        fundGoals: p.fundGoals,
        autoReminders: p.autoReminders,
        liveStream: p.liveStream,
        playerStats: p.playerStats,
        brackets: p.brackets,
      });
      await log("plan.update", { type: "plan", id: p.id, name: p.name }, `PKR ${p.priceMonth} a month · PKR ${p.priceYear} a year`);
    },
    payInfo: async () => {
      const r = await api.get<Row>("/admin/settings");
      return {
        methods: (r.payMethods ?? []).map((m: Row) => ({
          kind: s(m.kind),
          title: s(m.title),
          accountName: s(m.accountName),
          accountNumber: s(m.accountNumber),
        })),
        note: s(r.payNote),
        whatsapp: s(r.payWhatsapp),
      };
    },
    savePayInfo: async (p) => {
      await api.patch("/admin/settings", {
        payMethods: p.methods.map((m) => ({ kind: m.kind, title: m.title, accountName: m.accountName, accountNumber: m.accountNumber })),
        payNote: p.note,
        payWhatsapp: p.whatsapp,
      });
      await log("settings.pay_accounts", { type: "settings", id: "pay", name: "Payment accounts" }, format.count(p.methods.length, "account"));
    },
    promoCodes: async () =>
      remember(
        (await api.get<Row[]>("/admin/promo-codes")).map((r): PromoCode => ({
          id: r.id,
          code: s(r.code),
          kind: r.kind,
          value: n(r.value),
          appliesTo: r.appliesTo,
          firstPaymentOnly: !!r.firstPaymentOnly,
          maxUses: r.maxUses == null ? null : n(r.maxUses),
          expiresAt: iso(r.expiresAt),
          active: !!r.active,
          note: s(r.note),
          createdAt: r.createdAt,
          used: n(r.used),
          pending: n(r.pending),
          given: n(r.discountGivenPkr),
        })),
        (p) => p.code,
      ),
    savePromo: async (p) => {
      const code = p.code.trim().toUpperCase();
      const body = {
        code,
        kind: p.kind,
        value: p.value,
        appliesTo: p.appliesTo,
        firstPaymentOnly: p.firstPaymentOnly,
        maxUses: p.maxUses,
        expiresAt: p.expiresAt,
        active: p.active,
        note: p.note.trim(),
      };
      const saved = p.id ? await api.patch<Row>(`/admin/promo-codes/${id(p.id)}`, body) : await api.post<Row>("/admin/promo-codes", body);
      names.set(saved.id, code);
      await log(p.id ? "promo.update" : "promo.add", { type: "promo", id: saved.id, name: code }, promoSummary(p));
    },
    deletePromo: async (promoId) => {
      const name = names.get(promoId) ?? "";
      await api.del(`/admin/promo-codes/${id(promoId)}`);
      await log("promo.delete", { type: "promo", id: promoId, name }, "");
    },
    referrals: async () =>
      (await api.get<Row[]>("/admin/referrals")).map((r): Referral => ({
        id: r.id,
        referrerId: r.referrerId,
        referrerName: s(r.referrerName),
        referredId: r.referredId,
        referredName: s(r.referredName),
        status: r.status,
        discount: n(r.discountPkr),
        rewardDays: r.rewardDays == null ? null : n(r.rewardDays),
        at: r.at,
      })),
    referralSettings: async () => {
      const r = await api.get<Row>("/admin/settings");
      return {
        on: r.referralsOn !== false,
        rewardDays: n(r.referralRewardDays ?? 30),
        discountPct: n(r.referralDiscountPct ?? 10),
        maxPerYear: n(r.referralMaxPerYear ?? 12),
      };
    },
    saveReferralSettings: async (v) => {
      await api.patch("/admin/settings", {
        referralsOn: v.on,
        referralRewardDays: v.rewardDays,
        referralDiscountPct: v.discountPct,
        referralMaxPerYear: v.maxPerYear,
      });
      await log(
        "settings.referrals",
        { type: "settings", id: "referrals", name: "Invite rewards" },
        v.on ? `${v.rewardDays} days for the inviter · ${v.discountPct}% off for the new club` : "Switched off",
      );
    },
    liveSwitches: async () => {
      const r = await api.get<Row>("/admin/settings");
      return { websiteVideo: r.websiteVideoOn !== false };
    },
    saveLiveSwitches: async (v) => {
      await api.patch("/admin/settings", { websiteVideoOn: v.websiteVideo });
      await log(
        "settings.live",
        { type: "settings", id: "live", name: "Website live video" },
        v.websiteVideo ? "Switched on for every club" : "Switched off for every club",
      );
    },
    transactions: async () =>
      remember(
        (await api.all<Row>("/transactions")).map((r): Transaction => ({
          id: r.id,
          clubId: r.clubId,
          clubName: s(r.clubName),
          direction: r.direction,
          amount: n(r.amountPkr),
          date: s(r.date),
          category: s(r.category),
          partyName: s(r.partyName),
          method: s(r.method),
          note: s(r.note),
          status: r.status,
          voidReason: s(r.voidReason),
          createdAt: r.createdAt,
        })),
        (t) => t.clubName,
      ),
    voidTransaction: async (transactionId, reason) => {
      const r = await api.post<Row>(`/transactions/${id(transactionId)}/void`, { reason });
      const club = names.get(transactionId) ?? (await clubName(s(r.clubId)));
      await log("money.void", { type: "transaction", id: transactionId, name: club }, `PKR ${n(r.amountPkr)} ${s(r.category)} · ${reason}`);
    },
    fundGoals: async () =>
      (await api.all<Row>("/fund-goals")).map((g): FundGoal => ({
        id: g.id,
        clubId: g.clubId,
        clubName: s(g.clubName),
        title: s(g.title),
        target: n(g.targetPkr),
        deadline: iso(g.deadline),
        raised: n(g.raisedPkr),
      })),

    announcements: async () =>
      remember(
        (await api.get<Row[]>("/admin/announcements")).map((r): Announcement => ({
          id: r.id,
          title: s(r.title),
          body: s(r.body),
          kind: r.kind === "offer" ? "offer" : "news",
          audience: r.audience,
          ownersOnly: !!r.ownersOnly,
          action: r.action ?? "",
          url: s(r.url),
          promoCode: s(r.promoCode),
          published: !!r.published,
          createdAt: r.createdAt,
          sentCount: r.sentCount ?? null,
          sentAt: r.sentAt ?? null,
        })),
        (a) => a.title,
      ),
    saveAnnouncement: async (a) => {
      const body = {
        title: a.title.trim(),
        body: a.body.trim(),
        kind: a.kind,
        audience: a.audience,
        ownersOnly: a.ownersOnly,
        action: a.action,
        url: a.action === "url" ? a.url.trim() : "",
        promoCode: a.promoCode.trim().toUpperCase(),
        published: a.published,
      };
      const saved = a.id ? await api.patch<Row>(`/admin/announcements/${id(a.id)}`, body) : await api.post<Row>("/admin/announcements", body);
      names.set(saved.id, a.title.trim());
      await log(
        a.published ? "announcement.publish" : "announcement.save",
        { type: "announcement", id: saved.id, name: a.title },
        `${a.kind === "offer" ? "Offer" : "News"} for ${a.audience}${a.ownersOnly ? " (owners)" : ""}`,
      );
    },
    // Reach and test take the form's fields; "new" stands in for an announcement not saved yet.
    announcementReach: async (audience, ownersOnly) =>
      n((await api.get<{ reach: number }>(`/admin/announcements/new/reach${q({ audience, ownersOnly })}`)).reach),
    testAnnouncement: async (a) => {
      await api.post("/admin/announcements/new/test", {
        title: a.title,
        body: a.body,
        kind: a.kind,
        action: a.action,
        url: a.url.trim(),
        promoCode: a.promoCode.trim(),
      });
    },
    deleteAnnouncement: async (announcementId) => {
      const name = names.get(announcementId) ?? "";
      await api.del(`/admin/announcements/${id(announcementId)}`);
      await log("announcement.delete", { type: "announcement", id: announcementId, name }, "");
    },
    siteSettings: async () => {
      const r = await api.get<Row>("/admin/settings");
      return { apkUrl: s(r.apkUrl), playUrl: s(r.playUrl), appVersion: s(r.appVersion), apkSize: s(r.apkSize), updatedAt: iso(r.updatedAt) };
    },
    saveSiteSettings: async (v) => {
      await api.patch("/admin/settings", { apkUrl: v.apkUrl.trim(), playUrl: v.playUrl.trim(), appVersion: v.appVersion.trim(), apkSize: v.apkSize.trim() });
      await log("settings.website", { type: "settings", id: "site", name: "Website and download" }, v.apkUrl);
    },

    integrations: {
      get: () => api.get<Integrations>("/admin/integrations"),
      saveEmail: (x) => api.put<Integrations>("/admin/integrations/email", x),
      savePush: (serviceAccount) => api.put<Integrations>("/admin/integrations/push", { serviceAccount }),
      saveFacebook: (x) => api.put<Integrations>("/admin/integrations/facebook", x),
      remove: (kind) => api.del<Integrations>(`/admin/integrations/${id(kind)}`),
      test: (kind, to) => api.post<CheckResult>(`/admin/integrations/${id(kind)}/test`, kind === "email" && to ? { to } : {}),
    },

    supportTickets: async () => (await api.all<Row>("/admin/support/tickets")).map(toTicket),
    supportThread: async (ticketId) => toThread(await api.get<Row>(`/admin/support/tickets/${id(ticketId)}`)),
    supportReply: async (ticketId, body, files, status) =>
      toThread(await api.post<Row>(`/admin/support/tickets/${id(ticketId)}/replies`, { body, files, status: status ?? null })),
    supportSet: async (ticketId, patch) =>
      toThread(await api.patch<Row>(`/admin/support/tickets/${id(ticketId)}`, { status: patch.status ?? null, priority: patch.priority ?? null })),
    supportUpload: async (ticket, file) => {
      const form = new FormData();
      form.append("file", file, file.name);
      try {
        const res = await api.send("POST", `/admin/support/tickets/${id(ticket.id)}/files`, { body: form });
        const r = (await res.json()) as Row;
        return { path: s(r.path), name: s(r.name) || file.name.slice(0, 120) };
      } catch (e) {
        throw Object.assign(new Error(`${file.name}: ${(e as Error).message}`), { status: (e as { status?: number }).status ?? 400 });
      }
    },
    supportFileUrl: async (path) => {
      if (!path) return null;
      const safe = path.split("/").map(encodeURIComponent).join("/");
      return api.blobUrl(`/admin/support/files/${safe}`).catch(() => null);
    },

    team: async () =>
      (await api.get<Row[]>("/admin/admins")).map((r): Admin => ({
        userId: r.userId,
        email: s(r.email),
        name: s(r.name),
        role: r.role,
        createdAt: r.createdAt,
        lastSignInAt: r.lastSignInAt ?? null,
      })),
    addAdmin: async (email, role) => {
      await api.post("/admin/admins", { email: email.trim(), role });
    },
    removeAdmin: async (userId) => {
      await api.del(`/admin/admins/${id(userId)}`);
    },
    auditLog: async () =>
      (await api.all<Row>("/admin/log")).map((r): AdminAction => ({
        id: String(r.id),
        at: r.at,
        actor: s(r.actorName) || "Former admin",
        action: s(r.action),
        targetType: s(r.targetType),
        targetId: s(r.targetId),
        targetName: s(r.targetName),
        summary: s(r.summary),
      })),
    log,
  };
}
