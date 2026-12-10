import type { AuditRow, Club, Dashboard, DashboardDay, Match, Member, Payment, Plan, Tournament } from "./types";

/**
 * Sample data so the panel can be explored (and screenshotted) without a
 * backend. Seeded, so every load looks the same.
 */
let seed = 11;
const rnd = () => ((seed = (seed * 16807) % 2147483647) - 1) / 2147483646;
const pick = <T,>(a: readonly T[]) => a[Math.floor(rnd() * a.length)];
const int = (lo: number, hi: number) => lo + Math.floor(rnd() * (hi - lo + 1));
const DAY = 86_400_000;
const now = Date.now();
const ago = (d: number) => new Date(now - d * DAY).toISOString();
const ahead = (d: number) => new Date(now + d * DAY).toISOString();
const id = (p: string, i: number) => `${p}_${(i + 1).toString(36).padStart(4, "0")}`;

const CLUB_NAMES = ["Lahore Lions CC", "Karachi Kings Club", "Shaheen Cricket Club", "Model Town Gymkhana", "Rawalpindi Express", "Faisalabad Falcons", "Multan Sultans XI", "Peshawar Zalmi Club", "Sialkot Stallions", "Quetta Gladiators CC", "Gujranwala Warriors", "Bahawalpur Stags", "Islamabad United CC", "Hyderabad Hawks", "Sargodha Shaheens", "Abbottabad Falcons", "DHA Tigers", "Johar Town Blasters", "Gulberg Gladiators", "Saddar Strikers", "Clifton Cavaliers", "Iqbal Town Eagles", "Cantt Cricket Club", "Township Titans", "Wapda Town XI", "Bahria Royals", "Garden Town Gymkhana", "Raiwind Rangers"] as const;
const CITIES = ["Lahore", "Karachi", "Islamabad", "Rawalpindi", "Faisalabad", "Multan", "Peshawar", "Sialkot", "Quetta", "Gujranwala"] as const;
const PEOPLE = ["Ahmed Raza", "Bilal Khan", "Usman Tariq", "Hamza Ali", "Saad Malik", "Zain Abbas", "Fahad Iqbal", "Imran Shah", "Ali Haider", "Kamran Akmal", "Shoaib Anwar", "Waqar Yousaf", "Danish Aziz", "Haris Sohail", "Faisal Mehmood", "Asad Shafiq", "Junaid Saleem", "Noman Butt", "Rizwan Qureshi", "Talha Nadeem"] as const;
const METHODS = ["Easypaisa", "JazzCash", "Meezan Bank", "HBL"] as const;

export const demoClubs: Club[] = CLUB_NAMES.map((name, i) => {
  const r = rnd();
  const plan = r < 0.38 ? "pro" : "free";
  const created = int(3, 220);
  const trialLeft = plan === "free" && rnd() < 0.35 ? int(1, 13) : null;
  const owner = PEOPLE[i % PEOPLE.length];
  const members = int(8, plan === "pro" ? 80 : 25);
  return {
    id: id("club", i),
    name,
    city: name.split(" ")[0] && CITIES.find((c) => name.startsWith(c)) ? CITIES.find((c) => name.startsWith(c))! : pick(CITIES),
    plan,
    status: i === 9 ? "suspended" : "active",
    trialEndsAt: trialLeft != null ? ahead(trialLeft) : plan === "free" && rnd() < 0.5 ? ago(int(10, 90)) : null,
    planExpiresAt: plan === "pro" ? (i === 4 ? ago(3) : ahead(int(2, 300))) : null,
    createdAt: ago(created),
    ownerName: owner,
    ownerEmail: `${owner.toLowerCase().replace(" ", ".")}@gmail.com`,
    ownerPhone: `0300 ${int(1000000, 9999999)}`,
    inviteCode: Math.floor(rnd() * 1e8).toString(36).toUpperCase().padStart(6, "X").slice(0, 6),
    members,
    matches: int(2, 140),
    matchesThisMonth: int(0, 14),
    tournaments: int(0, 6),
    moneyIn: int(5, 400) * 1000,
    moneyOut: int(2, 200) * 1000,
    lastActivity: ago(rnd() < 0.75 ? rnd() * 4 : int(10, 70)),
    pendingPayments: 0,
    notes: i === 2 ? "Asked about a yearly discount for 3 teams." : "",
  };
});

