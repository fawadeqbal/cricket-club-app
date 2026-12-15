import type {
  PromoCode,
  Referral,
  ReferralSettings,
  LiveSwitches,
  AdminAction,
  Admin,
  AppUser,
  Announcement,
  BillingEvent,
  Club,
  Dashboard,
  DashboardDay,
  FundGoal,
  Match,
  Member,
  Payment,
  PayInfo,
  Plan,
  Player,
  SignInEvent,
  SiteSettings,
  Stream,
  Team,
  Tournament,
  Transaction,
  UserDevices,
  UserSession,
} from "./types";

/**
 * Sample data so the panel can be explored (and screenshotted) without a
 * backend. Seeded, so every load looks the same.
 */
let seed = 11;
const rnd = () => ((seed = (seed * 16807) % 2147483647) - 1) / 2147483646;
const pick = <T>(a: readonly T[]) => a[Math.floor(rnd() * a.length)];
const int = (lo: number, hi: number) => lo + Math.floor(rnd() * (hi - lo + 1));
const DAY = 86_400_000;
const now = Date.now();
const ago = (d: number) => new Date(now - d * DAY).toISOString();
const ahead = (d: number) => new Date(now + d * DAY).toISOString();
const id = (p: string, i: number) => `${p}_${(i + 1).toString(36).padStart(4, "0")}`;

const CLUB_NAMES = [
  "Lahore Lions CC",
  "Karachi Kings Club",
  "Shaheen Cricket Club",
  "Model Town Gymkhana",
  "Rawalpindi Express",
  "Faisalabad Falcons",
  "Multan Sultans XI",
  "Peshawar Zalmi Club",
  "Sialkot Stallions",
  "Quetta Gladiators CC",
  "Gujranwala Warriors",
  "Bahawalpur Stags",
  "Islamabad United CC",
  "Hyderabad Hawks",
  "Sargodha Shaheens",
  "Abbottabad Falcons",
  "DHA Tigers",
  "Johar Town Blasters",
  "Gulberg Gladiators",
  "Saddar Strikers",
  "Clifton Cavaliers",
  "Iqbal Town Eagles",
  "Cantt Cricket Club",
  "Township Titans",
  "Wapda Town XI",
  "Bahria Royals",
  "Garden Town Gymkhana",
  "Raiwind Rangers",
] as const;
const CITIES = ["Lahore", "Karachi", "Islamabad", "Rawalpindi", "Faisalabad", "Multan", "Peshawar", "Sialkot", "Quetta", "Gujranwala"] as const;
const PEOPLE = [
  "Ahmed Raza",
  "Bilal Khan",
  "Usman Tariq",
  "Hamza Ali",
  "Saad Malik",
  "Zain Abbas",
  "Fahad Iqbal",
  "Imran Shah",
  "Ali Haider",
  "Kamran Akmal",
  "Shoaib Anwar",
  "Waqar Yousaf",
  "Danish Aziz",
  "Haris Sohail",
  "Faisal Mehmood",
  "Asad Shafiq",
  "Junaid Saleem",
  "Noman Butt",
  "Rizwan Qureshi",
  "Talha Nadeem",
] as const;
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
    inviteCode: Math.floor(rnd() * 1e8)
      .toString(36)
      .toUpperCase()
      .padStart(6, "X")
      .slice(0, 6),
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
    receiptPath: "",
    listPrice: period === "year" ? 9999 : 999,
    discount: 0,
    code: "",
    referrerName: "",
    reviewNotes: [],
  };
});
// A few paid with a code: WINTER20 (20% off yearly) and an invite code (10% off).
for (const [i, code, pct] of [
  [1, "WINTER20", 20],
  [4, "LAHOR7KQ", 10],
  [10, "WINTER20", 20],
] as const) {
  const p = demoPayments[i];
  p.code = code;
  p.discount = Math.round((p.listPrice * pct) / 100);
  p.amount = p.listPrice - p.discount;
  if (code === "LAHOR7KQ") {
    p.referrerName = demoClubs[0].name;
    p.reviewNotes = ["Payer number is a member of the club that invited them"];
  }
}

