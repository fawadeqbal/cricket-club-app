/**
 * The panel's NestJS API code (api-backend.ts) against the real API in
 * backend/, on its own throwaway database. Run with scripts/api-test.sh, which
 * migrates, adds three admins (owner, billing, support) and a club owner, and
 * starts the API; skipped otherwise. Goes through every read and write the
 * screens use, as each role, and checks the API refuses what a role may not do.
 */
import { beforeAll, describe, expect, it } from "vitest";

import { apiBackend } from "../api-backend";
import { type ApiClient, createApiClient } from "../api-client";
import type { Backend } from "../backend";

const URL_ = process.env.API_TEST_URL ?? "";
const PASSWORD = "panel-test-pass";
const PEOPLE = {
  owner: "00000000-0000-4000-8000-0000000000a1",
  billing: "00000000-0000-4000-8000-0000000000a2",
  support: "00000000-0000-4000-8000-0000000000a3",
  club: "00000000-0000-4000-8000-0000000000b1",
};

/** A signed-in client: password sign-in (the test accounts have one), tokens kept in memory. */
async function clientAs(who: keyof typeof PEOPLE): Promise<ApiClient> {
  const res = await fetch(`${URL_}/v1/auth/password`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ email: `${who}@test.local`, password: PASSWORD, device: { name: `Test ${who}`, platform: "web" } }),
  });
  if (!res.ok) throw new Error(`sign-in ${who}: ${res.status} ${await res.text()}`);
  const p = await res.json();
  const m = new Map<string, string>([
    [
      "cricket-admin-api-auth",
      JSON.stringify({ accessToken: p.accessToken, refreshToken: p.refreshToken, expiresAt: Date.now() + p.expiresIn * 1000, sessionId: p.sessionId }),
    ],
  ]);
  return createApiClient({
    baseUrl: URL_,
    storage: { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => void m.set(k, v), removeItem: (k) => void m.delete(k) },
  });
}

const inAMonth = () => new Date(Date.now() + 30 * 86_400_000).toISOString();
// The smallest PNG there is (1×1), as a receipt photo.
const PNG = Uint8Array.from(atob("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="), (c) => c.charCodeAt(0));

