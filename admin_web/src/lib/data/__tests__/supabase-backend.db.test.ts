/**
 * The panel's Supabase code against a real database: the local copy that
 * supabase/tests/run_local.sh builds (every migration plus seed.sql), served
 * by PostgREST the way Supabase serves it. Run with scripts/db-test.sh; skipped
 * otherwise. Goes through every read and write the screens use, as the
 * owner, billing and support roles.
 */
import { createHmac } from "node:crypto";

import { createClient } from "@supabase/supabase-js";
import { beforeAll, describe, expect, it } from "vitest";

import type { Backend } from "../backend";
import { supabaseBackend } from "../supabase-backend";

const PGRST = process.env.DB_TEST_PGRST ?? "";
const SECRET = process.env.DB_TEST_JWT_SECRET ?? "local-only-jwt-secret-for-admin-panel-tests-0123456789";
const PEOPLE = {
  owner: "00000000-0000-0000-0000-0000000000a1",
  billing: "00000000-0000-0000-0000-0000000000a2",
  support: "00000000-0000-0000-0000-0000000000a3",
  club: "00000000-0000-0000-0000-0000000000b1",
};
const BASE = "http://supabase.test";

/** A signed-in session's access token, as Supabase Auth would issue it. */
function token(sub: string) {
  const part = (o: object) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const body = `${part({ alg: "HS256", typ: "JWT" })}.${part({ sub, role: "authenticated", aud: "authenticated", exp: Math.floor(Date.now() / 1000) + 3600 })}`;
  return `${body}.${createHmac("sha256", SECRET).update(body).digest("base64url")}`;
}

function clientAs(who: keyof typeof PEOPLE) {
  const jwt = token(PEOPLE[who]);
  return createClient(BASE, "local-anon-key", {
    accessToken: async () => jwt,
    global: {
      // /rest/v1 → PostgREST; storage only signs receipt links here.
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const url = String(input instanceof Request ? input.url : input);
        if (url.startsWith(`${BASE}/rest/v1`)) return fetch(url.replace(`${BASE}/rest/v1`, PGRST), init);
        if (url.includes("/storage/v1/object/sign/"))
          return Promise.resolve(Response.json({ signedURL: "/object/sign/payment-receipts/receipt.jpg?token=test" }));
        return Promise.resolve(new Response("not here", { status: 404 }));
      },
    },
  });
}
const as = (who: keyof typeof PEOPLE): Backend => supabaseBackend(clientAs(who));

const inAMonth = () => new Date(Date.now() + 30 * 86_400_000).toISOString();

