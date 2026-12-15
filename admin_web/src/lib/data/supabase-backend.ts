import type { SupabaseClient } from "@supabase/supabase-js";

import { format } from "@/lib/format";
import { fileType, supportFilePath } from "@/lib/support";

import type { Backend } from "./backend";
import { promoSummary } from "./promo";
import type {
  Admin,
  AdminAction,
  AppUser,
  Announcement,
  BillingEvent,
  Club,
  Dashboard,
  MarketingReport,
  MarketingVisitsPage,
  FundGoal,
  Match,
  Member,
  Payment,
  Plan,
  PromoCode,
  Referral,
  Player,
  Stream,
  SupportFile,
  SupportThread,
  SupportTicket,
  Team,
  SignInEvent,
  Tournament,
  Transaction,
  UserSession,
} from "./types";

/* eslint-disable @typescript-eslint/no-explicit-any -- rows from PostgREST are mapped right here */
type Row = Record<string, any>;

/** Supabase sends at most 1,000 rows a request, so lists show the newest 1,000. */
const LIMIT = 1000;
const s = (v: unknown) => (v == null ? "" : String(v));
const n = (v: unknown) => (typeof v === "number" ? v : Number(v ?? 0) || 0);
/** A count when there is one (Facebook sends viewers only while on air). */
const num = (v: unknown) => (v == null || v === "" || Number.isNaN(Number(v)) ? null : Number(v));

/** Throws PostgREST errors with their message, and the status the UI checks. */
async function q<T = Row[]>(p: PromiseLike<{ data: unknown; error: { message: string; code?: string } | null; status?: number }>): Promise<T> {
  const { data, error, status } = await p;
  if (error) throw Object.assign(new Error(error.message), { status: status ?? 400, code: error.code });
  return data as T;
}

/** ARGB int (how the app stores colours) ↔ #rrggbb. */
const hex = (argb: unknown) => `#${(n(argb) & 0xffffff).toString(16).padStart(6, "0")}`;
const argb = (h: string) => 0xff000000 + parseInt(h.replace("#", "").slice(0, 6) || "157a5c", 16);

const toClub = (r: Row): Club => ({
  id: r.id,
  name: s(r.name),
  city: s(r.city),
  plan: r.plan === "pro" ? "pro" : "free",
  status: r.status === "suspended" ? "suspended" : "active",
  trialEndsAt: r.trial_ends_at,
  planExpiresAt: r.plan_expires_at,
  createdAt: r.created_at,
  ownerName: s(r.owner_name),
  ownerEmail: s(r.owner_email),
  ownerPhone: s(r.owner_phone),
  inviteCode: s(r.invite_code),
  members: n(r.members),
  matches: n(r.matches),
  matchesThisMonth: n(r.matches_this_month),
  tournaments: n(r.tournaments),
  moneyIn: n(r.money_in),
  moneyOut: n(r.money_out),
  lastActivity: r.last_activity ?? r.created_at,
  pendingPayments: n(r.pending_payments),
  notes: s(r.notes),
});

const toMember = (r: Row): Member => ({
  id: r.id,
  clubId: r.club_id,
  clubName: s(r.clubs?.name),
  name: s(r.name),
  phone: s(r.phone),
  role: r.role,
  status: r.status,
  monthlyFee: n(r.monthly_fee),
  joinedOn: s(r.joined_on),
  hasAccount: !!r.profile_id,
  userId: r.profile_id ?? null,
  email: "",
});

const place = (r: Row) => [r.city, r.country].filter(Boolean).join(", ");
const toSession = (r: Row): UserSession => ({
  id: s(r.session_id),
  deviceName: s(r.device_name),
  platform: s(r.platform),
  os: s(r.os),
  appVersion: s(r.app_version),
  method: s(r.method),
  ip: s(r.ip),
  place: place(r),
  createdAt: r.created_at,
  lastSeenAt: r.last_seen_at ?? null,
  isNewDevice: !!r.is_new_device,
  reviewed: !!r.reviewed,
});
const toSignIn = (r: Row): SignInEvent => ({
  kind: s(r.kind),
  at: r.at,
  deviceName: s(r.device_name),
  platform: s(r.platform),
  method: s(r.method),
  ip: s(r.ip),
  place: place(r),
  isNewDevice: !!r.is_new_device,
  times: n(r.times) || 1,
  byDevice: s(r.by_device),
});

const MATCH_COLS =
  "id, club_id, kind, team_a, team_b, format, overs, ball_type, venue, starts_at, status, result, is_public, short_id, summary:public_card->summary, clubs(name), tournaments(name)";
