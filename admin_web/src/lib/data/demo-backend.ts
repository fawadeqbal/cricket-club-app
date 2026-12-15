import { format } from "@/lib/format";
import { afterReply, canMove, needsReply, STATUS_LABEL, supportFilePath } from "@/lib/support";

import type { Backend } from "./backend";
import * as D from "./demo";
import * as S from "./demo-site";
import { demoSupportFiles, demoTickets, ticketRow, type DemoTicket } from "./demo-support";
import { promoSummary } from "./promo";
import type { AdminAction, Integrations, SupportFile, SupportThread, TicketStatus, UserDevices } from "./types";

/** A little latency so loading states are real in the demo. */
const later = <T>(v: T, ms = 180) => new Promise<T>((r) => setTimeout(() => r(structuredClone(v)), ms));
const done = () => later(undefined, 250);
const DAY = 86_400_000;
let n = 1000;
const newId = (p: string) => `${p}_${(n++).toString(36)}`;
const now = () => new Date().toISOString();
const clubName = (id: string) => D.demoClubs.find((c) => c.id === id)?.name ?? "";

function log(action: string, targetType: string, targetId: string, targetName: string, summary: string) {
  const row: AdminAction = { id: newId("a"), at: now(), actor: "Fawad Iqbal", action, targetType, targetId, targetName, summary };
  D.demoAudit.unshift(row);
}

function upsert<T extends { id: string }>(list: T[], row: T) {
  const i = list.findIndex((x) => x.id === row.id);
  if (i >= 0) list[i] = { ...list[i], ...row };
  else list.unshift(row);
}

/** Sign-in devices opened so far, so a sign-out sticks until the page reloads. */
const devices: Record<string, UserDevices> = {};

/** Files added in this session, and the blob links handed out (a new tab can open a blob link, not a data: one). */
const uploads: Record<string, SupportFile & { blob: Blob }> = {};
const fileUrls: Record<string, string> = {};

function findTicket(id: string): DemoTicket {
  const t = demoTickets.find((x) => x.id === id);
  if (!t) throw Object.assign(new Error("Ticket not found"), { status: 404 });
  return t;
}
const thread = (t: DemoTicket): SupportThread => {
  const { adminUnread: _unread, ...rest } = t;
  void _unread;
  return rest;
};
const ADMIN = "Fawad Iqbal";
/** Moves a ticket the way support_private.move does: the state, its dates and an event line. */
function move(t: DemoTicket, to: TicketStatus) {
  if (to === t.status) return;
  if (!canMove(t.status, to))
    throw Object.assign(new Error(`A ${STATUS_LABEL[t.status].toLowerCase()} ticket can't be moved to ${STATUS_LABEL[to].toLowerCase()}`), { status: 400 });
  t.status = to;
  t.updatedAt = now();
  if (to === "resolved") t.resolvedAt = now();
  if (to === "closed") t.closedAt = now();
  if (to === "open") t.resolvedAt = t.closedAt = null;
  t.messages.push({ id: newId("msg"), fromAdmin: true, kind: "event", body: to, files: [], at: now(), author: ADMIN });
}

const FB_REDIRECT = "https://api.cricket.fawadiqbal.dev/v1/facebook/oauth";
/** The Integrations page's keys in the demo: secrets kept here only to say whether one is saved. */
const integrations: Integrations = {
  email: { source: "none", host: "", port: 587, secure: false, user: "", from: "", passwordSet: false, updatedAt: null },
  push: { source: "none", projectId: "", clientEmail: "", updatedAt: null },
  facebook: { source: "none", appId: "1834097141073592", secretSet: false, redirectUrl: FB_REDIRECT, updatedAt: null },
};
const integrationSecrets = { email: "", facebook: "" };
const refused = (message: string, status = 422) => Object.assign(new Error(message), { status });

