// Screenshot tour (light + dark). Serve `out/` first, e.g. `npx serve out -l 3001`.
// Usage: ADMIN_URL=http://localhost:3001 OUT=./shots node scripts/tour.mjs
import { chromium } from "playwright";
const BASE = process.env.ADMIN_URL ?? "http://localhost:3001";
const OUT = process.env.OUT ?? "./shots";
const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
const ctx = await b.newContext({ viewport: { width: 1440, height: 900 }, deviceScaleFactor: Number(process.env.DPR ?? 2) });
const p = await ctx.newPage();
const errors = [];
p.on("pageerror", (e) => errors.push(`${p.url()} :: ${e.message}`));
p.on("console", (m) => m.type() === "error" && !m.text().includes("404") && errors.push(`${p.url()} :: ${m.text().slice(0, 200)}`));
const shots = [
  ["dashboard", "/"],
  ["clubs", "/clubs/"],
  ["club", "/club/?id=club_0003"],
  ["payments", "/payments/"],
  [
    "payment-sheet",
    "/payments/",
    async () => {
      await p.locator("tbody tr[tabindex]").first().click();
    },
  ],
  ["matches", "/matches/"],
  [
    "palette",
    "/clubs/",
    async () => {
      await p.keyboard.press("Control+k");
      await p.keyboard.type("lahore");
      await p.waitForTimeout(700);
    },
  ],
];
for (const theme of ["light", "dark"]) {
  await p.goto(`${BASE}/`);
  await p.evaluate((t) => localStorage.setItem("cricket-admin-theme", t), theme);
  for (const [name, path, act] of shots) {
    await p.goto(`${BASE}${path}`);
    await p.waitForTimeout(900);
    if (act) {
      await act();
      await p.waitForTimeout(500);
    }
    await p.screenshot({ path: `${OUT}/${theme}-${name}.png` });
  }
}
console.log(errors.length ? errors.join("\n") : "no console errors");
await b.close();