const toMatch = (r: Row): Match => ({
  id: r.id,
  clubId: r.club_id,
  clubName: s(r.clubs?.name),
  tournament: r.tournaments?.name ?? null,
  teamA: s(r.team_a),
  teamB: s(r.team_b),
  format: s(r.format),
  overs: n(r.overs),
  ballType: s(r.ball_type),
  venue: s(r.venue),
  startsAt: r.starts_at,
  status: r.status,
  scoreA: r.summary?.a?.score ? `${r.summary.a.score}${r.summary.a.overs ? ` (${r.summary.a.overs})` : ""}` : "",
  scoreB: r.summary?.b?.score ? `${r.summary.b.score}${r.summary.b.overs ? ` (${r.summary.b.overs})` : ""}` : "",
  result: s(r.result),
  isPublic: !!r.is_public,
  streaming: false,
  viewers: 0,
  publicCode: r.short_id ?? null,
  kind: r.kind === "practice" ? "practice" : "match",
});

const TOURNAMENT_COLS =
  "id, club_id, name, format, overs, ball_type, start_date, entry_fee_pkr, is_public, organiser_name, clubs(name), tournament_teams(count), matches(status)";
const toTournament = (r: Row): Tournament => ({
  id: r.id,
  clubId: r.club_id,
  clubName: s(r.clubs?.name),
  name: s(r.name),
  format: r.format,
  overs: n(r.overs),
  teams: n(r.tournament_teams?.[0]?.count),
  matchesPlayed: (r.matches ?? []).filter((m: Row) => m.status === "completed").length,
  matchesTotal: (r.matches ?? []).length,
  startDate: s(r.start_date),
  entryFee: n(r.entry_fee_pkr),
  isPublic: !!r.is_public,
  organiserName: s(r.organiser_name),
  ballType: s(r.ball_type),
});

/** Payments with the club's name and the name of the club whose invite code was used. */
const PAYMENT_COLS = "*, clubs!payment_requests_club_id_fkey(name), referrer:clubs!payment_requests_referrer_club_id_fkey(name)";

const toPayment = (r: Row): Payment => ({
  id: r.id,
  clubId: r.club_id,
  clubName: s(r.clubs?.name),
  period: r.period,
  amount: n(r.amount_pkr),
  method: s(r.method),
  payerName: s(r.payer_name),
  payerNumber: s(r.payer_number),
  status: r.status,
  rejectReason: s(r.reject_reason),
  proUntil: r.pro_until,
  createdAt: r.created_at,
  decidedAt: r.decided_at,
  receiptPath: s(r.receipt_path),
  listPrice: r.list_price_pkr == null ? n(r.amount_pkr) : n(r.list_price_pkr),
  discount: n(r.discount_pkr),
  code: s(r.code),
  referrerName: s(r.referrer?.name),
  reviewNotes: Array.isArray(r.review_notes) ? r.review_notes.map(s) : [],
});

const toBilling = (r: Row): BillingEvent => ({
  id: r.id,
  clubId: r.club_id,
  clubName: s(r.clubs?.name),
  kind: s(r.kind),
  amount: n(r.amount_pkr),
  note: s(r.note),
  at: r.at,
});

const toTeam = (r: Row): Team => ({
  id: r.id,
  clubId: r.club_id,
  clubName: s(r.clubs?.name),
  name: s(r.name),
  shortName: s(r.short_name),
  color: hex(r.color),
  isOwn: !!r.is_own,
  players: n(r.players?.[0]?.count),
  createdAt: r.created_at,
});

const toPlan = (r: Row): Plan => ({
  id: r.id,
  name: s(r.name),
  priceMonth: n(r.price_month_pkr),
  priceYear: n(r.price_year_pkr),
  trialDays: n(r.trial_days ?? 7),
  graceDays: n(r.grace_days ?? 3),
  maxMembers: r.max_members,
  maxMatchesMonth: r.max_matches_month,
  maxActiveTournaments: r.max_active_tournaments,
  maxTournamentTeams: r.max_tournament_teams,
  exports: !!r.exports,
  fundGoals: !!r.fund_goals,
  autoReminders: !!r.auto_reminders,
  liveStream: !!r.live_stream,
  playerStats: !!r.player_stats,
  brackets: !!r.brackets,
  clubs: 0,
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
  userId: r.user_id ?? null,
  clubId: r.club_id ?? null,
  clubName: s(r.club_name),
  createdAt: r.created_at,
  updatedAt: r.updated_at ?? r.created_at,
  lastMessageAt: r.last_message_at ?? r.created_at,
  lastFrom: r.last_from === "admin" ? "admin" : "user",
  adminUnread: n(r.admin_unread),
  messages: n(r.messages),
  files: n(r.files),
  preview: s(r.preview),
});