export const demoPayments: Payment[] = demoClubs.slice(0, 14).map((c, i) => {
  const status = i < 4 ? "pending" : i === 7 ? "rejected" : "approved";
  const period = i % 3 === 1 ? "year" : "month";
  return {
    id: id("pay", i),
    clubId: c.id,
    clubName: c.name,
    period,
    amount: period === "year" ? 9999 : 999,
    method: METHODS[i % METHODS.length],
    payerName: c.ownerName,
    payerNumber: `03${int(0, 4)}${int(1, 9)} ${int(1000000, 9999999)}`,
    status,
    rejectReason: status === "rejected" ? "The amount on the receipt doesn't match." : "",
    proUntil: status === "approved" ? ahead(period === "year" ? 340 - i * 9 : 30 - i * 2) : null,
    createdAt: ago(i < 4 ? i * 0.15 + 0.05 : i * 2.5),
    decidedAt: status === "pending" ? null : ago(i * 2.4),
  };
});
for (const p of demoPayments) if (p.status === "pending") demoClubs.find((c) => c.id === p.clubId)!.pendingPayments++;

const SIDES = ["Lions", "Tigers", "Eagles", "Falcons", "Strikers", "Warriors", "Royals", "Titans", "Blasters", "Hawks", "Stallions", "Kings"] as const;
const VENUES = ["Gaddafi Ground B", "Model Town Park", "Bagh-e-Jinnah", "DHA Phase 5 Ground", "Askari 10 Ground", "Race Course Park", "KRL Ground", "Iqbal Park"] as const;
const score = (overs: number) => `${int(90, 220)}/${int(2, 10)} (${int(Math.max(1, overs - 6), overs)}.${int(0, 5)})`;

export const demoTournaments: Tournament[] = ["Ramzan Night Cup", "Independence Day T10", "Winter Tape Ball League", "Inter-Club Challenge", "Super 8 Knockout", "Spring Premier League", "Corporate Cup"].map((name, i) => {
  const c = demoClubs[i * 3];
  const teams = pick([8, 12, 16] as const);
  const total = teams + int(4, 12);
  return {
    id: id("tour", i),
    clubId: c.id,
    clubName: c.name,
    name,
    format: pick(["league", "groups_knockout", "knockout"] as const),
    overs: pick([10, 12, 20] as const),
    teams,
    matchesTotal: total,
    matchesPlayed: i < 2 ? total : int(0, total),
    startDate: ago(int(-20, 60)).slice(0, 10),
    entryFee: pick([0, 3000, 5000, 10000] as const),
    isPublic: rnd() < 0.7,
  };
});

for (const c of demoClubs) c.tournaments = demoTournaments.filter((t) => t.clubId === c.id).length;

export const demoMatches: Match[] = Array.from({ length: 42 }, (_, i) => {
  const c = demoClubs[int(0, demoClubs.length - 1)];
  const a = pick(SIDES);
  let b = pick(SIDES);
  while (b === a) b = pick(SIDES);
  const overs = pick([10, 12, 15, 20] as const);
  const status = i < 3 ? "live" : i < 9 ? "upcoming" : "completed";
  const streaming = status === "live" && i !== 2;
  const t = rnd() < 0.35 ? pick(demoTournaments).name : null;
  const teamA = `${c.city} ${a}`;
  const teamB = `${pick(CITIES)} ${b}`;
  return {
    id: id("match", i),
    clubId: c.id,
    clubName: c.name,
    tournament: t,
    teamA,
    teamB,
    format: `T${overs}`,
    overs,
    ballType: pick(["tape", "tape", "hard", "tennis"] as const),
    venue: pick(VENUES),
    startsAt: status === "upcoming" ? ahead(rnd() * 6) : status === "live" ? ago(rnd() * 0.08) : ago(i * 0.6 + rnd()),
    status,
    scoreA: status === "upcoming" ? "" : score(overs),
    scoreB: status === "completed" ? score(overs) : status === "live" && i === 0 ? score(overs) : "",
    result: status === "completed" ? `${rnd() < 0.5 ? teamA : teamB} won by ${rnd() < 0.5 ? `${int(1, 60)} runs` : `${int(1, 9)} wickets`}` : "",
    isPublic: rnd() < 0.85,
    streaming,
    viewers: streaming ? int(40, 1800) : 0,
  };
});

export const demoMembers: Member[] = demoClubs.flatMap((c, ci) =>
  Array.from({ length: Math.min(c.members, 30) }, (_, i) => ({
    id: id(`mem${ci}`, i),
    clubId: c.id,
    clubName: c.name,
    name: i === 0 ? c.ownerName : PEOPLE[(ci * 3 + i) % PEOPLE.length],
    phone: `03${int(0, 4)}${int(1, 9)} ${int(1000000, 9999999)}`,
    role: i === 0 ? "owner" : i === 1 ? "treasurer" : i === 2 ? "scorer" : rnd() < 0.15 ? "supporter" : "member",
    status: rnd() < 0.9 ? "active" : "inactive",
    monthlyFee: pick([500, 1000, 1500, 2000] as const),
    joinedOn: ago(int(1, 300)).slice(0, 10),
    hasAccount: i < 3 || rnd() < 0.55,
  })),
);