export const demoPromos: PromoCode[] = [
  {
    id: "promo_1",
    code: "WINTER20",
    kind: "percent",
    value: 20,
    appliesTo: "year",
    firstPaymentOnly: false,
    maxUses: 50,
    expiresAt: ahead(45),
    active: true,
    note: "Winter season offer on WhatsApp groups",
    createdAt: ago(20),
    used: 2,
    pending: 0,
    given: 4000,
  },
  {
    id: "promo_2",
    code: "RAMZAN1000",
    kind: "amount",
    value: 1000,
    appliesTo: "both",
    firstPaymentOnly: true,
    maxUses: null,
    expiresAt: ago(3),
    active: true,
    note: "",
    createdAt: ago(60),
    used: 7,
    pending: 0,
    given: 7000,
  },
  {
    id: "promo_3",
    code: "TRY30",
    kind: "days",
    value: 30,
    appliesTo: "both",
    firstPaymentOnly: false,
    maxUses: 20,
    expiresAt: null,
    active: true,
    note: "For clubs at the Lahore tape-ball league",
    createdAt: ago(8),
    used: 4,
    pending: 0,
    given: 0,
  },
  {
    id: "promo_4",
    code: "OLDCODE",
    kind: "percent",
    value: 10,
    appliesTo: "month",
    firstPaymentOnly: false,
    maxUses: null,
    expiresAt: null,
    active: false,
    note: "",
    createdAt: ago(120),
    used: 12,
    pending: 0,
    given: 1200,
  },
];

export const demoReferrals: Referral[] = [
  {
    id: "ref_1",
    referrerId: demoClubs[0].id,
    referrerName: demoClubs[0].name,
    referredId: demoClubs[4].id,
    referredName: demoClubs[4].name,
    status: "rewarded",
    discount: 100,
    rewardDays: 30,
    at: ago(9),
  },
  {
    id: "ref_2",
    referrerId: demoClubs[0].id,
    referrerName: demoClubs[0].name,
    referredId: demoClubs[2].id,
    referredName: demoClubs[2].name,
    status: "pending",
    discount: 1000,
    rewardDays: null,
    at: ago(0.3),
  },
  {
    id: "ref_3",
    referrerId: demoClubs[6].id,
    referrerName: demoClubs[6].name,
    referredId: demoClubs[11].id,
    referredName: demoClubs[11].name,
    status: "rewarded",
    discount: 100,
    rewardDays: 30,
    at: ago(21),
  },
];

export const demoLiveSwitches: LiveSwitches = { websiteVideo: true };
export const demoReferralSettings: ReferralSettings = { on: true, rewardDays: 30, discountPct: 10, maxPerYear: 12 };
for (const p of demoPayments) if (p.status === "pending") demoClubs.find((c) => c.id === p.clubId)!.pendingPayments++;

const SIDES = ["Lions", "Tigers", "Eagles", "Falcons", "Strikers", "Warriors", "Royals", "Titans", "Blasters", "Hawks", "Stallions", "Kings"] as const;
const VENUES = [
  "Gaddafi Ground B",
  "Model Town Park",
  "Bagh-e-Jinnah",
  "DHA Phase 5 Ground",
  "Askari 10 Ground",
  "Race Course Park",
  "KRL Ground",
  "Iqbal Park",
] as const;
const score = (overs: number) => `${int(90, 220)}/${int(2, 10)} (${int(Math.max(1, overs - 6), overs)}.${int(0, 5)})`;

export const demoTournaments: Tournament[] = [
  "Ramzan Night Cup",
  "Independence Day T10",
  "Winter Tape Ball League",
  "Inter-Club Challenge",
  "Super 8 Knockout",
  "Spring Premier League",
  "Corporate Cup",
].map((name, i) => {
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
    organiserName: c.name,
    ballType: pick(["tape", "hard"] as const),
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
    publicCode:
      rnd() < 0.8
        ? Math.floor(rnd() * 1e9)
            .toString(16)
            .slice(0, 8)
        : null,
    kind: rnd() < 0.9 ? "match" : "practice",
  };
});

export const demoMembers: Member[] = demoClubs
  .flatMap<Member>((c, ci) =>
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
      userId: null,
      email: "",
    })),
  )
  .map((m) => ({ ...m, userId: m.hasAccount ? `user_${m.id}` : null }));

const NO_CLUB_YET = ["Sameer Javed", "Ayesha Noor", "Hassan Raza", "Omer Farooq", "Mahnoor Ali", "Taha Siddiqui"];

/**
 * Sample accounts: everyone on a roster who signed up, one account per person
 * (a club owner with two clubs is one account), and a few who signed up but
 * haven't joined or made a club yet. Built from the members so edits show.
 */
