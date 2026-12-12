import type { SupportFile, SupportMessage, SupportThread, SupportTicket } from "./types";
import { demoClubs, demoMembers } from "./demo";

/**
 * Sample help and support tickets: from the app and from the website's
 * Contact us form, in every state, with photos and PDFs both ways.
 */
const MIN = 60_000;
const now = Date.now();
const at = (minutesAgo: number) => new Date(now - minutesAgo * MIN).toISOString();
const H = 60;
const D = 24 * H;

// ----------------------------------------------------------- sample files
/** Sample files by path: what supportFileUrl serves (as a blob link, which a new tab can open). */
export const demoSupportFiles: Record<string, { type: string; body: string }> = {};

const esc = (t: string) => t.replace(/&/g, "&amp;").replace(/</g, "&lt;");
const text = (x: number, y: number, t: string, size = 14, fill = "#1f2933", weight = 400, anchor = "start") =>
  `<text x="${x}" y="${y}" font-family="Inter,Arial,sans-serif" font-size="${size}" font-weight="${weight}" fill="${fill}" text-anchor="${anchor}">${esc(t)}</text>`;

/** A phone screenshot of the app: status bar, green header, then the screen. */
function phone(title: string, body: string, dark = false) {
  const bg = dark ? "#0f1720" : "#f4f6f5";
  return `<svg xmlns="http://www.w3.org/2000/svg" width="360" height="720" viewBox="0 0 360 720">
<rect width="360" height="720" fill="${bg}"/>
<rect width="360" height="96" fill="#157a5c"/>
${text(18, 22, "9:41", 12, "#e6f4ef", 600)}${text(342, 22, "4G  87%", 12, "#e6f4ef", 600, "end")}
${text(18, 70, title, 19, "#ffffff", 600)}
${body}</svg>`;
}

const card = (y: number, h: number, dark = false) =>
  `<rect x="14" y="${y}" width="332" height="${h}" rx="14" fill="${dark ? "#18222d" : "#ffffff"}" stroke="${dark ? "#253241" : "#e3e8e6"}"/>`;

const goLive = phone(
  "Lahore Lions v DHA Tigers",
  `${card(116, 150)}${text(32, 148, "LIVE · T20 · Gaddafi Ground nets", 12, "#c0392b", 600)}
${text(32, 190, "Lahore Lions", 15, "#1f2933", 600)}${text(328, 190, "142/6 (17.2)", 18, "#1f2933", 700, "end")}
${text(32, 222, "DHA Tigers", 15, "#6b7a76", 500)}${text(328, 222, "Yet to bat", 13, "#6b7a76", 400, "end")}
${text(32, 250, "CRR 8.19 · Shoaib Anwar 48* (31)", 12, "#6b7a76")}
${card(282, 210)}${text(32, 314, "Stream to Facebook", 15, "#1f2933", 600)}
${text(32, 340, "Camera: Galaxy A54 · battery 64%", 12, "#6b7a76")}
${text(32, 362, "Page: Lahore Lions CC", 12, "#6b7a76")}
<rect x="32" y="388" width="296" height="48" rx="12" fill="#c9d1ce"/>${text(180, 418, "Go live", 16, "#ffffff", 700, "middle")}
${text(180, 468, "Waiting for the camera…", 12, "#9aa6a2", 400, "middle")}
<rect x="14" y="640" width="332" height="56" rx="14" fill="#ffffff" stroke="#e3e8e6"/>${text(180, 674, "Score  ·  Players  ·  Stream  ·  More", 13, "#157a5c", 600, "middle")}`,
);