describe.skipIf(!PGRST)("Supabase backend on a local copy of the database", () => {
  let owner: Backend, billing: Backend, support: Backend, club: Backend;
  let lions: string, kings: string;

  beforeAll(async () => {
    [owner, billing, support, club] = [as("owner"), as("billing"), as("support"), as("club")];
    const clubs = await owner.clubs();
    lions = clubs.find((c) => c.name.startsWith("Lahore Lions"))!.id;
    kings = clubs.find((c) => c.name === "Karachi Kings")!.id;
  });

  it("dashboard: counts, queues, daily rows, live viewers", async () => {
    const d = await billing.dashboard(7);
    expect(d.clubs).toMatchObject({ total: 2, pro: 1 });
    expect(d.queues).toMatchObject({ paymentsToCheck: 1, liveNow: 1 });
    expect(d.current.liveViewers).toBe(150);
    expect(d.daily).toHaveLength(7);
    expect(d.daily[0]).toEqual(expect.objectContaining({ day: expect.any(String), matches: expect.any(Number) }));
    expect(d.topCities.map((c) => c.label).sort()).toEqual(["Karachi", "Lahore"]);
  });

  it("clubs: list with owner, invite code and access, and one club's page", async () => {
    const all = await support.clubs();
    const l = all.find((c) => c.id === lions)!;
    expect(l).toMatchObject({ name: "Lahore Lions", city: "Lahore", plan: "pro", status: "active" });
    expect(l.inviteCode).toMatch(/^[A-Z0-9]{4,}$/);
    expect(l.members).toBe(3);
    const page = await support.club(lions);
    expect(page.members.map((m) => m.name)).toEqual(expect.arrayContaining(["Ali Raza", "Usman Tariq"]));
    expect(page.matches).toHaveLength(3);
    expect(page.teams[0]).toMatchObject({ name: "Lions XI", shortName: "LIO", color: "#0f884c", isOwn: true, players: 1 });
    expect(page.tournaments[0]).toMatchObject({ name: "Ramzan Cup", teams: 2, matchesTotal: 1 });
    expect(page.billing.length).toBeGreaterThan(0);
    await expect(support.club("00000000-0000-0000-0000-000000000000")).rejects.toThrow(/No club/);
  });

  it("a club owner gets nothing from the admin functions", async () => {
    await expect(club.dashboard(7)).rejects.toThrow(/Not allowed/);
    expect(await club.streams()).toEqual([]);
    expect(await club.team()).toEqual([]);
    expect(await club.users()).toEqual([]);
  });

  it("users: every account, its clubs and role, with or without a club", async () => {
    const all = await billing.users();
    expect(all).toHaveLength(5);
    const owner = all.find((u) => u.id === PEOPLE.club)!;
    expect(owner).toMatchObject({ email: "club@test.local", isAdmin: false, providers: expect.any(Array) });
    expect(owner.clubs.map((c) => c.clubName).sort()).toEqual(["Karachi Kings", "Lahore Lions"]);
    expect(owner.clubs.every((c) => c.role === "owner" && c.createdIt)).toBe(true);
    expect(all.find((u) => u.email === "new@test.local")!.clubs).toEqual([]);
    expect(all.find((u) => u.id === PEOPLE.owner)!.isAdmin).toBe(true);
  });

  it("club details: rename, notes, suspend, trial, Pro, payment, by role", async () => {
    await support.updateClub(lions, { name: "Lahore Lions CC", city: "Lahore" });
    await expect(billing.updateClub(lions, { name: "Nope", city: "" })).rejects.toThrow(/role can't change/);
    await support.setNotes(kings, "Called on Monday");
    await support.setStatus(kings, "suspended", "Testing");
    expect((await owner.clubs()).find((c) => c.id === kings)).toMatchObject({ status: "suspended", notes: "Called on Monday" });
    await support.setStatus(kings, "active", "");
    await expect(support.setPlan(kings, "pro", inAMonth(), "")).rejects.toThrow(/Not allowed/);
    await billing.extendTrial(kings, 7);
    await billing.setPlan(kings, "pro", inAMonth(), "Gift");
    await billing.setPlan(kings, "free", null, "Back to free");
    await billing.recordPayment(lions, 2500, "Cash · Ahmed");
    const k = (await owner.clubs()).find((c) => c.id === kings)!;
    expect(k.plan).toBe("free");
    expect((await owner.billing()).some((b) => b.kind === "payment" && b.amount === 2500)).toBe(true);
  });

  it("members: add, edit, remove; billing can only look", async () => {
    await support.saveMember({ clubId: lions, name: "Hassan Ali", phone: "03003333333", role: "member", status: "active", monthlyFee: 1500 });
    const m = (await support.members()).find((x) => x.name === "Hassan Ali")!;
    expect(m).toMatchObject({ clubName: "Lahore Lions CC", monthlyFee: 1500, hasAccount: false });
    await support.saveMember({ ...m, role: "scorer", status: "inactive" });
    expect((await support.members()).find((x) => x.id === m.id)).toMatchObject({ role: "scorer", status: "inactive" });
    await expect(billing.saveMember({ ...m, name: "Nope" })).rejects.toThrow(/role can't change/);
    await expect(billing.deleteMember(m.id)).rejects.toThrow(/role can't change/);
    await support.deleteMember(m.id);
    expect((await support.members()).some((x) => x.id === m.id)).toBe(false);
  });

  it("devices: a member's sign-ins, signed out one by one or all at once", async () => {
    // The club owner made the club in the app, so their member row has a sign-in.
    const member = (await support.members()).find((x) => x.userId === PEOPLE.club);
    expect(member).toMatchObject({ hasAccount: true, role: "owner" });
    const d = await support.userDevices(PEOPLE.club);
    if (process.env.DB_TEST_DEVICES) expect(d).not.toBeNull();
    if (d === null) return; // the sign-in security functions aren't in this database's migrations (yet)
    expect(d.sessions).toHaveLength(2);
    await expect(billing.userDevices(PEOPLE.club)).rejects.toThrow(/not allowed/i);
    expect(await support.signOutDevices(PEOPLE.club, "Club Person", d.sessions[0].id)).toBe(1);
    expect((await support.userDevices(PEOPLE.club))!.sessions.map((x) => x.id)).toEqual([d.sessions[1].id]);
    expect(await support.signOutDevices(PEOPLE.club, "Club Person")).toBe(1);
    const after = (await support.userDevices(PEOPLE.club))!;
    expect(after.sessions).toEqual([]);
    expect(after.history.filter((e) => e.kind === "signed_out_remote")).toHaveLength(2);
    expect((await owner.auditLog()).filter((a) => a.action === "user.sign_out")).toHaveLength(2);
  });

  it("teams and players: colours round-trip, players move teams", async () => {
    await support.saveTeam({ clubId: lions, name: "Lions B", shortName: "LIB", color: "#c0392b", isOwn: true });
    const t = (await support.teams()).find((x) => x.name === "Lions B")!;
    expect(t).toMatchObject({ color: "#c0392b", isOwn: true, players: 0 });
    await support.savePlayer({ clubId: lions, name: "Fakhar Zaman", role: "batter", teamId: t.id, phone: "", status: "active" });
    const p = (await support.players()).find((x) => x.name === "Fakhar Zaman")!;
    expect(p).toMatchObject({ team: "Lions B", role: "batter" });
    await support.savePlayer({ ...p, role: "", teamId: null, status: "inactive" });
    expect((await support.players()).find((x) => x.id === p.id)).toMatchObject({ team: null, role: "", status: "inactive" });
    await expect(billing.deletePlayer(p.id)).rejects.toThrow(/role can't change/);
    await support.deletePlayer(p.id);
    await support.saveTeam({ ...t, color: "#00ff00" });
    expect((await support.teams()).find((x) => x.id === t.id)?.color).toBe("#00ff00");
    await support.deleteTeam(t.id);
    expect((await support.teams()).some((x) => x.id === t.id)).toBe(false);
  });

  it("matches: scores from the public card, streaming and viewers, add, edit, delete", async () => {
    const all = await support.matches();
    const live = all.find((m) => m.status === "live")!;
    expect(live).toMatchObject({ scoreA: "120/4 (15.2)", streaming: true, viewers: 120, tournament: "Ramzan Cup" });
    expect(live.publicCode).toBeTruthy();
    await support.saveMatch({
      clubId: lions,
      teamA: "Lions XI",
      teamB: "Johar Town",
      format: "T20",
      overs: 20,
      ballType: "tape",
      venue: "",
      startsAt: inAMonth(),
      status: "upcoming",
      result: "",
      isPublic: true,
      kind: "match",
    });
    const m = (await support.matches()).find((x) => x.teamB === "Johar Town")!;
    await support.saveMatch({ ...m, venue: "Model Town ground", isPublic: false, overs: 10, format: "T10" });
    expect((await support.matches()).find((x) => x.id === m.id)).toMatchObject({ venue: "Model Town ground", isPublic: false, overs: 10 });
    await expect(billing.saveMatch({ ...m, venue: "Nope" })).rejects.toThrow(/role can't change/);
    await support.deleteMatch(m.id);
    expect((await support.matches()).some((x) => x.id === m.id)).toBe(false);
  });

  it("tournaments: counts, edit keeps the format, add, delete", async () => {
    const cup = (await billing.tournaments()).find((t) => t.name === "Ramzan Cup")!;
    expect(cup).toMatchObject({ teams: 2, matchesTotal: 1, matchesPlayed: 0, format: "groups_knockout" });
    await support.saveTournament({ ...cup, name: "Ramzan Cup 2026", format: "knockout", entryFee: 5000 });
    expect((await support.tournaments()).find((t) => t.id === cup.id)).toMatchObject({ name: "Ramzan Cup 2026", format: "groups_knockout", entryFee: 5000 });
    await support.saveTournament({
      clubId: lions,
      name: "Night Cup",
      format: "ipl",
      overs: 8,
      ballType: "tape",
      startDate: "2027-01-05",
      entryFee: 0,
      isPublic: false,
      organiserName: "",
    });
    const night = (await support.tournaments()).find((t) => t.name === "Night Cup")!;
    expect(night.format).toBe("ipl");
    await support.deleteTournament(night.id);
    expect((await support.tournaments()).some((t) => t.id === night.id)).toBe(false);
  });

  it("streams: camera, viewers, stop (not billing)", async () => {
    const [s] = await billing.streams();
    expect(s).toMatchObject({ state: "live", device: "Galaxy A54", battery: 71, relayState: "sending", viewers: 120, peak: 150, stopRequested: false });
    expect(JSON.stringify(s)).not.toContain("secret");
    await expect(billing.stopStream(s.id)).rejects.toThrow(/Not allowed/);
    await support.stopStream(s.id);
    expect((await owner.streams())[0].stopRequested).toBe(true);
  });

  it("payments: pending one, receipt link, approve once", async () => {
    const [p] = await billing.payments();
    expect(p).toMatchObject({ status: "pending", amount: 999, clubName: "Karachi Kings", period: "month" });
    expect(await billing.receiptUrl(p.receiptPath)).toContain("token=");
    await expect(support.decidePayment(p.id, true, "")).rejects.toThrow(/Not allowed/);
    await billing.decidePayment(p.id, true, "");
    expect((await billing.payments())[0].status).toBe("approved");
    expect((await owner.clubs()).find((c) => c.id === kings)?.plan).toBe("pro");
    await expect(billing.decidePayment(p.id, false, "late")).rejects.toThrow(/already/);
  });

  it("support: a ticket from the app, read, answered, moved along and reopened by any admin", async () => {
    const { data: opened, error } = await clientAs("club").rpc("support_open", {
      p_subject: "Can't go live",
      p_body: "The Go live button stays grey.",
      p_category: "live",
      p_club: lions,
    });
    expect(error).toBeNull();
    const id = (opened as { id: string }).id;
    const row = (await billing.supportTickets()).find((t) => t.id === id)!;
    expect(row).toMatchObject({ status: "open", source: "app", category: "live", clubId: lions, adminUnread: 1, messages: 1, lastFrom: "user" });
    expect(row.clubName).toMatch(/Lahore Lions/);
    expect(row.preview).toBe("The Go live button stays grey.");
    expect(row.number).toBeGreaterThan(0);
    expect((await billing.dashboard(7)).queues.supportToAnswer).toBeGreaterThanOrEqual(1);
    expect(await club.supportTickets()).toEqual([]);

    const t = await support.supportThread(id);
    expect(t).toMatchObject({ subject: "Can't go live", status: "open", clubId: lions, fileKey: expect.stringMatching(/^[0-9a-f-]{36}$/) });
    expect(t.messages[0]).toMatchObject({ kind: "message", fromAdmin: false, body: "The Go live button stays grey.", files: [] });
    expect((await support.supportTickets()).find((x) => x.id === id)!.adminUnread).toBe(0);

    let r = await support.supportReply(id, "Please update the camera phone.", []);
    expect(r.status).toBe("waiting_on_user");
    expect(r.messages.slice(-2).map((m) => [m.kind, m.fromAdmin, m.body])).toEqual([
      ["message", true, "Please update the camera phone."],
      ["event", true, "waiting_on_user"],
    ]);
    r = await billing.supportSet(id, { priority: "urgent" });
    expect(r.priority).toBe("urgent");
    r = await support.supportReply(id, "Sorted.", [], "resolved");
    expect(r.status).toBe("resolved");
    expect(r.resolvedAt).toBeTruthy();
    await expect(support.supportSet(id, { status: "in_progress" })).rejects.toThrow(/can't be moved/);
    r = await owner.supportSet(id, { status: "closed" });
    expect(r.closedAt).toBeTruthy();
    await expect(support.supportReply(id, "One more thing", [])).rejects.toThrow(/Reopen the ticket/);
    r = await support.supportSet(id, { status: "open" });
    expect(r).toMatchObject({ status: "open", resolvedAt: null, closedAt: null });
    expect(await support.supportFileUrl(`t/${r.fileKey}/x.png`)).toContain("token=");
    const actions = (await owner.auditLog()).filter((a) => a.targetId === id).map((a) => a.action);
    expect(actions).toEqual(expect.arrayContaining(["support_reply", "support_priority", "support_status"]));
  });

  it("plans, payment accounts and the download link: owner only", async () => {
    const plans = await billing.plans();
    const pro = plans.find((p) => p.id === "pro")!;
    expect(pro.clubs).toBe(2);
    await expect(billing.savePlan({ ...pro, priceMonth: 1 })).rejects.toThrow();
    await owner.savePlan({ ...pro, priceMonth: 1099, trialDays: 10 });
    expect((await owner.plans()).find((p) => p.id === "pro")).toMatchObject({ priceMonth: 1099, trialDays: 10 });

    const pay = {
      methods: [{ kind: "easypaisa", title: "Easypaisa", accountName: "Fawad", accountNumber: "03001234567" }],
      note: "Use your club name",
      whatsapp: "03001234567",
    };
    await expect(support.savePayInfo(pay)).rejects.toThrow(/owner/);
    await owner.savePayInfo(pay);
    expect(await billing.payInfo()).toEqual(pay);

    const site = { apkUrl: "https://example.com/app.apk", playUrl: "", appVersion: "1.2.0", apkSize: "60 MB" };
    await expect(billing.saveSiteSettings(site)).rejects.toThrow(/owner/);
    await owner.saveSiteSettings(site);
    expect(await support.siteSettings()).toMatchObject(site);
  });

  it("club money: ledger, void (billing, not support), fund goals", async () => {
    const tx = await support.transactions();
    expect(tx).toHaveLength(3);
    const out = tx.find((t) => t.direction === "out")!;
    await expect(support.voidTransaction(out.id, "x")).rejects.toThrow(/void/);
    await billing.voidTransaction(out.id, "Entered twice");
    expect((await billing.transactions()).find((t) => t.id === out.id)).toMatchObject({ status: "void", voidReason: "Entered twice" });
    // Only money in that is still active counts towards a goal.
    expect(await billing.fundGoals()).toEqual([expect.objectContaining({ title: "New kit", target: 50000, raised: 2500 })]);
    const gift = tx.find((t) => t.note === "For the kit")!;
    await billing.voidTransaction(gift.id, "Bounced");
    expect(await billing.fundGoals()).toEqual([expect.objectContaining({ raised: 0 })]);
  });

  it("announcements: draft, publish, delete (support yes, billing no)", async () => {
    const draft = { kind: "news", ownersOnly: false, action: "", url: "", promoCode: "" } as const;
    await support.saveAnnouncement({ ...draft, title: "Ramzan offer", body: "Pro at half price", audience: "free", published: false });
    const a = (await support.announcements()).find((x) => x.title === "Ramzan offer")!;
    expect(a.sentCount).toBeNull();
    await support.saveAnnouncement({ ...a, published: true });
    expect((await billing.announcements()).find((x) => x.id === a.id)?.published).toBe(true);
    expect((await support.announcements()).find((x) => x.id === a.id)?.sentCount).toBeGreaterThanOrEqual(0);
    await expect(billing.saveAnnouncement({ ...draft, title: "x", body: "y", audience: "all", published: false })).rejects.toThrow();
    await support.deleteAnnouncement(a.id);
    expect((await support.announcements()).some((x) => x.id === a.id)).toBe(false);
  });

  it("offers: a button, a code, owners only, the reach and a test to yourself", async () => {
    const offer = {
      title: "Eid offer",
      body: "20% off a year of Pro.",
      kind: "offer",
      audience: "all",
      ownersOnly: true,
      action: "pro",
      url: "",
      promoCode: "eid20",
      published: false,
    } as const;
    expect(await support.announcementReach("all", true)).toBeGreaterThan(0);
    expect(await support.announcementReach("all", false)).toBeGreaterThanOrEqual(await support.announcementReach("all", true));
    await support.saveAnnouncement(offer);
    const a = (await support.announcements()).find((x) => x.title === "Eid offer")!;
    expect(a).toMatchObject({ kind: "offer", ownersOnly: true, action: "pro", promoCode: "EID20" });
    await expect(support.saveAnnouncement({ ...offer, action: "url", url: "javascript:alert(1)" })).rejects.toThrow();
    await support.testAnnouncement({ ...offer, action: "url", url: "https://cricket.fawadiqbal.dev/" });
    await expect(billing.testAnnouncement(offer)).rejects.toThrow();
    await support.deleteAnnouncement(a.id);
  });

  it("admins: list, add, refuse to lose the last owner, remove", async () => {
    expect((await billing.team()).map((a) => a.role).sort()).toEqual(["billing", "owner", "support"]);
    await expect(support.addAdmin("club@test.local", "support")).rejects.toThrow(/owner/);
    await owner.addAdmin("club@test.local", "support");
    const added = (await owner.team()).find((a) => a.email === "club@test.local")!;
    expect(added).toMatchObject({ role: "support", name: "Club Person" });
    await expect(owner.addAdmin("owner@test.local", "billing")).rejects.toThrow(/one owner/);
    await owner.removeAdmin(added.userId);
    expect(await owner.team()).toHaveLength(3);
  });

  it("audit log: every change above, with who did it", async () => {
    const log = await billing.auditLog();
    const actions = new Set(log.map((a) => a.action));
    for (const a of [
      "club.update",
      "club.suspend",
      "club.reactivate",
      "member.add",
      "member.update",
      "member.delete",
      "team.add",
      "player.add",
      "match.add",
      "match.delete",
      "tournament.update",
      "stream.stop",
      "billing.payment",
      "money.void",
      "announcement.publish",
      "admin.add",
      "admin.remove",
      "settings.website",
    ])
      expect(actions, a).toContain(a);
    expect(log.find((a) => a.action === "stream.stop")?.actor).toBe("Support Person");
  });

  it("deleting a club: owner only, takes everything with it", async () => {
    await expect(support.deleteClub(kings)).rejects.toThrow(/owner/);
    await owner.deleteClub(kings);
    expect((await owner.clubs()).map((c) => c.id)).toEqual([lions]);
    expect((await owner.payments()).some((p) => p.clubId === kings)).toBe(false);
    expect((await owner.auditLog())[0]).toMatchObject({ action: "club.delete", targetName: "Karachi Kings" });
  });
});
