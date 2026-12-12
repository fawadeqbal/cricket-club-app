// Screenshot tour: every screen, plus the sheets and dialogs, in light and dark.
// Serve a sample-data build first:  npm run build && python3 -m http.server 3001 -d out
// Usage: ADMIN_URL=http://localhost:3001 OUT=./shots [ONLY=clubs,club] [THEMES=light] [CHROMIUM=/path/to/chrome] node scripts/tour.mjs
import { mkdirSync } from "node:fs";

import { chromium } from "playwright";

const BASE = process.env.ADMIN_URL ?? "http://localhost:3001";
const OUT = process.env.OUT ?? "./shots";
const ONLY = process.env.ONLY?.split(",");
mkdirSync(OUT, { recursive: true });

const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
const ctx = await b.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: Number(process.env.DPR ?? 2) });
const p = await ctx.newPage();
const errors = [];
p.on("pageerror", (e) => errors.push(`${p.url()} :: ${e.message}`));
// Next prefetches routes as links come into view; a 404 there is not an error on the page.
p.on("console", (m) => m.type() === "error" && !m.text().includes("404") && errors.push(`${p.url()} :: ${m.text().slice(0, 200)}`));

const row = () => p.locator("tbody tr[tabindex]").first().click();
const shots = [
  ["dashboard", "/"],
  ["live", "/live/"],
  ["marketing", "/marketing/", null, true],
  ["marketing-visits", "/marketing/visits/"],
  ["marketing-channels", "/marketing/all/?list=channels"],
  ["clubs", "/clubs/"],
  ["club", "/club/?id=club_0003"],
  ["club-give-pro", "/club/?id=club_0003", () => p.getByRole("button", { name: /Give Pro|Extend Pro/ }).click()],
  ["users", "/users/"],
  ["user-sheet", "/users/", () => p.locator("tbody tr[tabindex]").nth(3).locator("td").first().click()],
  ["members", "/members/"],
  ["member-sheet", "/members/", row],
  ["players", "/players/"],
  ["teams", "/teams/"],
  ["team-sheet", "/teams/", row],
  ["matches", "/matches/"],
  ["match-sheet", "/matches/", row],
  ["tournaments", "/tournaments/"],
  ["streams", "/streams/"],
  ["payments", "/payments/"],
  ["payment-sheet", "/payments/", row],
  ["support", "/support/"],
  // From the top of the conversation: the photos, then the PDFs both ways.
  ["support-ticket", "/support/ticket/?id=tkt_1012", () => p.getByRole("log", { name: "Conversation" }).evaluate((el) => el.scrollTo(0, 0))],
  [
    "support-reply",
    "/support/ticket/?id=tkt_1012",
    async () => {
      // A photo (a crop of the page itself) and a PDF waiting to go with the reply.
      const photo = await p.screenshot({ clip: { x: 300, y: 200, width: 480, height: 360 } });
      await p.locator('input[type="file"]').setInputFiles([
        { name: "scorecard-fixed.png", mimeType: "image/png", buffer: photo },
        { name: "How to undo a ball.pdf", mimeType: "application/pdf", buffer: Buffer.from("%PDF-1.4\n%%EOF\n") },
      ]);
      await p
        .getByRole("textbox", { name: "Reply" })
        .fill(
          "The fix is live in version 1.4.1 on Google Play. Update both scoring phones and the totals will stay right after an undo.\n\nI've attached the corrected scorecard and a short guide for your scorers.",
        );
    },
  ],
  ["billing", "/billing/"],
  ["plans", "/plans/"],
  ["promo-codes", "/promo-codes/"],
  ["promo-sheet", "/promo-codes/", row],
  ["referrals", "/referrals/"],
  ["pay-accounts", "/pay-accounts/"],
  ["club-money", "/club-money/"],
  ["announcements", "/announcements/"],
  ["announcement-sheet", "/announcements/", () => p.getByRole("button", { name: "New announcement" }).click()],
  ["website", "/website/"],
  ["settings", "/settings/"],
  ["admins", "/admins/"],
  ["audit", "/audit/"],
  [
    "palette",
    "/clubs/",
    async () => {
      await p.keyboard.press("Control+k");
      await p.keyboard.type("lahore");
      await p.waitForTimeout(700);
    },
  ],
  [
    "suspend-confirm",
    "/club/?id=club_0003",
    async () => {
      await p.getByRole("button", { name: "More actions" }).click();
      await p.getByRole("menuitem", { name: /Suspend club/ }).click();
    },
  ],
];

for (const theme of (process.env.THEMES ?? "light,dark").split(",")) {
  await p.goto(`${BASE}/`);
  await p.evaluate((t) => localStorage.setItem("cricket-admin-theme", t), theme);
  for (const [name, path, act, full] of shots) {
    if (ONLY && !ONLY.includes(name)) continue;
    await p.goto(`${BASE}${path}`);
    await p.waitForLoadState("networkidle");
    await p.waitForTimeout(700);
    if (act) {
      await act();
      await p.waitForTimeout(600);
    }
    await p.screenshot({ path: `${OUT}/${theme}-${name}.png`, fullPage: !!full });
  }
}
console.log(errors.length ? errors.join("\n") : "no console errors");
await b.close();
process.exit(errors.length ? 1 : 0);