const scorecard = (after: boolean) =>
  phone(
    "Shaheen CC v Model Town",
    `${card(116, 120)}${text(32, 150, after ? "AFTER UNDO" : "BEFORE UNDO", 12, after ? "#c0392b" : "#157a5c", 700)}
${text(32, 196, "Shaheen Cricket Club", 15, "#1f2933", 600)}${text(328, 196, after ? "96/3 (13.4)" : "98/3 (13.4)", 20, "#1f2933", 700, "end")}
${text(32, 222, "Extras 11 (w 6, nb 2, lb 3)", 12, "#6b7a76")}
${card(252, 300)}${text(32, 284, "Over 14 · Junaid Saleem", 14, "#1f2933", 600)}
${["13.1  1 run", "13.2  dot", "13.3  FOUR", after ? "13.4  wide (undone)" : "13.4  wide", "13.4  2 runs", "13.5  …"]
  .map(
    (l, i) =>
      `<rect x="32" y="${304 + i * 38}" width="296" height="30" rx="8" fill="${l.includes("undone") ? "#fdecea" : "#f4f6f5"}"/>${text(44, 324 + i * 38, l, 13, l.includes("undone") ? "#c0392b" : "#1f2933", 500)}`,
  )
  .join("")}`,
  );

const darkTeams = phone(
  "Teams",
  `${[
    ["Gulberg Gladiators", "#1e3a8a"],
    ["Garden Town Gymkhana", "#1d3b8f"],
    ["Saddar Strikers", "#7f1d1d"],
  ]
    .map(
      ([n, c], i) =>
        `${card(120 + i * 84, 70, true)}<circle cx="52" cy="${155 + i * 84}" r="18" fill="${c}"/>${text(84, 152 + i * 84, n, 15, "#e5edf3", 600)}${text(84, 172 + i * 84, "14 players", 12, "#8b98a5")}`,
    )
    .join("")}`,
  true,
);

const receipt = `<svg xmlns="http://www.w3.org/2000/svg" width="360" height="560" viewBox="0 0 360 560">
<rect width="360" height="560" fill="#fff7f0"/><rect x="20" y="20" width="320" height="520" rx="16" fill="#ffffff" stroke="#f1ddd0"/>
<circle cx="180" cy="86" r="30" fill="#e8f6ef"/><path d="M166 86l9 9 19-19" stroke="#157a5c" stroke-width="5" fill="none" stroke-linecap="round" stroke-linejoin="round"/>
${text(180, 150, "Payment sent", 18, "#1f2933", 700, "middle")}${text(180, 192, "PKR 9,999", 30, "#1f2933", 800, "middle")}
${[
  ["Paid with", "JazzCash wallet"],
  ["To", "Cricket Club Manager"],
  ["Account", "0300 ••• 4410"],
  ["Reference", "Pro yearly · Arslan"],
  ["Transaction ID", "TX 84213 99021"],
  ["Date", "Sat 12 Dec, 9:14 AM"],
]
  .map(
    ([k, v], i) =>
      `${text(44, 250 + i * 40, k, 13, "#7b8794")}${text(316, 250 + i * 40, v, 13, "#1f2933", 600, "end")}<line x1="44" x2="316" y1="${262 + i * 40}" y2="${262 + i * 40}" stroke="#f0f0f0"/>`,
  )
  .join("")}