export function demoUsers(members: Member[], clubs: Club[]): AppUser[] {
  const byKey = new Map<string, AppUser>();
  const clubOf = new Map(clubs.map((c) => [c.id, c]));
  let r = 97;
  const rand = () => ((r = (r * 16807) % 2147483647) - 1) / 2147483646;
  for (const m of members) {
    if (!m.userId) continue;
    const c = clubOf.get(m.clubId);
    const key = m.role === "owner" ? `owner:${m.name}` : m.userId;
    let u = byKey.get(key);
    if (!u) {
      const days = 5 + Math.floor(rand() * 300);
      const handle = m.name.toLowerCase().replace(/[^a-z]+/g, ".");
      u = {
        id: m.userId,
        name: m.name,
        email: m.role === "owner" && c?.ownerEmail ? c.ownerEmail : rand() < 0.7 ? `${handle}${Math.floor(rand() * 90 + 10)}@gmail.com` : "",
        phone: m.phone,
        providers: [rand() < 0.35 ? "google" : "email"],
        createdAt: ago(days),
        lastSignInAt: rand() < 0.92 ? ago(rand() * Math.min(days, 20)) : null,
        devices: Math.floor(rand() * 3) + (m.role === "owner" ? 1 : 0),
        isAdmin: false,
        clubs: [],
      };
      byKey.set(key, u);
    }
    u.clubs.push({
      memberId: m.id,
      clubId: m.clubId,
      clubName: m.clubName,
      city: c?.city ?? "",
      role: m.role,
      status: m.status,
      clubStatus: c?.status ?? "active",
      joinedOn: m.joinedOn,
      createdIt: m.role === "owner",
    });
  }
  const list = [...byKey.values()];
  NO_CLUB_YET.forEach((name, i) =>
    list.push({
      id: `user_new_${i}`,
      name,
      email: i % 2 ? "" : `${name.toLowerCase().replace(" ", ".")}@gmail.com`,
      phone: i % 2 ? `0301 ${4400000 + i * 1311}` : "",
      providers: [i % 3 === 0 ? "google" : "email"],
      createdAt: ago(0.2 + i * 1.7),
      lastSignInAt: ago(0.1 + i),
      devices: 1,
      isAdmin: false,
      clubs: [],
    }),
  );
  const admin = list.find((u) => u.clubs.some((c) => c.role === "owner"));
  if (admin) admin.isAdmin = true;
  for (const u of list) u.devices = demoUserDevices(u.id).sessions.length;
  for (const u of list) u.clubs.sort((a, b) => Number(b.role === "owner") - Number(a.role === "owner") || a.clubName.localeCompare(b.clubName));
  return list.sort((a, b) => b.createdAt.localeCompare(a.createdAt));
}

const DEVICES = [
  { deviceName: "Galaxy A54", platform: "android", os: "Android 14", appVersion: "1.4.0" },
  { deviceName: "Chrome on Windows", platform: "web", os: "Windows 11", appVersion: "" },
  { deviceName: "Redmi Note 12", platform: "android", os: "Android 13", appVersion: "1.3.2" },
];
const PLACES = ["Lahore, PK", "Karachi, PK", "Islamabad, PK", "Faisalabad, PK"];

/** Sample sign-in devices and history for one person (the same every time for the same person). */
export function demoUserDevices(userId: string): UserDevices {
  const seed = [...userId].reduce((a, ch) => (a * 31 + ch.charCodeAt(0)) >>> 0, 7);
  const count = 1 + (seed % 3);
  const at = (minutes: number) => new Date(now - minutes * 60_000).toISOString();
  const sessions: UserSession[] = Array.from({ length: count }, (_, i) => ({
    id: `${userId}_s${i}`,
    ...DEVICES[(seed + i) % DEVICES.length],
    method: i === 1 ? "google" : "email",
    ip: `39.${(seed >> 3) % 255}.${(seed >> 5) % 255}.${10 + i}`,
    place: PLACES[(seed + i) % PLACES.length],
    createdAt: at(60 * 24 * (20 - i * 6)),
    lastSeenAt: at([7, 190, 60 * 26][i]),
    isNewDevice: i === count - 1 && count > 1,
    reviewed: !(i === count - 1 && count > 1 && seed % 2),
  }));
  const history: SignInEvent[] = [
    ...sessions.map((x) => ({
      kind: "signed_in",
      at: x.createdAt,
      deviceName: x.deviceName,
      platform: x.platform,
      method: x.method,
      ip: x.ip,
      place: x.place,
      isNewDevice: x.isNewDevice,
      times: 1,
      byDevice: "",
    })),
    { kind: "code_sent", at: at(60 * 24 * 21), deviceName: "", platform: "", method: "email", ip: "", place: "", isNewDevice: false, times: 1, byDevice: "" },
    {
      kind: "signed_out",
      at: at(60 * 24 * 30),
      deviceName: "Galaxy A12",
      platform: "android",
      method: "email",
      ip: "",
      place: "Lahore, PK",
      isNewDevice: false,
      times: 1,
      byDevice: "",
    },
  ].sort((a, b) => b.at.localeCompare(a.at));
  return { sessions, history };
}