/** Sample data in memory: every action works until the page is reloaded. */
export const demoBackend: Backend = {
  demo: true,
  dashboard: (days) => {
    const d = D.demoDashboard(days);
    d.queues.supportToAnswer = demoTickets.filter(needsReply).length;
    return later(d);
  },
  siteReport: (days) => later(S.demoSiteReport(days)),
  siteVisits: (q) => later(S.demoSiteVisits(q)),
  clubs: () => later(D.demoClubs),
  club: async (id) => {
    const club = D.demoClubs.find((c) => c.id === id);
    if (!club) throw Object.assign(new Error("No club with this id"), { status: 404 });
    return later({
      club,
      members: D.demoMembers.filter((m) => m.clubId === id),
      matches: D.demoMatches.filter((m) => m.clubId === id),
      payments: D.demoPayments.filter((p) => p.clubId === id),
      tournaments: D.demoTournaments.filter((t) => t.clubId === id),
      billing: D.demoBilling.filter((b) => b.clubId === id),
      teams: D.demoTeams.filter((t) => t.clubId === id),
    });
  },
  updateClub: async (id, patch) => {
    Object.assign(
      D.demoClubs.find((c) => c.id === id)!,
      patch,
    );
    log("club.update", "club", id, patch.name, `Name and city: ${patch.name}, ${patch.city}`);
    return done();
  },
  setNotes: async (id, notes) => {
    const c = D.demoClubs.find((x) => x.id === id)!;
    c.notes = notes;
    log("club.notes", "club", id, c.name, notes.slice(0, 120));
    return done();
  },
  setPlan: async (id, plan, expires, note) => {
    const c = D.demoClubs.find((x) => x.id === id)!;
    c.plan = plan;
    c.planExpiresAt = plan === "pro" ? expires : null;
    if (plan === "free" && c.trialEndsAt && c.trialEndsAt > now()) c.trialEndsAt = now();
    D.demoBilling.unshift({ id: newId("b"), clubId: id, clubName: c.name, kind: "plan_changed", amount: 0, note: `${plan} ${note}`.trim(), at: now() });
    log("billing.plan_changed", "club", id, c.name, `${plan} ${note}`.trim());
    return done();
  },
  extendTrial: async (id, days) => {
    const c = D.demoClubs.find((x) => x.id === id)!;
    const base = Math.max(Date.now(), c.trialEndsAt ? Date.parse(c.trialEndsAt) : 0);
    c.trialEndsAt = new Date(base + days * DAY).toISOString();
    D.demoBilling.unshift({ id: newId("b"), clubId: id, clubName: c.name, kind: "trial_extended", amount: 0, note: `${days} days`, at: now() });
    log("billing.trial_extended", "club", id, c.name, `${days} days`);
    return done();
  },
  setStatus: async (id, status, reason) => {
    const c = D.demoClubs.find((x) => x.id === id)!;
    c.status = status;
    log(status === "suspended" ? "club.suspend" : "club.reactivate", "club", id, c.name, reason);
    return done();
  },
  recordPayment: async (id, amount, note) => {
    const c = D.demoClubs.find((x) => x.id === id)!;
    D.demoBilling.unshift({ id: newId("b"), clubId: id, clubName: c.name, kind: "payment", amount, note, at: now() });
    log("billing.payment", "club", id, c.name, `${note} · PKR ${amount}`);
    return done();
  },
  deleteClub: async (id) => {
    const i = D.demoClubs.findIndex((c) => c.id === id);
    log("club.delete", "club", id, D.demoClubs[i].name, "Deleted the club and everything in it");
    D.demoClubs.splice(i, 1);
    return done();
  },

  users: () => later(D.demoUsers(D.demoMembers, D.demoClubs)),
  members: () => later(D.demoMembers),
  saveMember: async (m) => {
    const existing = D.demoMembers.find((x) => x.id === m.id);
    upsert(D.demoMembers, {
      joinedOn: now().slice(0, 10),
      hasAccount: false,
      userId: null,
      email: "",
      ...existing,
      ...m,
      id: m.id ?? newId("mem"),
      clubName: clubName(m.clubId),
    });
    log(m.id ? "member.update" : "member.add", "member", m.id ?? "", m.name, `${clubName(m.clubId)} · ${m.role}`);
    return done();
  },
  deleteMember: async (id) => {
    const i = D.demoMembers.findIndex((x) => x.id === id);
    log("member.delete", "member", id, D.demoMembers[i].name, D.demoMembers[i].clubName);
    D.demoMembers.splice(i, 1);
    return done();
  },
  userDevices: (userId) => {
    devices[userId] ??= D.demoUserDevices(userId);
    return later(devices[userId]);
  },
  signOutDevices: async (userId, name, sessionId) => {
    const d = (devices[userId] ??= D.demoUserDevices(userId));
    const gone = d.sessions.filter((x) => !sessionId || x.id === sessionId);
    d.sessions = d.sessions.filter((x) => !gone.includes(x));
    for (const x of gone) d.history.unshift({ ...x, kind: "signed_out_remote", at: now(), times: 1, byDevice: "admin" });
    log("user.sign_out", "user", userId, name, sessionId ? "Signed out of one device" : `Signed out of every device (${gone.length})`);
    return later(gone.length, 250);
  },

  players: () => later(D.demoPlayers),
  savePlayer: async (p) => {
    const existing = D.demoPlayers.find((x) => x.id === p.id);
    upsert(D.demoPlayers, {
      createdAt: now(),
      ...existing,
      ...p,
      id: p.id ?? newId("pl"),
      clubName: clubName(p.clubId),
      team: D.demoTeams.find((t) => t.id === p.teamId)?.name ?? null,
    });
    log(p.id ? "player.update" : "player.add", "player", p.id ?? "", p.name, clubName(p.clubId));
    return done();
  },
  deletePlayer: async (id) => {
    const i = D.demoPlayers.findIndex((x) => x.id === id);
    log("player.delete", "player", id, D.demoPlayers[i].name, D.demoPlayers[i].clubName);
    D.demoPlayers.splice(i, 1);
    return done();
  },
  teams: () => later(D.demoTeams),
  saveTeam: async (t) => {
    const existing = D.demoTeams.find((x) => x.id === t.id);
    upsert(D.demoTeams, { players: 0, createdAt: now(), ...existing, ...t, id: t.id ?? newId("team"), clubName: clubName(t.clubId) });
    log(t.id ? "team.update" : "team.add", "team", t.id ?? "", t.name, clubName(t.clubId));
    return done();
  },
  deleteTeam: async (id) => {
    const i = D.demoTeams.findIndex((x) => x.id === id);
    log("team.delete", "team", id, D.demoTeams[i].name, D.demoTeams[i].clubName);
    D.demoTeams.splice(i, 1);
    return done();
  },

  matches: () => later(D.demoMatches),
  saveMatch: async (m) => {
    const existing = D.demoMatches.find((x) => x.id === m.id);
    upsert(D.demoMatches, {
      tournament: null,
      scoreA: "",
      scoreB: "",
      streaming: false,
      viewers: 0,
      publicCode: null,
      ...existing,
      ...m,
      id: m.id ?? newId("match"),
      clubName: clubName(m.clubId),
    });
    log(m.id ? "match.update" : "match.add", "match", m.id ?? "", `${m.teamA} v ${m.teamB}`, clubName(m.clubId));
    return done();
  },
  deleteMatch: async (id) => {
    const i = D.demoMatches.findIndex((x) => x.id === id);
    log("match.delete", "match", id, `${D.demoMatches[i].teamA} v ${D.demoMatches[i].teamB}`, D.demoMatches[i].clubName);
    D.demoMatches.splice(i, 1);
    return done();
  },
  tournaments: () => later(D.demoTournaments),
  saveTournament: async (t) => {
    const existing = D.demoTournaments.find((x) => x.id === t.id);
    upsert(D.demoTournaments, { teams: 0, matchesPlayed: 0, matchesTotal: 0, ...existing, ...t, id: t.id ?? newId("tour"), clubName: clubName(t.clubId) });
    log(t.id ? "tournament.update" : "tournament.add", "tournament", t.id ?? "", t.name, clubName(t.clubId));
    return done();
  },
  deleteTournament: async (id) => {
    const i = D.demoTournaments.findIndex((x) => x.id === id);
    log("tournament.delete", "tournament", id, D.demoTournaments[i].name, D.demoTournaments[i].clubName);
    D.demoTournaments.splice(i, 1);
    return done();
  },
  streams: () => later(D.demoStreams),
  stopStream: async (id) => {
    const s = D.demoStreams.find((x) => x.id === id)!;
    s.stopRequested = true;
    log("stream.stop", "stream", id, s.title, "Asked the camera to stop streaming");
    return done();
  },

  payments: () => later(D.demoPayments),
  decidePayment: async (id, approve, reason) => {
    const p = D.demoPayments.find((x) => x.id === id)!;
    const c = D.demoClubs.find((x) => x.id === p.clubId)!;
    p.status = approve ? "approved" : "rejected";
    p.rejectReason = approve ? "" : reason;
    p.decidedAt = now();
    c.pendingPayments = Math.max(0, c.pendingPayments - 1);
    if (approve) {
      const base = c.plan === "pro" && c.planExpiresAt && c.planExpiresAt > now() ? new Date(c.planExpiresAt) : new Date();
      if (p.period === "year") base.setFullYear(base.getFullYear() + 1);
      else base.setMonth(base.getMonth() + 1);
      p.proUntil = base.toISOString();
      c.plan = "pro";
      c.planExpiresAt = p.proUntil;
      D.demoBilling.unshift({
        id: newId("b"),
        clubId: c.id,
        clubName: c.name,
        kind: "payment",
        amount: p.amount,
        note: `Pro ${p.period === "year" ? "yearly" : "monthly"} · ${p.method} · ${p.payerName}`,
        at: now(),
      });
    }
    log(approve ? "billing.payment" : "billing.payment_rejected", "club", c.id, c.name, approve ? `PKR ${p.amount} · ${p.method}` : reason);
    return done();
  },
  receiptUrl: async () => null,
  billing: () => later(D.demoBilling),
  plans: () => later(D.demoPlans),
  savePlan: async (p) => {
    upsert(D.demoPlans, p);
    log("plan.update", "plan", p.id, p.name, `PKR ${p.priceMonth} a month · PKR ${p.priceYear} a year`);
    return done();
  },
  payInfo: () => later(D.demoPayInfo),
  savePayInfo: async (p) => {
    Object.assign(D.demoPayInfo, p);
    log("settings.pay_accounts", "settings", "pay", "Payment accounts", format.count(p.methods.length, "account"));
    return done();
  },
  promoCodes: () => later(D.demoPromos),
  savePromo: async (p) => {
    const code = p.code.trim().toUpperCase();
    if (D.demoPromos.some((x) => x.code === code && x.id !== p.id)) throw Object.assign(new Error(`There is already a code ${code}.`), { status: 409 });
    const existing = D.demoPromos.find((x) => x.id === p.id);
    upsert(D.demoPromos, { used: 0, pending: 0, given: 0, createdAt: now(), ...existing, ...p, code, id: p.id ?? newId("promo") });
    log(p.id ? "promo.update" : "promo.add", "promo", p.id ?? "", code, promoSummary(p));
    return done();
  },
  deletePromo: async (id) => {
    const i = D.demoPromos.findIndex((x) => x.id === id);
    log("promo.delete", "promo", id, D.demoPromos[i].code, "");
    D.demoPromos.splice(i, 1);
    return done();
  },
  referrals: () => later(D.demoReferrals),
  referralSettings: () => later(D.demoReferralSettings),
  saveReferralSettings: async (v) => {
    Object.assign(D.demoReferralSettings, v);
    log("settings.referrals", "settings", "referrals", "Invite rewards", v.on ? `${v.rewardDays} days · ${v.discountPct}% off` : "Switched off");
    return done();
  },
  liveSwitches: () => later(D.demoLiveSwitches),
  saveLiveSwitches: async (v) => {
    Object.assign(D.demoLiveSwitches, v);
    log("settings.live", "settings", "live", "Website live video", v.websiteVideo ? "Switched on for every club" : "Switched off for every club");
    return done();
  },
  transactions: () => later(D.demoTransactions),
  voidTransaction: async (id, reason) => {
    const t = D.demoTransactions.find((x) => x.id === id)!;
    t.status = "void";
    t.voidReason = reason;
    log("money.void", "transaction", id, t.clubName, `PKR ${t.amount} ${t.category} · ${reason}`);
    return done();
  },
  fundGoals: () => later(D.demoGoals),

  announcements: () => later(D.demoAnnouncements),
  saveAnnouncement: async (a) => {
    const existing = D.demoAnnouncements.find((x) => x.id === a.id);
    const sent = a.published && !existing?.published ? { sentCount: a.ownersOnly ? 46 : 184, sentAt: now() } : {};
    upsert(D.demoAnnouncements, { createdAt: now(), sentCount: null, sentAt: null, ...existing, ...a, ...sent, id: a.id ?? newId("an") });
    log(a.published ? "announcement.publish" : "announcement.save", "announcement", a.id ?? "", a.title, `For ${a.audience}`);
    return done();
  },
  deleteAnnouncement: async (id) => {
    const i = D.demoAnnouncements.findIndex((x) => x.id === id);
    log("announcement.delete", "announcement", id, D.demoAnnouncements[i].title, "");
    D.demoAnnouncements.splice(i, 1);
    return done();
  },
  announcementReach: async (audience, ownersOnly) => {
    const per = { all: 184, free: 96, trial: 31, pro: 57 }[audience];
    return later(ownersOnly ? Math.round(per / 4) : per);
  },
  testAnnouncement: async () => done(),
  siteSettings: () => later(D.demoSite),
  saveSiteSettings: async (s) => {
    Object.assign(D.demoSite, s, { updatedAt: now() });
    log("settings.website", "settings", "site", "Website and download", s.apkUrl);
    return done();
  },

  integrations: {
    get: () => later(integrations),
    saveEmail: async (x) => {
      const same = integrations.email.source === "panel" && integrations.email.host === x.host && integrations.email.user === x.user;
      const password = x.password || (same ? integrationSecrets.email : "");
      if (x.user && !password) throw refused("Give the email password.");
      integrationSecrets.email = x.user ? password : "";
      integrations.email = {
        source: "panel",
        host: x.host,
        port: x.port,
        secure: x.secure,
        user: x.user,
        from: x.from,
        passwordSet: !!integrationSecrets.email,
        updatedAt: now(),
      };
      log("integrations.save", "integration", "email", "Email", `${x.host}:${x.port}, sender ${x.from}`);
      return later(integrations);
    },
    savePush: async (text) => {
      let sa: { project_id?: unknown; client_email?: unknown; private_key?: unknown };
      try {
        sa = JSON.parse(text.trim().startsWith("{") ? text : atob(text.trim()));
      } catch {
        throw refused("That isn't a Firebase service account key (not a service account JSON).", 400);
      }
      if (typeof sa.project_id !== "string" || typeof sa.client_email !== "string" || typeof sa.private_key !== "string")
        throw refused("That isn't a Firebase service account key (needs project_id, client_email and private_key).", 400);
      integrations.push = { source: "panel", projectId: sa.project_id, clientEmail: sa.client_email, updatedAt: now() };
      log("integrations.save", "integration", "push", "Push notifications", `Firebase project ${sa.project_id}`);
      return later(integrations);
    },
    saveFacebook: async (x) => {
      const same = integrations.facebook.source === "panel" && integrations.facebook.appId === x.appId;
      const secret = x.appSecret || (same ? integrationSecrets.facebook : "");
      if (!secret) throw refused("Give the app secret.");
      integrationSecrets.facebook = secret;
      integrations.facebook = { source: "panel", appId: x.appId, secretSet: true, redirectUrl: FB_REDIRECT, updatedAt: now() };
      log("integrations.save", "integration", "facebook", "Facebook", `Meta app ${x.appId}`);
      return later(integrations);
    },
    remove: async (kind) => {
      if (integrations[kind].source === "panel") log("integrations.clear", "integration", kind, kind, "Back to the server's settings");
      if (kind === "email")
        integrations.email = { source: "none", host: "", port: 587, secure: false, user: "", from: "", passwordSet: false, updatedAt: null };
      if (kind === "push") integrations.push = { source: "none", projectId: "", clientEmail: "", updatedAt: null };
      if (kind === "facebook")
        integrations.facebook = { source: "none", appId: "1834097141073592", secretSet: false, redirectUrl: FB_REDIRECT, updatedAt: null };
      return later(integrations);
    },
    test: async (kind) => {
      if (integrations[kind].source === "none") throw refused("Not set up yet: save the settings first.");
      return later({ ok: false, error: "This is sample data: nothing was sent." }, 600);
    },
  },

  supportTickets: () => later(demoTickets.map(ticketRow).sort((a, b) => b.lastMessageAt.localeCompare(a.lastMessageAt))),
  supportThread: async (id) => {
    const t = findTicket(id);
    t.adminUnread = 0;
    return later(thread(t));
  },
  supportReply: async (id, body, files, status) => {
    const t = findTicket(id);
    const text = body.trim();
    if (t.status === "closed") throw Object.assign(new Error("Reopen the ticket to reply"), { status: 400 });
    if (!text && !files.length) throw Object.assign(new Error("Write a message or add a file"), { status: 400 });
    if (files.length > 5) throw Object.assign(new Error("Up to 5 files in one message"), { status: 400 });
    const next = afterReply(t.status, status);
    if (next !== t.status && !canMove(t.status, next)) move(t, next); // throws with the database's words
    t.messages.push({
      id: newId("msg"),
      fromAdmin: true,
      kind: "message",
      body: text,
      files: files.map((f) => {
        const u = uploads[f.path];
        if (!u) throw Object.assign(new Error("File not found"), { status: 400 });
        return { path: f.path, name: f.name || u.name, size: u.size, type: u.type };
      }),
      at: now(),
      author: ADMIN,
    });
    t.lastMessageAt = t.updatedAt = now();
    t.adminUnread = 0;
    move(t, next);
    log("support_reply", "ticket", t.id, `#${t.number} ${t.subject}`, (text || "(file)").slice(0, 200));
    return later(thread(t), 250);
  },
  supportSet: async (id, patch) => {
    const t = findTicket(id);
    if (patch.priority && patch.priority !== t.priority) {
      t.priority = patch.priority;
      t.updatedAt = now();
      log("support_priority", "ticket", t.id, `#${t.number} ${t.subject}`, patch.priority);
    }
    if (patch.status && patch.status !== t.status) {
      move(t, patch.status);
      log("support_status", "ticket", t.id, `#${t.number} ${t.subject}`, patch.status);
    }
    return later(thread(t), 250);
  },
  supportUpload: async ({ fileKey }, file) => {
    const path = supportFilePath(fileKey, file.name, Math.random().toString(16).slice(2, 12));
    uploads[path] = { path, name: file.name, size: file.size, type: file.type, blob: file };
    return later({ path, name: file.name }, 150);
  },
  supportFileUrl: async (path) => {
    if (fileUrls[path]) return fileUrls[path];
    const sample = demoSupportFiles[path];
    const blob = uploads[path]?.blob ?? (sample ? new Blob([sample.body], { type: sample.type }) : null);
    if (!blob) return null;
    fileUrls[path] = URL.createObjectURL(blob);
    return later(fileUrls[path], 60);
  },

  team: () => later(D.demoAdmins),
  addAdmin: async (email, role) => {
    D.demoAdmins.push({ userId: newId("u"), email, name: email.split("@")[0], role, createdAt: now(), lastSignInAt: null });
    log("admin.add", "admin", "", email, `Role: ${role}`);
    return done();
  },
  removeAdmin: async (userId) => {
    const i = D.demoAdmins.findIndex((a) => a.userId === userId);
    if (D.demoAdmins[i].role === "owner" && D.demoAdmins.filter((a) => a.role === "owner").length <= 1) throw new Error("There must always be one owner.");
    log("admin.remove", "admin", userId, D.demoAdmins[i].email, "Removed from the admin panel");
    D.demoAdmins.splice(i, 1);
    return done();
  },
  auditLog: () => later(D.demoAudit),
  log: async (action, t, summary) => log(action, t.type, t.id, t.name, summary),
};