${text(180, 520, "Keep this receipt for your records", 11, "#9aa5b1", 400, "middle")}</svg>`;

/** A small, valid PDF with a few lines of text. */
function pdf(lines: string[]): string {
  const content = `BT /F1 11 Tf 56 780 Td 15 TL ${lines.map((l) => `(${l.replace(/[()\\]/g, "\\$&")}) Tj T*`).join(" ")} ET`;
  const objs = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    `<< /Length ${content.length} >>\nstream\n${content}\nendstream`,
  ];
  let out = "%PDF-1.4\n";
  const offsets = objs.map((o, i) => {
    const off = out.length;
    out += `${i + 1} 0 obj\n${o}\nendobj\n`;
    return off;
  });
  const xref = out.length;
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n${offsets.map((o) => `${String(o).padStart(10, "0")} 00000 n \n`).join("")}`;
  return `${out}trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
}

function file(key: string, name: string, type: string, body: string, size: number): SupportFile {
  const path = `t/${key}/${name.toLowerCase().replace(/[^\w.]+/g, "-")}`;
  demoSupportFiles[path] = { type: type === "application/pdf" ? type : "image/svg+xml", body };
  return { path, name, size, type };
}

// ------------------------------------------------------------- the people
const owner = (clubIndex: number) => {
  const c = demoClubs[clubIndex];
  const m = demoMembers.find((x) => x.clubId === c.id && x.role === "owner")!;
  return { name: m.name, email: c.ownerEmail, phone: m.phone, userId: m.userId, clubId: c.id, clubName: c.name };
};
const member = (clubIndex: number, role: "treasurer" | "scorer") => {
  const c = demoClubs[clubIndex];
  const m = demoMembers.find((x) => x.clubId === c.id && x.role === role)!;
  return {
    name: m.name,
    email: `${m.name.toLowerCase().replace(/\s+/g, ".")}${clubIndex + 20}@gmail.com`,
    phone: m.phone,
    userId: m.userId,
    clubId: c.id,
    clubName: c.name,
  };
};
const visitor = (name: string, email: string, phone = "") => ({ name, email, phone, userId: null, clubId: null, clubName: "" });

type Who = ReturnType<typeof visitor> | ReturnType<typeof owner>;
type Line = [minutesAgo: number, from: "user" | string, body: string, files?: SupportFile[]] | [minutesAgo: number, event: "event", status: string, by: string];

/** The sample data keeps the unread count with the ticket, as the database does. */
export type DemoTicket = SupportThread & { adminUnread: number };

let seq = 0;
function ticket(
  number: number,
  who: Who,
  t: Pick<SupportThread, "subject" | "category" | "status" | "priority" | "source">,
  lines: Line[],
  adminUnread = 0,
): DemoTicket {
  const id = `tkt_${number}`;
  const messages: SupportMessage[] = lines.map((l): SupportMessage => {
    if (l[1] === "event") {
      const by = l[3] as string;
      return { id: `msg_${++seq}`, fromAdmin: by !== "user", kind: "event", body: l[2], files: [], at: at(l[0]), author: by === "user" ? who.name : by };
    }
    return {
      id: `msg_${++seq}`,
      fromAdmin: l[1] !== "user",
      kind: "message",
      body: l[2],
      files: (l[3] as SupportFile[] | undefined) ?? [],
      at: at(l[0]),
      author: l[1] === "user" ? who.name : l[1],
    };
  });
  const said = messages.filter((m) => m.kind === "message");
  const last = (s: string) => [...messages].reverse().find((m) => m.kind === "event" && m.body === s)?.at ?? null;
  return {
    id,
    number,
    ...t,
    ...who,
    fileKey: `0000${number}-5f1e-4b7a-9c3d-${String(number).padStart(12, "0")}`,
    createdAt: messages[0].at,
    updatedAt: messages[messages.length - 1].at,
    lastMessageAt: said[said.length - 1].at,
    resolvedAt: t.status === "resolved" || t.status === "closed" ? last("resolved") : null,
    closedAt: t.status === "closed" ? last("closed") : null,
    messages,
    adminUnread,
  };
}

const FAWAD = "Fawad Iqbal";
const SALEEM = "Saleem Akbar";
const DESK = "Support desk";

const k = (n: number) => `0000${n}-5f1e-4b7a-9c3d-${String(n).padStart(12, "0")}`;

export const demoTickets: DemoTicket[] = [
  ticket(
    1014,
    owner(0),
    { subject: "Go live button stays grey before tonight's final", category: "live", status: "open", priority: "urgent", source: "app" },
    [
      [
        26,
        "user",
        'Assalam o alaikum. Our final starts at 8 pm and the Go live button won\'t turn on. The camera phone is on the same Wi-Fi and shows "Waiting for the camera". We streamed fine last week. Screenshot attached.',
        [file(k(1014), "go-live-grey.png", "image/png", goLive, 184_320)],
      ],
      [9, "user", "Tried restarting both phones, still the same. Please help, 200+ people follow our page."],
    ],
    2,
  ),
  ticket(
    1013,
    visitor("Arslan Javed", "arslan.javed@outlook.com", "0321 4567890"),
    { subject: "Paid for Pro by JazzCash but the app still says Free", category: "billing", status: "open", priority: "high", source: "website" },
    [
      [
        74,
        "user",
        "I paid PKR 9,999 for the yearly plan for Raiwind Rangers this morning and uploaded the receipt, but the club is still on Free. Receipt attached. Can you check?",
        [file(k(1013), "jazzcash-receipt.png", "image/png", receipt, 96_512)],
      ],
    ],
    1,
  ),
  ticket(
    1012,
    member(2, "scorer"),
    { subject: "Total dropped by 2 after undoing a wide", category: "scoring", status: "in_progress", priority: "high", source: "app" },
    [
      [
        5 * H + 12,
        "user",
        "In Saturday's match against Model Town Gymkhana I undid a wide in the 14th over and our total went from 98 to 96 instead of 97. Screenshots from before and after the undo are attached.",
        [
          file(k(1012), "scorecard-before-undo.png", "image/png", scorecard(false), 212_480),
          file(k(1012), "scorecard-after-undo.png", "image/png", scorecard(true), 208_896),
        ],
      ],
      [5 * H, "event", "in_progress", FAWAD],
      [
        4 * H + 41,
        FAWAD,
        "Thanks for the screenshots, they help a lot. Could you send the match report too (Match → Share → Match report PDF)? Then we can see every ball of that over.",
      ],
      [4 * H + 40, "event", "waiting_on_user", FAWAD],
      [
        3 * H + 6,
        "user",
        "Here it is. The wide is ball 13.4, bowled by Junaid Saleem.",
        [
          file(
            k(1012),
            "Match report - Shaheen CC v Model Town.pdf",
            "application/pdf",
            pdf([
              "Shaheen Cricket Club v Model Town Gymkhana",
              "T20 - Saturday",
              "",
              "Over 14 (Junaid Saleem): 1 . 4 wd(undone) 2 ...",
              "Shaheen CC 96/3 (13.4)",
            ]),
            214_016,
          ),
        ],
      ],
      [3 * H + 6, "event", "open", "user"],
      [2 * H + 15, "event", "in_progress", FAWAD],
      [
        2 * H + 14,
        FAWAD,
        "Found it: undoing a wide straight after a boundary took the extra run off twice. The fix is in app version 1.4.1. Meanwhile I've corrected the total on this match to 97/3, and here's the fixed report.",
        [
          file(
            k(1012),
            "Match report - corrected.pdf",
            "application/pdf",
            pdf(["Shaheen Cricket Club v Model Town Gymkhana", "Corrected by Club Manager support", "", "Shaheen CC 97/3 (13.4)"]),
            198_656,
          ),
        ],
      ],
    ],
  ),
  ticket(1011, owner(5), { subject: "Can't sign in on my new phone", category: "account", status: "waiting_on_user", priority: "normal", source: "app" }, [
    [26 * H, "user", "I changed my phone and now the sign-in code never arrives. My old number is not in use any more."],
    [
      25 * H,
      SALEEM,
      "Sorry about that! Which e-mail did you use when you made the club? We can send the code there instead, and then you can change your phone number in More → Account.",
    ],
    [25 * H, "event", "waiting_on_user", SALEEM],
  ]),
  ticket(
    1010,
    visitor("Mahnoor Ali", "mahnoor.ali@gmail.com"),
    { subject: "Is there an Urdu version of the app?", category: "general", status: "open", priority: "normal", source: "website" },
    [[3 * H + 20, "user", "Our coach prefers Urdu. Can the app be switched to Urdu, and does the scorecard print in Urdu too?"]],
    1,
  ),
  ticket(1009, owner(1), { subject: "Need a receipt for the yearly Pro payment", category: "billing", status: "resolved", priority: "normal", source: "app" }, [
    [3 * D, "user", "Our treasurer needs a proper receipt for the PKR 9,999 we paid for Pro this year."],
    [
      2 * D + 4 * H,
      DESK,
      "Here you go. It's also in More → Billing in the app any time.",
      [
        file(
          k(1009),
          "Receipt - Pro yearly - Karachi Kings Club.pdf",
          "application/pdf",
          pdf(["Cricket Club Manager - Receipt", "Karachi Kings Club", "Pro, 1 year: PKR 9,999", "Paid with Easypaisa"]),
          88_064,
        ),
      ],
    ],
    [2 * D + 4 * H, "event", "resolved", DESK],
  ]),
  ticket(
    1008,
    member(17, "treasurer"),
    { subject: "Two team colours look the same in dark mode", category: "bug", status: "open", priority: "low", source: "app" },
    [
      [
        8 * H,
        "user",
        "In dark mode Gulberg Gladiators and Garden Town Gymkhana are almost the same blue, so the fixtures are hard to read.",
        [file(k(1008), "teams-dark-mode.png", "image/png", darkTeams, 143_360)],
      ],
    ],
    1,
  ),
  ticket(
    1007,
    visitor("Junaid Saleem", "junaid.saleem@yahoo.com", "0333 9081726"),
    { subject: "Facebook stream stops after about 20 minutes", category: "live", status: "waiting_on_user", priority: "high", source: "website" },
    [
      [2 * D + 6 * H, "user", "Every match the stream to our Facebook page stops after 20 to 25 minutes and we have to start it again."],
      [2 * D + 5 * H, "event", "in_progress", FAWAD],
      [
        2 * D + 2 * H,
        FAWAD,
        "That's usually the phone saving battery. On the camera phone, please turn off battery saving for Cricket Club Manager (Settings → Apps → Battery → Unrestricted) and keep it on charge. Does it still stop after that?",
      ],
      [2 * D + 2 * H, "event", "waiting_on_user", FAWAD],
    ],
  ),
  ticket(1006, owner(9), { subject: "Please delete our old practice club", category: "account", status: "closed", priority: "normal", source: "app" }, [
    [10 * D, "user", 'We made a test club called "Quetta Practice" by mistake. Can you remove it?'],
    [9 * D + 20 * H, SALEEM, "Done, the practice club and its two test matches are gone. Your real club is untouched."],
    [9 * D + 20 * H, "event", "resolved", SALEEM],
    [9 * D, "event", "closed", "user"],
  ]),
  ticket(
    1005,
    visitor("Faisal Mehmood", "faisal@mehmoodsports.pk", "0300 8456120"),
    { subject: "Sponsoring the Ramzan Cup in Lahore", category: "other", status: "resolved", priority: "low", source: "website" },
    [
      [5 * D, "user", "We are a sports shop in Johar Town and would like our banner on the live streams of the Ramzan Cup. Who should we talk to?"],
      [
        4 * D + 2 * H,
        FAWAD,
        "Thanks Faisal! The streams belong to the clubs, so the organiser decides. I've passed your number to the Ramzan Cup organiser at Johar Town Blasters, who will call you this week.",
      ],
      [4 * D + 2 * H, "event", "resolved", FAWAD],
    ],
  ),
  ticket(1004, owner(3), { subject: "How do I add a super over?", category: "scoring", status: "closed", priority: "normal", source: "app" }, [
    [13 * D, "user", "Match tied, how do we score the super over?"],
    [
      13 * D - 30,
      DESK,
      'When the last ball is scored and the scores are level, the app asks "Play a super over?". If you closed that, open the match and tap ⋯ → Super over.',
    ],
    [13 * D - 30, "event", "waiting_on_user", DESK],
    [13 * D - 60, "user", "Got it, thank you!"],
    [13 * D - 60, "event", "open", "user"],
    [13 * D - 70, "event", "closed", DESK],
  ]),
  ticket(
    1003,
    owner(4),
    { subject: "Promo code RAMZAN25 says it has expired", category: "billing", status: "in_progress", priority: "normal", source: "app" },
    [
      [28 * H, "user", "Our club got RAMZAN25 in the announcement yesterday, but the app says the code has expired."],
      [27 * H, "event", "in_progress", SALEEM],
    ],
  ),
  ticket(
    1002,
    owner(6),
    { subject: "Add players from our WhatsApp group", category: "general", status: "open", priority: "normal", source: "app" },
    [
      [50, "user", "We have 40 players in a WhatsApp group. Is there a way to add them all at once instead of one by one?"],
      [44, "user", "Also, can players add themselves with the invite code?"],
    ],
    2,
  ),
  ticket(
    1001,
    visitor("Omer Farooq", "omer.farooq@gmail.com"),
    { subject: "Is the app free for a small club?", category: "general", status: "closed", priority: "low", source: "website" },
    [
      [21 * D, "user", "We are 15 players and only play on Sundays. Do we have to pay?"],
      [
        20 * D + 22 * H,
        DESK,
        "No, the free plan covers a club your size: members, matches and scoring are free. Pro adds live streaming, tournaments with brackets and fee reminders, with a free trial first.",
      ],
      [20 * D + 22 * H, "event", "resolved", DESK],
      [13 * D, "event", "closed", DESK],
    ],
  ),
];

/** A ticket as a row of the list (admin_support_tickets()). */
export function ticketRow(t: DemoTicket): SupportTicket {
  const said = t.messages.filter((m) => m.kind === "message");
  const last = said[said.length - 1];
  return {
    id: t.id,
    number: t.number,
    subject: t.subject,
    category: t.category,
    status: t.status,
    priority: t.priority,
    source: t.source,
    name: t.name,
    email: t.email,
    phone: t.phone,
    userId: t.userId,
    clubId: t.clubId,
    clubName: t.clubName,
    createdAt: t.createdAt,
    updatedAt: t.updatedAt,
    lastMessageAt: t.lastMessageAt,
    lastFrom: last?.fromAdmin ? "admin" : "user",
    adminUnread: t.adminUnread,
    messages: said.length,
    files: t.messages.reduce((n, m) => n + m.files.length, 0),
    preview: (last?.body ?? "").slice(0, 160),
  };
}