export const demoPlans: Plan[] = [
  {
    id: "free",
    name: "Free",
    priceMonth: 0,
    priceYear: 0,
    trialDays: 14,
    graceDays: 0,
    maxMembers: 25,
    maxMatchesMonth: 4,
    maxActiveTournaments: 1,
    maxTournamentTeams: 8,
    exports: false,
    fundGoals: false,
    autoReminders: false,
    liveStream: false,
    playerStats: false,
    brackets: false,
    clubs: demoClubs.filter((c) => c.plan === "free").length,
  },
  {
    id: "pro",
    name: "Pro",
    priceMonth: 999,
    priceYear: 9999,
    trialDays: 14,
    graceDays: 3,
    maxMembers: null,
    maxMatchesMonth: null,
    maxActiveTournaments: null,
    maxTournamentTeams: null,
    exports: true,
    fundGoals: true,
    autoReminders: true,
    liveStream: true,
    playerStats: true,
    brackets: true,
    clubs: demoClubs.filter((c) => c.plan === "pro").length,
  },
];

export const demoAudit: AdminAction[] = [
  {
    id: "a1",
    at: ago(0.02),
    actor: "Fawad Iqbal",
    action: "payment.approve",
    targetType: "club",
    targetId: demoPayments[4].clubId,
    targetName: demoPayments[4].clubName,
    summary: "Approved PKR 999 (Easypaisa) · Pro until next month",
  },
  {
    id: "a2",
    at: ago(0.3),
    actor: "Fawad Iqbal",
    action: "club.extend_trial",
    targetType: "club",
    targetId: demoClubs[6].id,
    targetName: demoClubs[6].name,
    summary: "Trial extended by 7 days",
  },
  {
    id: "a3",
    at: ago(1.2),
    actor: "Fawad Iqbal",
    action: "plan.update",
    targetType: "plan",
    targetId: "pro",
    targetName: "Pro",
    summary: "Yearly price 11,999 → 9,999",
  },
  {
    id: "a4",
    at: ago(2),
    actor: "Fawad Iqbal",
    action: "club.suspend",
    targetType: "club",
    targetId: demoClubs[9].id,
    targetName: demoClubs[9].name,
    summary: "Suspended: chargeback on two payments",
  },
  {
    id: "a5",
    at: ago(3.4),
    actor: "Fawad Iqbal",
    action: "announcement.publish",
    targetType: "announcement",
    targetId: "an1",
    targetName: "Urdu statements are here",
    summary: "Published to all clubs",
  },
];

export const demoTeams: Team[] = demoClubs.flatMap((c, ci) =>
  [0, 1, 2].map((i) => ({
    id: id(`team${ci}`, i),
    clubId: c.id,
    clubName: c.name,
    name: i === 0 ? c.name.replace(/ (CC|Club|XI)$/, "") : `${c.city} ${pick(SIDES)}`,
    shortName: "",
    color: pick(["#157a5c", "#5b3fa6", "#c2570c", "#1f5fd1", "#b91c1c", "#0f766e"] as const),
    isOwn: i === 0,
    players: int(11, 18),
    createdAt: ago(int(5, 200)),
  })),
);
for (const t of demoTeams)
  t.shortName = t.name
    .split(" ")
    .map((w) => w[0])
    .join("")
    .slice(0, 3)
    .toUpperCase();

export const demoPlayers: Player[] = demoMembers
  .filter((m) => m.role !== "supporter")
  .map((m, i) => {
    const team = demoTeams.find((t) => t.clubId === m.clubId && t.isOwn) ?? null;
    return {
      id: id("pl", i),
      clubId: m.clubId,
      clubName: m.clubName,
      name: m.name,
      role: pick(["batter", "bowler", "allrounder", "keeper", ""] as const),
      team: team?.name ?? null,
      teamId: team?.id ?? null,
      phone: m.phone,
      status: m.status === "active" ? "active" : "inactive",
      createdAt: m.joinedOn,
    };
  });