export const demoPlans: Plan[] = [
  { id: "free", name: "Free", priceMonth: 0, priceYear: 0, trialDays: 14, maxMembers: 25, maxMatchesMonth: 4, maxActiveTournaments: 1, maxTournamentTeams: 8, exports: false, fundGoals: false, autoReminders: false, liveStream: false, playerStats: false, brackets: false, clubs: demoClubs.filter((c) => c.plan === "free").length },
  { id: "pro", name: "Pro", priceMonth: 999, priceYear: 9999, trialDays: 14, maxMembers: null, maxMatchesMonth: null, maxActiveTournaments: null, maxTournamentTeams: null, exports: true, fundGoals: true, autoReminders: true, liveStream: true, playerStats: true, brackets: true, clubs: demoClubs.filter((c) => c.plan === "pro").length },
];

export const demoAudit: AuditRow[] = [
  { id: "a1", at: ago(0.02), actor: "Fawad Iqbal", action: "payment.approve", target: demoPayments[4].clubName, summary: "Approved PKR 999 (Easypaisa) · Pro until next month" },
  { id: "a2", at: ago(0.3), actor: "Fawad Iqbal", action: "club.extend_trial", target: demoClubs[6].name, summary: "Trial extended by 7 days" },
  { id: "a3", at: ago(1.2), actor: "Fawad Iqbal", action: "plan.update", target: "Pro", summary: "Yearly price 11,999 → 9,999" },
  { id: "a4", at: ago(2), actor: "Fawad Iqbal", action: "club.suspend", target: demoClubs[9].name, summary: "Suspended: chargeback on two payments" },
  { id: "a5", at: ago(3.4), actor: "Fawad Iqbal", action: "announcement.publish", target: "Urdu statements are here", summary: "Published to all clubs" },
];

function window(days: number, offset: number) {
  const out: DashboardDay[] = [];
  for (let d = days - 1 + offset; d >= offset; d--) {
    const day = new Date(now - d * DAY).toISOString().slice(0, 10);
    const weekend = [0, 6].includes(new Date(now - d * DAY).getDay());
    out.push({ day, newClubs: int(0, 4), matches: int(weekend ? 35 : 12, weekend ? 70 : 30), revenue: int(0, 4) * 999 + (rnd() < 0.08 ? 9999 : 0), activeClubs: int(14, 24) });
  }
  return out;
}

export function demoDashboard(days: number): Dashboard {
  seed = 99 + days;
  const cur = window(days, 0);
  const prev = window(days, days);
  const sum = (a: DashboardDay[], k: keyof Omit<DashboardDay, "day">) => a.reduce((s, d) => s + d[k], 0);
  const avg = (a: DashboardDay[], k: keyof Omit<DashboardDay, "day">) => Math.round(sum(a, k) / a.length);
  const pro = demoClubs.filter((c) => c.plan === "pro" && c.planExpiresAt && c.planExpiresAt > new Date().toISOString()).length;
  const trial = demoClubs.filter((c) => c.plan === "free" && c.trialEndsAt && c.trialEndsAt > new Date().toISOString()).length;
  const cities = new Map<string, number>();
  demoClubs.forEach((c) => cities.set(c.city, (cities.get(c.city) ?? 0) + 1));
  return {
    generatedAt: new Date(now - 40_000).toISOString(),
    clubs: { total: demoClubs.length, pro, trial, free: demoClubs.length - pro - trial, suspended: demoClubs.filter((c) => c.status === "suspended").length },
    current: { newClubs: sum(cur, "newClubs"), matches: sum(cur, "matches"), revenue: sum(cur, "revenue"), activeClubs: avg(cur, "activeClubs"), liveViewers: 3120 },
    previous: { newClubs: sum(prev, "newClubs"), matches: sum(prev, "matches"), revenue: sum(prev, "revenue"), activeClubs: avg(prev, "activeClubs"), liveViewers: 2410 },
    mrr: pro * 999,
    queues: {
      paymentsToCheck: demoPayments.filter((p) => p.status === "pending").length,
      trialsEndingSoon: demoClubs.filter((c) => c.plan === "free" && c.trialEndsAt && c.trialEndsAt > new Date().toISOString() && c.trialEndsAt < ahead(3)).length,
      proExpiringSoon: demoClubs.filter((c) => c.plan === "pro" && c.planExpiresAt && c.planExpiresAt < ahead(7)).length,
      liveNow: demoMatches.filter((m) => m.status === "live").length,
    },
    daily: cur,
    topCities: [...cities.entries()].sort((a, b) => b[1] - a[1]).slice(0, 6).map(([label, value]) => ({ label, value })),
  };
}