const toFile = (f: Row): SupportFile => ({ path: s(f.path), name: s(f.name) || s(f.path).split("/").pop() || "file", size: n(f.size), type: s(f.type) });
const toThread = (r: Row): SupportThread => {
  if (!r) throw Object.assign(new Error("Ticket not found"), { status: 404 });
  return {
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
  };
};

/** A few random hex characters, so two files with the same name don't clash. */
const randomPart = () => Array.from(crypto.getRandomValues(new Uint8Array(5)), (b) => b.toString(16).padStart(2, "0")).join("");

/** The real data: RLS lets platform admins read every club; writes go through RLS or the admin_* functions. */
export function supabaseBackend(db: SupabaseClient): Backend {
  const rpc = (fn: string, args?: Row) => q<any>(db.rpc(fn, args));
  const log = (action: string, t: { type: string; id: string; name: string }, summary: string) =>
    rpc("admin_log", { p_action: action, p_target_type: t.type, p_target_id: t.id, p_target_name: t.name, p_summary: summary }).catch(() => undefined);
  const clubName = async (id: string) => s((await q<Row | null>(db.from("clubs").select("name").eq("id", id).maybeSingle()))?.name);
  // delete().select() returns nothing when RLS hides the row: say so instead of a silent no-op.
  const del = async (table: string, id: string) => {
    const rows = await q(db.from(table).delete().eq("id", id).select("id"));
    if (!rows.length) throw Object.assign(new Error("Not deleted: your role can't change this."), { status: 403 });
  };
  const save = async (table: string, id: string | undefined, row: Row) => {
    const rows = id ? await q(db.from(table).update(row).eq("id", id).select("id")) : await q(db.from(table).insert(row).select("id"));
    if (!rows.length) throw Object.assign(new Error("Not saved: your role can't change this."), { status: 403 });
    return rows[0].id as string;
  };

  const clubs = async () => {
    const [rows, extra] = await Promise.all([rpc("admin_clubs"), q(db.from("clubs").select("id, invite_code, club_members(phone, role)").limit(LIMIT))]);
    const byId = new Map(extra.map((e) => [e.id, e]));
    return (rows as Row[]).map((r) => {
      const e = byId.get(r.id);
      return toClub({ ...r, invite_code: e?.invite_code, owner_phone: e?.club_members?.find((m: Row) => m.role === "owner")?.phone });
    });
  };

  return {
    demo: false,
    dashboard: async (days) => {
      // Support tickets to answer (open, or an unread reply on a ticket that isn't closed) ride along for the sidebar badge.
      const [d, support] = await Promise.all([
        rpc("admin_dashboard", { p_days: days }) as Promise<Dashboard>,
        db
          .from("support_tickets")
          .select("id", { count: "exact", head: true })
          .or("status.eq.open,and(admin_unread.gt.0,status.neq.closed)")
          .then(({ count, error }) => (error ? 0 : (count ?? 0))),
      ]);
      return { ...d, queues: { ...d.queues, supportToAnswer: support } };
    },
    siteReport: (days) => rpc("admin_site_report", { p_days: days }) as Promise<MarketingReport>,
    siteVisits: (x) =>
      rpc("admin_site_visits", {
        p_days: x.days,
        p_page: x.page,
        p_size: x.pageSize,
        p_did: x.did ?? null,
        p_source: x.source ?? null,
        p_q: x.q ?? null,
      }) as Promise<MarketingVisitsPage>,
    clubs,
    club: async (id) => {
      const all = await clubs();
      const club = all.find((c) => c.id === id);
      if (!club) throw Object.assign(new Error("No club with this id"), { status: 404 });
      const [members, matches, payments, tournaments, billing, teams] = await Promise.all([
        q(db.from("club_members").select("*, clubs(name)").eq("club_id", id).order("name")),
        q(db.from("matches").select(MATCH_COLS).eq("club_id", id).order("starts_at", { ascending: false }).limit(300)),
        q(db.from("payment_requests").select(PAYMENT_COLS).eq("club_id", id).order("created_at", { ascending: false })),
        q(db.from("tournaments").select(TOURNAMENT_COLS).eq("club_id", id).order("start_date", { ascending: false })),
        q(db.from("billing_events").select("*, clubs(name)").eq("club_id", id).order("at", { ascending: false }).limit(200)),
        q(db.from("teams").select("*, clubs(name), players(count)").eq("club_id", id).order("name")),
      ]);
      return {
        club,
        members: members.map(toMember),
        matches: matches.map(toMatch),
        payments: payments.map(toPayment),
        tournaments: tournaments.map(toTournament),
        billing: billing.map(toBilling),
        teams: teams.map(toTeam),
      };
    },
    updateClub: async (id, patch) => {
      await save("clubs", id, { name: patch.name.trim(), city: patch.city.trim() });
      await log("club.update", { type: "club", id, name: patch.name }, `Name and city: ${patch.name}, ${patch.city}`);
    },
    setNotes: async (id, notes) => {
      await rpc("admin_set_notes", { p_club: id, p_notes: notes });
      await log("club.notes", { type: "club", id, name: await clubName(id) }, notes.slice(0, 120));
    },
    setPlan: (id, plan, expires, note) => rpc("admin_set_plan", { p_club: id, p_plan: plan, p_expires: expires, p_note: note }),
    extendTrial: (id, days) => rpc("admin_extend_trial", { p_club: id, p_days: days }),
    setStatus: async (id, status, reason) => {
      await rpc("admin_set_status", { p_club: id, p_status: status, p_reason: reason || null });
      await log(status === "suspended" ? "club.suspend" : "club.reactivate", { type: "club", id, name: await clubName(id) }, reason);
    },
    recordPayment: async (id, amount, note) => {
      await q(db.from("billing_events").insert({ club_id: id, kind: "payment", amount_pkr: amount, note }));
    },
    deleteClub: (id) => rpc("admin_delete_club", { p_club: id }),

    users: async () =>
      ((await rpc("admin_users")) as Row[]).map((r): AppUser => ({
        id: r.user_id,
        name: s(r.name),
        email: s(r.email),
        phone: s(r.phone),
        providers: Array.isArray(r.providers) ? r.providers.map(s) : [],
        createdAt: r.created_at,
        lastSignInAt: r.last_sign_in_at ?? null,
        devices: n(r.devices),
        isAdmin: !!r.is_admin,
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
    members: async () => (await q(db.from("club_members").select("*, clubs(name)").order("created_at", { ascending: false }).limit(LIMIT))).map(toMember),
    saveMember: async (m) => {
      const id = await save("club_members", m.id, {
        club_id: m.clubId,
        name: m.name.trim(),
        phone: m.phone.trim(),
        role: m.role,
        status: m.status,
        monthly_fee: m.monthlyFee,
      });
      await log(m.id ? "member.update" : "member.add", { type: "member", id, name: m.name }, `${await clubName(m.clubId)} · ${m.role}`);
    },
    deleteMember: async (id) => {
      const r = await q<Row | null>(db.from("club_members").select("name, clubs(name)").eq("id", id).maybeSingle());
      await del("club_members", id);
      await log("member.delete", { type: "member", id, name: s(r?.name) }, s(r?.clubs?.name));
    },
    userDevices: async (userId) => {
      const { data, error } = await db.rpc("admin_user_sessions", { p_user: userId });
      // PGRST202: the sign-in security update isn't on this database yet.
      if (error?.code === "PGRST202") return null;
      if (error) throw Object.assign(new Error(error.message), { code: error.code });
      return { sessions: ((data as Row)?.sessions ?? []).map(toSession), history: ((data as Row)?.history ?? []).map(toSignIn) };
    },
    signOutDevices: async (userId, name, sessionId) => {
      const ended = n(await rpc("admin_end_user_sessions", { p_user: userId, p_session: sessionId ?? null }));
      await log("user.sign_out", { type: "user", id: userId, name }, sessionId ? "Signed out of one device" : `Signed out of every device (${ended})`);
      return ended;
    },
    players: async () =>
      (await q(db.from("players").select("*, clubs(name), teams(name)").neq("status", "merged").order("created_at", { ascending: false }).limit(LIMIT))).map(
        (r): Player => ({
          id: r.id,
          clubId: r.club_id,
          clubName: s(r.clubs?.name),
          name: s(r.name),
          role: r.role ?? "",
          team: r.teams?.name ?? null,
          teamId: r.team_id,
          phone: s(r.phone),
          status: r.status,
          createdAt: r.created_at,
        }),
      ),
    savePlayer: async (p) => {
      const id = await save("players", p.id, {
        club_id: p.clubId,
        name: p.name.trim(),
        role: p.role,
        team_id: p.teamId || null,
        phone: p.phone.trim() || null,
        status: p.status,
      });
      await log(p.id ? "player.update" : "player.add", { type: "player", id, name: p.name }, await clubName(p.clubId));
    },
    deletePlayer: async (id) => {
      const r = await q<Row | null>(db.from("players").select("name").eq("id", id).maybeSingle());
      await del("players", id);
      await log("player.delete", { type: "player", id, name: s(r?.name) }, "");
    },
    teams: async () => (await q(db.from("teams").select("*, clubs(name), players(count)").order("created_at", { ascending: false }).limit(LIMIT))).map(toTeam),
    saveTeam: async (t) => {
      const id = await save("teams", t.id, { club_id: t.clubId, name: t.name.trim(), short_name: t.shortName.trim(), color: argb(t.color), is_own: t.isOwn });
      await log(t.id ? "team.update" : "team.add", { type: "team", id, name: t.name }, await clubName(t.clubId));
    },
    deleteTeam: async (id) => {
      const r = await q<Row | null>(db.from("teams").select("name").eq("id", id).maybeSingle());
      await del("teams", id);
      await log("team.delete", { type: "team", id, name: s(r?.name) }, "");
    },

    matches: async () => {
      const [rows, cams] = await Promise.all([
        q(db.from("matches").select(MATCH_COLS).order("starts_at", { ascending: false }).limit(LIMIT)),
        rpc("admin_streams").catch(() => []),
      ]);
      // Streams on air now, by match, with Facebook's "watching now".
      const onAir = new Map<string, number>();
      for (const c of cams as Row[])
        if (c.state === "live" || c.state === "reconnecting") onAir.set(c.match_id, (onAir.get(c.match_id) ?? 0) + (num(c.fans?.viewers) ?? 0));
      return rows.map((r) => ({ ...toMatch(r), streaming: onAir.has(r.id), viewers: onAir.get(r.id) ?? 0 }));
    },
    saveMatch: async (m) => {
      const row: Row = {
        club_id: m.clubId,
        team_a: m.teamA.trim(),
        team_b: m.teamB.trim(),
        format: m.format,
        overs: m.overs,
        ball_type: m.ballType,
        venue: m.venue.trim(),
        starts_at: m.startsAt,
        status: m.status,
        result: m.result.trim(),
        is_public: m.isPublic,
        kind: m.kind,
      };
      const id = await save("matches", m.id, row);
      await log(m.id ? "match.update" : "match.add", { type: "match", id, name: `${m.teamA} v ${m.teamB}` }, `${await clubName(m.clubId)} · ${m.status}`);
    },
    deleteMatch: async (id) => {
      const r = await q<Row | null>(db.from("matches").select("team_a, team_b").eq("id", id).maybeSingle());
      await del("matches", id);
      await log("match.delete", { type: "match", id, name: `${s(r?.team_a)} v ${s(r?.team_b)}` }, "");
    },
    tournaments: async () => (await q(db.from("tournaments").select(TOURNAMENT_COLS).order("start_date", { ascending: false }).limit(LIMIT))).map(toTournament),
    saveTournament: async (t) => {
      const id = await save("tournaments", t.id, {
        // The club and the format stay as they are: fixtures follow the format.
        ...(t.id ? {} : { club_id: t.clubId, format: t.format }),
        name: t.name.trim(),
        overs: t.overs,
        ball_type: t.ballType,
        start_date: t.startDate,
        entry_fee_pkr: t.entryFee,
        is_public: t.isPublic,
        organiser_name: t.organiserName.trim(),
      });
      await log(t.id ? "tournament.update" : "tournament.add", { type: "tournament", id, name: t.name }, await clubName(t.clubId));
    },
    deleteTournament: async (id) => {
      const r = await q<Row | null>(db.from("tournaments").select("name").eq("id", id).maybeSingle());
      await del("tournaments", id);
      await log("tournament.delete", { type: "tournament", id, name: s(r?.name) }, "");
    },
    streams: async () =>
      ((await rpc("admin_streams")) as Row[]).map((r): Stream => ({
        id: r.id,
        clubId: r.club_id,
        clubName: s(r.club_name),
        matchId: s(r.match_id),
        title: s(r.title),
        subtitle: s(r.subtitle),
        state: r.state,
        destination: r.destination,
        destinationKind: r.destination_kind,
        device: s(r.camera?.device ?? r.camera?.model),
        battery: r.camera?.battery != null ? n(r.camera.battery) : null,
        cameraSeenAt: r.camera_seen_at,
        relayState: s(r.relay?.state),
        liveSince: r.live_since,
        stopRequested: !!r.stop_requested,
        createdAt: r.created_at,
        endedAt: r.ended_at,
        viewers: num(r.fans?.viewers),
        peak: num(r.fans?.peak),
      })),
    stopStream: (id) => rpc("admin_stop_stream", { p_id: id }),

    payments: async () => (await q(db.from("payment_requests").select(PAYMENT_COLS).order("created_at", { ascending: false }).limit(LIMIT))).map(toPayment),
    decidePayment: (id, approve, reason) => rpc("admin_decide_payment", { p_id: id, p_approve: approve, p_reason: reason }),
    receiptUrl: async ({ receiptPath: path }) => {
      if (!path) return null;
      const { data } = await db.storage.from("payment-receipts").createSignedUrl(path, 600);
      return data?.signedUrl ?? null;
    },
    billing: async () => (await q(db.from("billing_events").select("*, clubs(name)").order("at", { ascending: false }).limit(LIMIT))).map(toBilling),
    plans: async () => {
      const [rows, cs] = await Promise.all([q(db.from("plans").select("*").order("price_month_pkr")), clubs()]);
      return rows.map((r) => ({ ...toPlan(r), clubs: cs.filter((c) => c.plan === r.id).length }));
    },
    savePlan: async (p) => {
      const rows = await q(
        db
          .from("plans")
          .update({
            name: p.name,
            price_month_pkr: p.priceMonth,
            price_year_pkr: p.priceYear,
            trial_days: p.trialDays,
            ...(p.id === "pro" ? { grace_days: p.graceDays } : {}),
            max_members: p.maxMembers,
            max_matches_month: p.maxMatchesMonth,
            max_active_tournaments: p.maxActiveTournaments,
            max_tournament_teams: p.maxTournamentTeams,
            exports: p.exports,
            fund_goals: p.fundGoals,
            auto_reminders: p.autoReminders,
            live_stream: p.liveStream,
            player_stats: p.playerStats,
            brackets: p.brackets,
          })
          .eq("id", p.id)
          .select("id"),
      );
      if (!rows.length) throw Object.assign(new Error("Only an owner can change plans."), { status: 403 });
      await log("plan.update", { type: "plan", id: p.id, name: p.name }, `PKR ${p.priceMonth} a month · PKR ${p.priceYear} a year`);
    },
    payInfo: async () => {
      const r = await q<Row | null>(db.from("app_settings").select("pay_methods, pay_note, pay_whatsapp").eq("id", 1).maybeSingle());
      return {
        methods: (r?.pay_methods ?? []).map((m: Row) => ({
          kind: s(m.kind),
          title: s(m.title),
          accountName: s(m.account_name),
          accountNumber: s(m.account_number),
        })),
        note: s(r?.pay_note),
        whatsapp: s(r?.pay_whatsapp),
      };
    },
    savePayInfo: async (p) => {
      const rows = await q(
        db
          .from("app_settings")
          .update({
            pay_methods: p.methods.map((m) => ({ kind: m.kind, title: m.title, account_name: m.accountName, account_number: m.accountNumber })),
            pay_note: p.note,
            pay_whatsapp: p.whatsapp,
          })
          .eq("id", 1)
          .select("id"),
      );
      if (!rows.length) throw Object.assign(new Error("Only an owner can change payment accounts."), { status: 403 });
      await log("settings.pay_accounts", { type: "settings", id: "pay", name: "Payment accounts" }, format.count(p.methods.length, "account"));
    },
    promoCodes: async () => {
      const [rows, uses] = await Promise.all([
        q(db.from("promo_codes").select("*").order("created_at", { ascending: false })),
        rpc("admin_promo_uses").catch(() => [] as Row[]),
      ]);
      const by = new Map((uses as Row[]).map((u) => [u.promo_id, u]));
      return rows.map((r): PromoCode => ({
        id: r.id,
        code: s(r.code),
        kind: r.kind,
        value: n(r.value),
        appliesTo: r.applies_to,
        firstPaymentOnly: !!r.first_payment_only,
        maxUses: r.max_uses == null ? null : n(r.max_uses),
        expiresAt: r.expires_at,
        active: !!r.active,
        note: s(r.note),
        createdAt: r.created_at,
        used: n(by.get(r.id)?.used),
        pending: n(by.get(r.id)?.pending),
        given: n(by.get(r.id)?.discount_pkr),
      }));
    },
    savePromo: async (p) => {
      const code = p.code.trim().toUpperCase();
      const id = await save("promo_codes", p.id, {
        code,
        kind: p.kind,
        value: p.value,
        applies_to: p.appliesTo,
        first_payment_only: p.firstPaymentOnly,
        max_uses: p.maxUses,
        expires_at: p.expiresAt,
        active: p.active,
        note: p.note.trim(),
      });
      await log(p.id ? "promo.update" : "promo.add", { type: "promo", id, name: code }, promoSummary(p));
    },
    deletePromo: async (id) => {
      const r = await q<Row | null>(db.from("promo_codes").select("code").eq("id", id).maybeSingle());
      await del("promo_codes", id);
      await log("promo.delete", { type: "promo", id, name: s(r?.code) }, "");
    },
    referrals: async () =>
      ((await rpc("admin_referrals")) as Row[]).map((r): Referral => ({
        id: r.id,
        referrerId: r.referrer_id,
        referrerName: s(r.referrer_name),
        referredId: r.referred_id,
        referredName: s(r.referred_name),
        status: r.status,
        discount: n(r.discount_pkr),
        rewardDays: r.reward_days == null ? null : n(r.reward_days),
        at: r.at,
      })),
    referralSettings: async () => {
      const r = await q<Row | null>(
        db.from("app_settings").select("referrals_on, referral_reward_days, referral_discount_pct, referral_max_per_year").eq("id", 1).maybeSingle(),
      );
      return {
        on: r?.referrals_on !== false,
        rewardDays: n(r?.referral_reward_days ?? 30),
        discountPct: n(r?.referral_discount_pct ?? 10),
        maxPerYear: n(r?.referral_max_per_year ?? 12),
      };
    },
    saveReferralSettings: async (v) => {
      const rows = await q(
        db
          .from("app_settings")
          .update({
            referrals_on: v.on,
            referral_reward_days: v.rewardDays,
            referral_discount_pct: v.discountPct,
            referral_max_per_year: v.maxPerYear,
          })
          .eq("id", 1)
          .select("id"),
      );
      if (!rows.length) throw Object.assign(new Error("Only an owner can change invite rewards."), { status: 403 });
      await log(
        "settings.referrals",
        { type: "settings", id: "referrals", name: "Invite rewards" },
        v.on ? `${v.rewardDays} days for the inviter · ${v.discountPct}% off for the new club` : "Switched off",
      );
    },
    // Supabase has no website-video switch: the website always shows it.
    liveSwitches: async () => ({ websiteVideo: true }),
    saveLiveSwitches: async () => {
      throw Object.assign(new Error("The website live video switch needs the API server."), { status: 400 });
    },
    transactions: async () =>
      (await q(db.from("transactions").select("*, clubs(name)").order("created_at", { ascending: false }).limit(LIMIT))).map((r): Transaction => ({
        id: r.id,
        clubId: r.club_id,
        clubName: s(r.clubs?.name),
        direction: r.direction,
        amount: n(r.amount_pkr),
        date: s(r.date),
        category: s(r.category),
        partyName: s(r.party_name),
        method: s(r.method),
        note: s(r.note),
        status: r.status,
        voidReason: s(r.void_reason),
        createdAt: r.created_at,
      })),
    voidTransaction: async (id, reason) => {
      const r = await q<Row[]>(
        db.from("transactions").update({ status: "void", void_reason: reason }).eq("id", id).select("amount_pkr, category, clubs(name)"),
      );
      if (!r.length) throw Object.assign(new Error("Only an owner or billing admin can void entries."), { status: 403 });
      await log("money.void", { type: "transaction", id, name: s(r[0].clubs?.name) }, `PKR ${r[0].amount_pkr} ${r[0].category} · ${reason}`);
    },
    fundGoals: async () =>
      (
        await q(
          db
            .from("fund_goals")
            .select("*, clubs(name), transactions(amount_pkr)")
            .eq("transactions.status", "active")
            .eq("transactions.direction", "in")
            .order("created_at", { ascending: false })
            .limit(LIMIT),
        )
      ).map((g): FundGoal => ({
        id: g.id,
        clubId: g.club_id,
        clubName: s(g.clubs?.name),
        title: s(g.title),
        target: n(g.target_pkr),
        deadline: g.deadline,
        raised: (g.transactions ?? []).reduce((a: number, t: Row) => a + n(t.amount_pkr), 0),
      })),

    announcements: async () =>
      (await q(db.from("announcements").select("*").order("created_at", { ascending: false }))).map((r): Announcement => ({
        id: r.id,
        title: s(r.title),
        body: s(r.body),
        kind: r.kind === "offer" ? "offer" : "news",
        audience: r.audience,
        ownersOnly: !!r.owners_only,
        action: r.action ?? "",
        url: s(r.url),
        promoCode: s(r.promo_code),
        published: !!r.published,
        createdAt: r.created_at,
        sentCount: r.sent_count ?? null,
        sentAt: r.sent_at ?? null,
      })),
    saveAnnouncement: async (a) => {
      const id = await save("announcements", a.id, {
        title: a.title.trim(),
        body: a.body.trim(),
        kind: a.kind,
        audience: a.audience,
        owners_only: a.ownersOnly,
        action: a.action,
        url: a.action === "url" ? a.url.trim() : "",
        promo_code: a.promoCode.trim().toUpperCase(),
        published: a.published,
      });
      await log(
        a.published ? "announcement.publish" : "announcement.save",
        { type: "announcement", id, name: a.title },
        `${a.kind === "offer" ? "Offer" : "News"} for ${a.audience}${a.ownersOnly ? " (owners)" : ""}`,
      );
    },
    announcementReach: async (audience, ownersOnly) => n(await rpc("admin_announcement_reach", { p_audience: audience, p_owners_only: ownersOnly })),
    testAnnouncement: async (a) => {
      await rpc("admin_test_announcement", {
        p_title: a.title,
        p_body: a.body,
        p_kind: a.kind,
        p_action: a.action,
        p_url: a.url.trim(),
        p_code: a.promoCode.trim(),
      });
    },
    deleteAnnouncement: async (id) => {
      const r = await q<Row | null>(db.from("announcements").select("title").eq("id", id).maybeSingle());
      await del("announcements", id);
      await log("announcement.delete", { type: "announcement", id, name: s(r?.title) }, "");
    },
    // Supabase keeps these in its dashboard and its Edge Functions' secrets.
    integrations: null,
    siteSettings: async () => {
      const r = await q<Row | null>(db.from("app_settings").select("apk_url, play_url, app_version, apk_size, updated_at").eq("id", 1).maybeSingle());
      return { apkUrl: s(r?.apk_url), playUrl: s(r?.play_url), appVersion: s(r?.app_version), apkSize: s(r?.apk_size), updatedAt: r?.updated_at ?? null };
    },
    saveSiteSettings: async (v) => {
      const rows = await q(
        db
          .from("app_settings")
          .update({ apk_url: v.apkUrl.trim(), play_url: v.playUrl.trim(), app_version: v.appVersion.trim(), apk_size: v.apkSize.trim() })
          .eq("id", 1)
          .select("id"),
      );
      if (!rows.length) throw Object.assign(new Error("Only an owner can change the website settings."), { status: 403 });
      await log("settings.website", { type: "settings", id: "site", name: "Website and download" }, v.apkUrl);
    },

    supportTickets: async () => ((await rpc("admin_support_tickets")) as Row[]).map(toTicket),
    supportThread: async (id) => toThread(await rpc("admin_support_thread", { p_id: id })),
    supportReply: async (id, body, files, status) =>
      toThread(await rpc("admin_support_reply", { p_id: id, p_body: body, p_files: files, p_status: status ?? null })),
    supportSet: async (id, patch) => toThread(await rpc("admin_support_set", { p_id: id, p_status: patch.status ?? null, p_priority: patch.priority ?? null })),
    supportUpload: async ({ fileKey }, file) => {
      const path = supportFilePath(fileKey, file.name, randomPart());
      const { error } = await db.storage.from("support-files").upload(path, file, { contentType: fileType(file) || undefined, upsert: false });
      if (error) throw Object.assign(new Error(`${file.name}: ${error.message}`), { status: 400 });
      return { path, name: file.name.slice(0, 120) };
    },
    supportFileUrl: async (path) => {
      if (!path) return null;
      const { data } = await db.storage.from("support-files").createSignedUrl(path, 3600);
      return data?.signedUrl ?? null;
    },

    team: async () =>
      ((await rpc("admin_team")) as Row[]).map((r): Admin => ({
        userId: r.user_id,
        email: s(r.email),
        name: s(r.name),
        role: r.role,
        createdAt: r.created_at,
        lastSignInAt: r.last_sign_in_at,
      })),
    addAdmin: (email, role) => rpc("admin_add_admin", { p_email: email, p_role: role }),
    removeAdmin: (userId) => rpc("admin_remove_admin", { p_user: userId }),
    auditLog: async () => {
      const [rows, team] = await Promise.all([
        q(db.from("admin_actions").select("*").order("at", { ascending: false }).limit(1000)),
        rpc("admin_team").catch(() => []),
      ]);
      const names = new Map((team as Row[]).map((t) => [t.user_id, s(t.name) || s(t.email)]));
      return rows.map((r): AdminAction => ({
        id: String(r.id),
        at: r.at,
        actor: names.get(r.actor) ?? "Former admin",
        action: s(r.action),
        targetType: s(r.target_type),
        targetId: s(r.target_id),
        targetName: s(r.target_name),
        summary: s(r.summary),
      }));
    },
    log,
  };
}