const CATS_IN = ["Monthly fee", "Match fee", "Donation", "Sponsorship", "Admission fee"] as const;
const CATS_OUT = ["Balls", "Ground booking", "Kit", "Umpire", "Refreshments", "Transport"] as const;
export const demoTransactions: Transaction[] = Array.from({ length: 90 }, (_, i) => {
  const c = demoClubs[int(0, demoClubs.length - 1)];
  const dir = rnd() < 0.62 ? "in" : "out";
  const d = ago(i * 0.7 + rnd());
  return {
    id: id("tx", i),
    clubId: c.id,
    clubName: c.name,
    direction: dir,
    amount: dir === "in" ? pick([500, 1000, 1500, 2000, 5000, 10000] as const) : pick([800, 1200, 2500, 4000, 6000] as const),
    date: d.slice(0, 10),
    category: dir === "in" ? pick(CATS_IN) : pick(CATS_OUT),
    partyName: dir === "in" ? pick(PEOPLE) : pick(["Sports Corner", "City Ground", "Ali Traders", "Umpires Panel"] as const),
    method: pick(["Cash", "Easypaisa", "JazzCash", "Bank"] as const),
    note: "",
    status: i === 5 ? "void" : "active",
    voidReason: i === 5 ? "Entered twice" : "",
    createdAt: d,
  };
});

export const demoGoals: FundGoal[] = demoClubs.slice(0, 6).map((c, i) => ({
  id: id("goal", i),
  clubId: c.id,
  clubName: c.name,
  title: pick(["New kit", "Bowling machine", "Tournament entry", "Ground nets", "Tour to Murree"] as const),
  target: pick([25000, 50000, 80000, 150000] as const),
  raised: int(3, 70) * 1000,
  deadline: rnd() < 0.6 ? ahead(int(10, 90)).slice(0, 10) : null,
}));

export const demoBilling: BillingEvent[] = [
  ...demoPayments
    .filter((p) => p.status === "approved")
    .map((p, i) => ({
      id: id("bill", i),
      clubId: p.clubId,
      clubName: p.clubName,
      kind: "payment",
      amount: p.amount,
      note: `Pro ${p.period === "year" ? "yearly" : "monthly"} · ${p.method} · ${p.payerName}`,
      at: p.decidedAt!,
    })),
  ...demoClubs.slice(5, 10).map((c, i) => ({
    id: id("bt", i),
    clubId: c.id,
    clubName: c.name,
    kind: i % 2 ? "trial_extended" : "trial_started",
    amount: 0,
    note: "7 days",
    at: ago(i * 3 + 1),
  })),
  { id: "bpc", clubId: demoClubs[4].id, clubName: demoClubs[4].name, kind: "plan_changed", amount: 0, note: "pro · gift for the Ramzan cup", at: ago(12) },
].sort((a, b) => b.at.localeCompare(a.at));

export const demoAnnouncements: Announcement[] = [
  {
    id: "an1",
    title: "Urdu statements are here",
    body: "Statements and reminders now work fully in Urdu.",
    kind: "news",
    audience: "all",
    ownersOnly: false,
    action: "",
    url: "",
    promoCode: "",
    published: true,
    createdAt: ago(9),
    sentCount: 412,
    sentAt: ago(9),
  },
  {
    id: "an2",
    title: "Go live on Facebook",
    body: "Pro clubs can now stream matches with the score on screen.",
    kind: "news",
    audience: "pro",
    ownersOnly: false,
    action: "",
    url: "",
    promoCode: "",
    published: true,
    createdAt: ago(3),
    sentCount: 138,
    sentAt: ago(3),
  },
  {
    id: "an3",
    title: "Winter tournament season",
    body: "Run your league with groups and knockouts. Free clubs get one tournament.",
    kind: "offer",
    audience: "free",
    ownersOnly: true,
    action: "pro",
    url: "",
    promoCode: "WINTER20",
    published: false,
    createdAt: ago(0.5),
    sentCount: null,
    sentAt: null,
  },
];

export const demoSite: SiteSettings = {
  apkUrl: "https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk",
  playUrl: "",
  appVersion: "1.0.2",
  apkSize: "60 MB",
  updatedAt: ago(4),
};