describe.skipIf(!URL_)("NestJS API backend against the real API", () => {
  let owner: Backend, billing: Backend, support: Backend;
  let clubApi: ApiClient;
  let lions: string, kings: string, paymentId: string;

  beforeAll(async () => {
    const [o, b, s, c] = await Promise.all([clientAs("owner"), clientAs("billing"), clientAs("support"), clientAs("club")]);
    [owner, billing, support] = [apiBackend(o), apiBackend(b), apiBackend(s)];
    clubApi = c;

    // What a club owner makes in the app: two clubs, a member, a team with a player, a match, a tournament, money, a Pro payment.
    lions = (await c.post<{ id: string }>("/clubs", { name: "Lahore Lions", city: "Lahore", ownerName: "Club Person" })).id;
    kings = (await c.post<{ id: string }>("/clubs", { name: "Karachi Kings", city: "Karachi", ownerName: "Club Person" })).id;
    await c.post(`/clubs/${lions}/members`, { name: "Ali Raza", phone: "03001111111", role: "member", monthlyFee: 1000 });
    const team = await c.post<{ id: string }>(`/clubs/${lions}/teams`, { name: "Lions XI", shortName: "LIO", color: 0xff0f884c, isOwn: true });
    await c.post(`/clubs/${lions}/players`, { name: "Babar", role: "batter", teamId: team.id });
    await c.post(`/clubs/${lions}/matches`, {
      teamA: "Lions XI",
      teamB: "Tigers",
      format: "T20",
      overs: 20,
      ballType: "tape",
      startsAt: inAMonth(),
      status: "upcoming",
      isPublic: true,
    });
    await c.post(`/clubs/${lions}/tournaments`, { name: "Ramzan Cup", format: "league", overs: 10, ballType: "tape", startDate: "2027-01-01" });
    await c.post(`/clubs/${lions}/transactions`, { direction: "out", amountPkr: 800, category: "balls" });
    const form = new FormData();
    form.append("file", new Blob([PNG], { type: "image/png" }), "receipt.png");
    const receipt = (await (await c.send("POST", `/clubs/${kings}/billing/receipts`, { body: form })).json()) as { path: string };
    paymentId = (
      await c.post<{ id: string }>(`/clubs/${kings}/billing/payments`, {
        period: "month",
        payerName: "Club Person",
        payerNumber: "03001234567",
        method: "easypaisa",
        receiptPath: receipt.path,
      })
    ).id;
  });

  it("dashboard: counts, queues, daily rows", async () => {
    const d = await billing.dashboard(7);
    expect(d.clubs.total).toBe(2);
    expect(d.queues.paymentsToCheck).toBe(1);
    expect(d.daily).toHaveLength(7);
    expect(typeof d.mrr).toBe("number");
    expect(d.topCities.map((c) => c.label).sort()).toEqual(["Karachi", "Lahore"]);
  });

  it("clubs: list with owner and invite code, and one club's page", async () => {
    const l = (await support.clubs()).find((c) => c.id === lions)!;
    expect(l).toMatchObject({ name: "Lahore Lions", city: "Lahore", ownerName: "Club Person", ownerEmail: "club@test.local", status: "active", moneyOut: 800 });
    expect(l.inviteCode).toMatch(/^[A-Z0-9]{4,}$/);
    const page = await support.club(lions);
    expect(page.members.map((m) => m.name)).toEqual(expect.arrayContaining(["Ali Raza"]));
    expect(page.teams[0]).toMatchObject({ name: "Lions XI", shortName: "LIO", color: "#0f884c", isOwn: true, players: 1 });
    expect(page.tournaments[0]).toMatchObject({ name: "Ramzan Cup" });
    expect(page.matches).toHaveLength(1);
    await expect(support.club("00000000-0000-4000-8000-000000000000")).rejects.toMatchObject({ status: 404 });
  });

  it("a club owner can't use the admin routes", async () => {
    const asClub = apiBackend(clubApi);
    await expect(asClub.dashboard(7)).rejects.toMatchObject({ status: 403 });
    await expect(asClub.users()).rejects.toMatchObject({ status: 403 });
  });

  it("users: every account with its clubs", async () => {
    const all = await billing.users();
    const c = all.find((u) => u.id === PEOPLE.club)!;
    expect(c).toMatchObject({ email: "club@test.local", isAdmin: false });
    expect(c.clubs.map((x) => x.clubName).sort()).toEqual(["Karachi Kings", "Lahore Lions"]);
    expect(all.find((u) => u.id === PEOPLE.owner)!.isAdmin).toBe(true);
  });

  it("club details: rename, notes, suspend, trial, Pro, payment, by role", async () => {
    await support.updateClub(lions, { name: "Lahore Lions CC", city: "Lahore" });
    await expect(billing.updateClub(lions, { name: "Nope", city: "" })).rejects.toMatchObject({ status: 403 });
    await support.setNotes(kings, "Called on Monday");
    await support.setStatus(kings, "suspended", "Testing");
    expect((await owner.clubs()).find((c) => c.id === kings)).toMatchObject({ status: "suspended", notes: "Called on Monday" });
    await support.setStatus(kings, "active", "");
    await expect(support.setPlan(kings, "pro", inAMonth(), "")).rejects.toMatchObject({ status: 403 });
    await billing.extendTrial(kings, 7);
    await billing.setPlan(kings, "pro", inAMonth(), "Gift");
    await billing.setPlan(kings, "free", null, "Back to free");
    await billing.recordPayment(lions, 2500, "Cash · Ahmed");
    expect((await owner.clubs()).find((c) => c.id === kings)!.plan).toBe("free");
    expect((await owner.billing()).some((b) => b.kind === "payment" && b.amount === 2500)).toBe(true);
  });

  it("members: add, edit, remove; billing can only look", async () => {
    await support.saveMember({ clubId: lions, name: "Hassan Ali", phone: "03003333333", role: "member", status: "active", monthlyFee: 1500 });
    const m = (await support.members()).find((x) => x.name === "Hassan Ali")!;
    expect(m).toMatchObject({ clubName: "Lahore Lions CC", monthlyFee: 1500, hasAccount: false });
    await support.saveMember({ ...m, role: "scorer", status: "inactive" });
    expect((await support.members()).find((x) => x.id === m.id)).toMatchObject({ role: "scorer", status: "inactive" });
    await expect(billing.saveMember({ ...m, name: "Nope" })).rejects.toMatchObject({ status: 403 });
    await support.deleteMember(m.id);
    expect((await support.members()).some((x) => x.id === m.id)).toBe(false);
  });

  it("devices: a person's sign-ins, signed out", async () => {
    const phone = await clientAs("club"); // a second device
    const d = (await support.userDevices(PEOPLE.club))!;
    expect(d.sessions).toHaveLength(2);
    expect(d.history.length).toBeGreaterThanOrEqual(2);
    await expect(billing.userDevices(PEOPLE.club)).rejects.toMatchObject({ status: 403 });
    expect(await support.signOutDevices(PEOPLE.club, "Club Person", phone.tokens()!.sessionId)).toBe(1);
    // That device's next request is refused at once; the other one keeps working.
    await expect(phone.get("/me")).rejects.toMatchObject({ status: 401 });
    expect(phone.signedIn()).toBe(false);
    expect((await support.userDevices(PEOPLE.club))!.sessions.map((x) => x.id)).toEqual([clubApi.tokens()!.sessionId]);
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
    await expect(billing.deletePlayer(p.id)).rejects.toMatchObject({ status: 403 });
    await support.deletePlayer(p.id);
    await support.saveTeam({ ...t, color: "#00ff00" });
    expect((await support.teams()).find((x) => x.id === t.id)?.color).toBe("#00ff00");
    await support.deleteTeam(t.id);
    expect((await support.teams()).some((x) => x.id === t.id)).toBe(false);
  });

  it("matches: add, edit, delete", async () => {
    const base = {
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
    } as const;
    await support.saveMatch(base);
    const m = (await support.matches()).find((x) => x.teamB === "Johar Town")!;
    expect(m.publicCode).toBeTruthy();
    await support.saveMatch({ ...m, venue: "Model Town ground", isPublic: false, overs: 10, format: "T10" });
    expect((await support.matches()).find((x) => x.id === m.id)).toMatchObject({ venue: "Model Town ground", isPublic: false, overs: 10 });
    await expect(billing.saveMatch({ ...m, venue: "Nope" })).rejects.toMatchObject({ status: 403 });
    await support.deleteMatch(m.id);
    expect((await support.matches()).some((x) => x.id === m.id)).toBe(false);
  });

  it("tournaments: edit keeps the format, add, delete", async () => {
    const cup = (await billing.tournaments()).find((t) => t.name === "Ramzan Cup")!;
    expect(cup.format).toBe("league");
    await support.saveTournament({ ...cup, name: "Ramzan Cup 2026", format: "knockout", entryFee: 5000 });
    expect((await support.tournaments()).find((t) => t.id === cup.id)).toMatchObject({ name: "Ramzan Cup 2026", format: "league", entryFee: 5000 });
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

  it("streams: an empty list with no cameras", async () => {
    expect(await billing.streams()).toEqual([]);
  });

  it("payments: pending one, receipt photo, approve once (billing, not support)", async () => {
    const p = (await billing.payments()).find((x) => x.id === paymentId)!;
    expect(p).toMatchObject({ status: "pending", clubName: "Karachi Kings", period: "month" });
    // URL.createObjectURL makes a blob: link in the browser and in Node.
    expect(await billing.receiptUrl(p)).toMatch(/^blob:/);
    await expect(support.decidePayment(p.id, true, "")).rejects.toMatchObject({ status: 403 });
    await billing.decidePayment(p.id, true, "");
    expect((await billing.payments()).find((x) => x.id === paymentId)!.status).toBe("approved");
    expect((await owner.clubs()).find((c) => c.id === kings)?.plan).toBe("pro");
    await expect(billing.decidePayment(p.id, false, "late")).rejects.toThrow();
  });

  it("support: a ticket from the app, read, answered with a file, moved along", async () => {
    const opened = await clubApi.post<{ id: string }>("/support/tickets", { subject: "Can't go live", body: "The Go live button stays grey.", clubId: lions });
    const row = (await support.supportTickets()).find((t) => t.id === opened.id)!;
    expect(row).toMatchObject({ status: "open", source: "app", adminUnread: 1, messages: 1, lastFrom: "user", preview: "The Go live button stays grey." });
    expect((await owner.dashboard(7)).queues.supportToAnswer).toBeGreaterThanOrEqual(1);

    const t = await support.supportThread(opened.id);
    expect(t.messages[0]).toMatchObject({ kind: "message", fromAdmin: false, body: "The Go live button stays grey." });
    const up = await support.supportUpload(t, new File(["steps"], "steps.txt", { type: "text/plain" }));
    expect(up.path.startsWith(`t/${t.fileKey}/`)).toBe(true);
    let r = await support.supportReply(opened.id, "Please update the camera phone.", [up]);
    expect(r.status).toBe("waiting_on_user");
    expect(r.messages.find((m) => m.fromAdmin && m.kind === "message")!.files[0]).toMatchObject({ path: up.path, name: "steps.txt" });
    expect(await support.supportFileUrl(up.path)).toMatch(/^blob:/);
    r = await support.supportSet(opened.id, { priority: "urgent" });
    expect(r.priority).toBe("urgent");
    r = await support.supportReply(opened.id, "Sorted.", [], "resolved");
    expect(r.status).toBe("resolved");
  });

  it("plans, payment accounts, invite rewards and the download link: owner only", async () => {
    const pro = (await billing.plans()).find((p) => p.id === "pro")!;
    await expect(billing.savePlan({ ...pro, priceMonth: 1 })).rejects.toMatchObject({ status: 403 });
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

    await owner.saveReferralSettings({ on: true, rewardDays: 15, discountPct: 5, maxPerYear: 6 });
    expect(await support.referralSettings()).toEqual({ on: true, rewardDays: 15, discountPct: 5, maxPerYear: 6 });
    expect(await support.referrals()).toEqual([]);

    const site = { apkUrl: "https://example.com/app.apk", playUrl: "", appVersion: "1.2.0", apkSize: "60 MB" };
    await expect(billing.saveSiteSettings(site)).rejects.toMatchObject({ status: 403 });
    await owner.saveSiteSettings(site);
    expect(await support.siteSettings()).toMatchObject(site);
  });

  it("promo codes: add, edit, delete (billing)", async () => {
    const promo = {
      code: "eid20",
      kind: "percent",
      value: 20,
      appliesTo: "both",
      firstPaymentOnly: false,
      maxUses: null,
      expiresAt: null,
      active: true,
      note: "",
    } as const;
    await expect(support.savePromo(promo)).rejects.toMatchObject({ status: 403 });
    await billing.savePromo(promo);
    const p = (await billing.promoCodes()).find((x) => x.code === "EID20")!;
    expect(p).toMatchObject({ kind: "percent", value: 20, used: 0 });
    await billing.savePromo({ ...p, value: 25 });
    expect((await billing.promoCodes()).find((x) => x.id === p.id)?.value).toBe(25);
    await billing.deletePromo(p.id);
    expect((await billing.promoCodes()).some((x) => x.id === p.id)).toBe(false);
  });

  it("club money: ledger and void (billing, not support), fund goals", async () => {
    const out = (await support.transactions()).find((t) => t.direction === "out")!;
    expect(out).toMatchObject({ amount: 800, category: "balls", clubName: "Lahore Lions CC" });
    await expect(support.voidTransaction(out.id, "x")).rejects.toMatchObject({ status: 403 });
    await billing.voidTransaction(out.id, "Entered twice");
    expect((await billing.transactions()).find((t) => t.id === out.id)).toMatchObject({ status: "void", voidReason: "Entered twice" });
    expect(await billing.fundGoals()).toEqual([]);
  });

  it("announcements: draft, publish, reach, test, delete (support yes, billing no)", async () => {
    const draft = {
      kind: "offer",
      ownersOnly: true,
      action: "pro",
      url: "",
      promoCode: "eid20",
      title: "Eid offer",
      body: "20% off",
      audience: "all",
      published: false,
    } as const;
    await support.saveAnnouncement(draft);
    const a = (await support.announcements()).find((x) => x.title === "Eid offer")!;
    expect(a).toMatchObject({ promoCode: "EID20", ownersOnly: true, sentCount: null });
    await support.saveAnnouncement({ ...a, published: true });
    expect((await billing.announcements()).find((x) => x.id === a.id)?.published).toBe(true);
    expect(await support.announcementReach("all", true)).toBeGreaterThan(0);
    await support.testAnnouncement(draft);
    await expect(billing.testAnnouncement(draft)).rejects.toMatchObject({ status: 403 });
    await expect(billing.saveAnnouncement({ ...draft, title: "x" })).rejects.toMatchObject({ status: 403 });
    await support.deleteAnnouncement(a.id);
    expect((await support.announcements()).some((x) => x.id === a.id)).toBe(false);
  });

  it("admins: list, add, refuse to lose the last owner, remove", async () => {
    expect((await billing.team()).map((a) => a.role).sort()).toEqual(["billing", "owner", "support"]);
    await expect(support.addAdmin("club@test.local", "support")).rejects.toMatchObject({ status: 403 });
    await owner.addAdmin("club@test.local", "support");
    const added = (await owner.team()).find((a) => a.email === "club@test.local")!;
    expect(added).toMatchObject({ role: "support", name: "Club Person" });
    await expect(owner.addAdmin("owner@test.local", "billing")).rejects.toThrow(/one owner/);
    await owner.removeAdmin(added.userId);
    expect(await owner.team()).toHaveLength(3);
  });

  it("marketing site: the report and the visits list", async () => {
    const r = await support.siteReport(7);
    expect(r.days).toBe(7);
    expect(r.daily.length).toBeGreaterThan(0);
    const v = await support.siteVisits({ days: 7, page: 1, pageSize: 10 });
    expect(v).toMatchObject({ page: 1, pageSize: 10, total: 0 });
  });

  it("integrations: owner only, and the secrets never come back", async () => {
    await expect(billing.integrations!.get()).rejects.toMatchObject({ status: 403 });
    await expect(support.integrations!.remove("email")).rejects.toMatchObject({ status: 403 });
    const api = owner.integrations!;
    expect((await api.get()).email.source).toBe("none");

    const smtp = { host: "127.0.0.1", port: 9, secure: false, user: "mailer@test.local", from: "Club <mailer@test.local>" };
    const saved = await api.saveEmail({ ...smtp, password: "smtp-secret" });
    expect(saved.email).toMatchObject({ source: "panel", host: "127.0.0.1", port: 9, passwordSet: true });
    expect(JSON.stringify(saved)).not.toContain("smtp-secret");
    // Nothing listens on port 9: the test button says why.
    const sent = await api.test("email", "someone@test.local");
    expect(sent.ok).toBe(false);
    expect(sent.error).toMatch(/ECONNREFUSED/);
    // The same account keeps its password; a bad key file and a missing secret are refused.
    expect((await api.saveEmail(smtp)).email.passwordSet).toBe(true);
    await expect(api.savePush("not a key")).rejects.toMatchObject({ status: 400 });
    await expect(api.saveFacebook({ appId: "123456" })).rejects.toMatchObject({ status: 422 });
    const fb = await api.saveFacebook({ appId: "123456", appSecret: "fb-secret" });
    expect(fb.facebook).toMatchObject({ source: "panel", appId: "123456", secretSet: true, redirectUrl: expect.stringMatching(/\/v1\/facebook\/oauth$/) });
    expect(JSON.stringify(fb)).not.toContain("fb-secret");

    expect((await api.remove("email")).email.source).toBe("none");
    expect((await api.remove("facebook")).facebook).toMatchObject({ source: "none", secretSet: false });
  });

  it("audit log: the changes above, with who did them", async () => {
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
      "money.void",
      "announcement.publish",
      "admin.add",
      "admin.remove",
      "settings.website",
      "user.sign_out",
    ])
      expect(actions, a).toContain(a);
    expect(log.find((a) => a.action === "club.update")?.actor).toBe("Support Person");
  });

  it("deleting a club: owner only, takes everything with it", async () => {
    await expect(support.deleteClub(kings)).rejects.toMatchObject({ status: 403 });
    await owner.deleteClub(kings);
    expect((await owner.clubs()).map((c) => c.id)).toEqual([lions]);
    expect((await owner.payments()).some((p) => p.clubId === kings)).toBe(false);
    expect((await owner.auditLog())[0]).toMatchObject({ action: "club.delete", targetName: "Karachi Kings" });
  });
});