export const demoPayInfo: PayInfo = {
  methods: [
    { kind: "easypaisa", title: "Easypaisa", accountName: "Cricket Club Manager", accountNumber: "0300 1234567" },
    { kind: "bank", title: "Meezan Bank", accountName: "Cricket Club Manager", accountNumber: "PK00 MEZN 0000 0000 0000 0000" },
  ],
  note: "Use your club name as the payment reference.",
  whatsapp: "0300 1234567",
};

export const demoStreams: Stream[] = demoMatches
  .filter((m) => m.status === "live" || rnd() < 0.15)
  .map((m, i) => ({
    id: id("cam", i),
    clubId: m.clubId,
    clubName: m.clubName,
    matchId: m.id,
    title: `${m.teamA} v ${m.teamB}`,
    subtitle: m.tournament ?? "Friendly",
    state: m.status === "live" ? (i === 2 ? "reconnecting" : m.streaming ? "live" : "waiting") : "ended",
    destination: pick(["Club page", "Lahore Cricket Fans", "Owner profile"] as const),
    destinationKind: pick(["page", "profile", "group"] as const),
    device: pick(["Samsung A54", "Infinix Note 30", "Redmi Note 13", "Tecno Camon 20"] as const),
    battery: m.status === "live" ? int(12, 96) : null,
    cameraSeenAt: m.status === "live" ? ago(0.0003) : ago(int(1, 9)),
    relayState: m.status === "live" ? "sending" : "idle",
    liveSince: m.status === "live" ? m.startsAt : null,
    stopRequested: false,
    createdAt: m.startsAt,
    endedAt: m.status === "live" ? null : ago(int(1, 9)),
    viewers: m.status === "live" && m.streaming ? m.viewers : null,
    peak: m.streaming ? Math.round(m.viewers * 1.4) : m.status === "live" ? null : int(30, 900),
  }));

export const demoAdmins: Admin[] = [
  { userId: "u1", email: "owner@cricketclub.app", name: "Fawad Iqbal", role: "owner", createdAt: ago(60), lastSignInAt: ago(0.01) },
  { userId: "u2", email: "billing@cricketclub.app", name: "Saleem Akbar", role: "billing", createdAt: ago(30), lastSignInAt: ago(2) },
  { userId: "u3", email: "help@cricketclub.app", name: "Support desk", role: "support", createdAt: ago(10), lastSignInAt: null },
];

function window(days: number, offset: number) {
  const out: DashboardDay[] = [];
  for (let d = days - 1 + offset; d >= offset; d--) {
    const day = new Date(now - d * DAY).toISOString().slice(0, 10);
    const weekend = [0, 6].includes(new Date(now - d * DAY).getDay());
    out.push({
      day,
      newClubs: int(0, 4),
      matches: int(weekend ? 35 : 12, weekend ? 70 : 30),
      revenue: int(0, 4) * 999 + (rnd() < 0.08 ? 9999 : 0),
      activeClubs: int(14, 24),
    });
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
    current: {
      newClubs: sum(cur, "newClubs"),
      matches: sum(cur, "matches"),
      revenue: sum(cur, "revenue"),
      activeClubs: avg(cur, "activeClubs"),
      liveViewers: 3120,
    },
    previous: {
      newClubs: sum(prev, "newClubs"),
      matches: sum(prev, "matches"),
      revenue: sum(prev, "revenue"),
      activeClubs: avg(prev, "activeClubs"),
      liveViewers: 2410,
    },
    mrr: pro * 999,
    queues: {
      paymentsToCheck: demoPayments.filter((p) => p.status === "pending").length,
      trialsEndingSoon: demoClubs.filter((c) => c.plan === "free" && c.trialEndsAt && c.trialEndsAt > new Date().toISOString() && c.trialEndsAt < ahead(3))
        .length,
      proExpiringSoon: demoClubs.filter((c) => c.plan === "pro" && c.planExpiresAt && c.planExpiresAt < ahead(7)).length,
      liveNow: demoMatches.filter((m) => m.status === "live").length,
      // Filled in by the sample backend from the sample tickets.
      supportToAnswer: 0,
    },
    daily: cur,
    topCities: [...cities.entries()]
      .sort((a, b) => b[1] - a[1])
      .slice(0, 6)
      .map(([label, value]) => ({ label, value })),
  };
}
