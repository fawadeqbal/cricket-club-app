// Clicks through the panel's actions on a sample-data build and checks each one
// lands: add, edit and delete across the menu, device sign-outs, the club actions, payments,
// support tickets, prices, settings and admins. Serve the build first:
//   npm run build && python3 -m http.server 3001 -d out
// Usage: ADMIN_URL=http://localhost:3001 [CHROMIUM=/path/to/chrome] node scripts/smoke.mjs
import { chromium } from "playwright";

const BASE = process.env.ADMIN_URL ?? "http://localhost:3001";
const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {});
const p = await (await b.newContext({ viewport: { width: 1440, height: 900 } })).newPage();
const errors = [];
p.on("pageerror", (e) => errors.push(`${p.url()} :: ${e.message}`));
p.on("console", (m) => m.type() === "error" && !m.text().includes("404") && errors.push(`${p.url()} :: ${m.text().slice(0, 200)}`));

const results = [];
async function step(name, fn) {
  try {
    await fn();
    results.push(`ok   ${name}`);
  } catch (e) {
    results.push(`FAIL ${name}: ${String(e.message).split("\n")[0]}`);
    await p.screenshot({ path: `/tmp/smoke-fail-${name.replace(/\W+/g, "-")}.png` }).catch(() => {});
  }
}
const go = async (path) => {
  await p.goto(`${BASE}${path}`);
  await p.waitForLoadState("networkidle");
};
const toast = (text) => p.locator("[data-sonner-toast]").filter({ hasText: text }).first().waitFor({ timeout: 5000 });
const sheet = () => p.getByRole("dialog").last();
// A cell without a link: the club cell goes to the club page instead.
const openRow = () => p.locator("tbody tr[tabindex]").first().locator("td:not(:has(a))").first().click();
const confirmWith = async (label, { reason, type } = {}) => {
  const d = p.getByRole("alertdialog").or(p.getByRole("dialog")).last();
  if (reason) await d.locator("textarea").fill(reason);
  if (type) await d.locator("input").last().fill(type);
  await d.getByRole("button", { name: label, exact: true }).click();
};
const pickClub = async () => {
  const sel = sheet().locator("select").first();
  const value = await sel.locator("option:not([disabled])").first().getAttribute("value");
  await sel.selectOption(value);
};

await step("members: add", async () => {
  await go("/members/");
  await p.getByRole("button", { name: "Add member" }).click();
  await pickClub();
  await sheet().getByLabel("Name", { exact: true }).fill("Smoke Test Member");
  await sheet().getByLabel("Phone").fill("0300 1112223");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Member saved");
  await p.getByPlaceholder("Name, phone, club").fill("Smoke Test");
  await p.getByRole("cell", { name: /Smoke Test Member/ }).waitFor();
});
await step("members: edit", async () => {
  await openRow();
  await sheet().getByLabel("Role").selectOption("scorer");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Member saved");
});
await step("members: remove", async () => {
  await openRow();
  await sheet().getByRole("button", { name: "Remove" }).click();
  await confirmWith("Remove");
  await toast("Member removed");
});
await step("members: sign a device out", async () => {
  await go("/members/");
  await openRow(); // the first member owns a club and signed up in the app
  await sheet().getByRole("region", { name: "Devices" }).getByRole("button", { name: "Sign out", exact: true }).first().click();
  await confirmWith("Sign out");
  await toast("Signed out of 1 device");
  await sheet().getByText("Signed out by an admin").first().waitFor();
});

await step("users: find an owner and open their clubs", async () => {
  await go("/users/?has=owns");
  await openRow();
  await sheet()
    .getByRole("heading", { name: /^Clubs \(/ })
    .waitFor();
  await sheet().locator('a[href*="club"][href*="id="]').first().click();
  await p.waitForURL(/\/club\/?\?id=/);
});

await step("club: give Pro", async () => {
  await go("/club/?id=club_0003");
  await p.getByRole("button", { name: /Give Pro|Extend Pro/ }).click();
  await sheet()
    .getByRole("button", { name: /^Pro until/ })
    .click();
  await toast("Pro is on");
});
await step("club: record a payment", async () => {
  await p.getByRole("button", { name: "More actions" }).click();
  await p.getByRole("menuitem", { name: "Record a payment" }).click();
  await sheet().getByRole("button", { name: "Record payment" }).click();
  await toast("Payment recorded");
});
await step("club: edit name", async () => {
  await p.getByRole("button", { name: "More actions" }).click();
  await p.getByRole("menuitem", { name: "Edit name and city" }).click();
  await sheet().getByLabel("City").fill("Multan Cantt");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Club saved");
});
await step("club: suspend and reactivate", async () => {
  await p.getByRole("button", { name: "More actions" }).click();
  await p.getByRole("menuitem", { name: "Suspend club" }).click();
  await confirmWith("Suspend", { reason: "Smoke test" });
  await toast("Club suspended");
  await p.getByRole("button", { name: "More actions" }).click();
  await p.getByRole("menuitem", { name: "Reactivate club" }).click();
  await confirmWith("Reactivate");
  await toast("Club reactivated");
});
await step("club: notes", async () => {
  await go("/club/?id=club_0003&tab=notes");
  await p.getByRole("textbox", { name: "Notes" }).fill("Called about the yearly plan (smoke test).");
  await p.getByRole("button", { name: "Save notes" }).click();
  await toast("Notes saved");
});
await step("clubs: bulk trial", async () => {
  await go("/clubs/");
  const boxes = p.locator("tbody tr").locator('button[role="checkbox"], input[type="checkbox"]');
  await boxes.nth(0).click();
  await boxes.nth(1).click();
  await p.getByRole("button", { name: /Extend trial/ }).click();
  await confirmWith("Extend trials");
  await toast("Trials extended");
});

await step("matches: add and delete", async () => {
  await go("/matches/");
  await p.getByRole("button", { name: "Add match" }).click();
  await pickClub();
  await sheet().getByLabel("Team A").fill("Smoke XI");
  await sheet().getByLabel("Team B").fill("Test XI");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Match saved");
  await p.getByPlaceholder(/Team, club/).fill("Smoke XI");
  await openRow();
  await sheet().getByRole("button", { name: "Delete" }).click();
  await confirmWith("Delete match", { type: "DELETE" });
  await toast("Match deleted");
});
await step("teams and players: add", async () => {
  await go("/teams/");
  await p.getByRole("button", { name: /Add team/ }).click();
  await pickClub();
  await sheet().getByLabel("Name", { exact: true }).fill("Smoke Strikers");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Team saved");
  await go("/players/");
  await p.getByRole("button", { name: /Add player/ }).click();
  await pickClub();
  await sheet().getByLabel("Name", { exact: true }).fill("Smoke Batter");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Player saved");
});
await step("tournaments: add", async () => {
  await go("/tournaments/");
  await p.getByRole("button", { name: /Add tournament/ }).click();
  await pickClub();
  await sheet().getByLabel("Name", { exact: true }).fill("Smoke Cup");
  await sheet().getByRole("button", { name: "Save" }).click();
  await toast("Tournament saved");
});
await step("streams: stop", async () => {
  await go("/streams/");
  await p.getByRole("button", { name: "Stop" }).first().click();
  await confirmWith("Stop stream");
  await toast("Asked the camera to stop");
});
await step("payments: approve", async () => {
  await go("/payments/");
  await openRow();
  await sheet()
    .getByRole("button", { name: /Approve/ })
    .click();
  await confirmWith("Approve and give Pro");
  await toast("Approved");
});
await step("support: open a ticket from the list", async () => {
  await go("/support/");
  await p.getByRole("tab", { name: /Needs reply/ }).waitFor();
  await p.getByRole("cell", { name: /Go live button stays grey/ }).click();
  await p.waitForURL(/\/support\/ticket\/?\?id=tkt_1014/);
  await p.getByRole("log", { name: "Conversation" }).getByText("Please help").waitFor();
});
await step("support: the phone alert's link opens the ticket", async () => {
  await go("/support/?id=tkt_1013");
  await p.waitForURL(/\/support\/ticket\/?\?id=tkt_1013/);
  await p.getByRole("heading", { name: /Paid for Pro by JazzCash/ }).waitFor();
});
await step("support: reply with a file", async () => {
  await go("/support/ticket/?id=tkt_1014");
  await p.getByRole("textbox", { name: "Reply" }).fill("Please update the camera phone to 1.4.1 (smoke).");
  await p.locator('input[type="file"]').setInputFiles({ name: "steps.txt", mimeType: "text/plain", buffer: Buffer.from("1. Update\n2. Restart") });
  await p.getByRole("list", { name: "Files to send" }).getByText("steps.txt").waitFor();
  await p.getByRole("button", { name: "Send", exact: true }).click();
  await toast("Reply sent");
  const log = p.getByRole("log", { name: "Conversation" });
  await log.getByText("Please update the camera phone to 1.4.1 (smoke).").waitFor();
  await log.getByText("steps.txt").waitFor();
  await log.getByText("marked it waiting on user").waitFor();
  if ((await p.getByRole("textbox", { name: "Reply" }).inputValue()) !== "") throw new Error("the reply box wasn't cleared");
});
await step("support: change status", async () => {
  await p.getByRole("button", { name: "Start working" }).click();
  await toast("Marked in progress");
  await p.getByRole("button", { name: "Resolve", exact: true }).click();
  await toast("Ticket resolved");
  await p.getByRole("button", { name: "Close ticket" }).click();
  await confirmWith("Close ticket");
  await toast("Ticket closed");
  await p.getByText("This ticket is closed").waitFor();
  await p.getByRole("button", { name: "Reopen to reply" }).click();
  await toast("Ticket reopened");
  await p.getByRole("textbox", { name: "Reply" }).waitFor();
});
await step("support: reply and resolve", async () => {
  await p.getByRole("textbox", { name: "Reply" }).fill("Sorted, thanks for your patience (smoke).");
  await p.getByRole("button", { name: "Send and resolve" }).click();
  await toast("ticket resolved");
  await p.getByRole("log", { name: "Conversation" }).getByText("resolved the ticket").last().waitFor();
});
await step("support: change priority", async () => {
  await p.getByLabel("Priority").selectOption("low");
  await toast("Priority: Low");
  await p
    .getByRole("navigation", { name: "Main" })
    .getByRole("link", { name: /^Support/ })
    .click(); // keeps the sample data (no reload)
  await p.waitForURL(/\/support\/?$/);
  await p.getByRole("tab", { name: /^All/ }).click();
  await p.getByPlaceholder(/subject, name/).fill("1014");
  await p.getByRole("row", { name: /#1014/ }).getByText("Resolved").waitFor();
});

await step("plans: change a price", async () => {
  await go("/plans/");
  await p.getByRole("button", { name: "Edit" }).last().click();
  await p
    .getByLabel(/a month/i)
    .first()
    .fill("1099");
  await p.getByRole("button", { name: "Save" }).click();
  await toast("Pro saved");
});
await step("payment accounts: save", async () => {
  await go("/pay-accounts/");
  await p.getByLabel("Note for clubs").fill("Use your club name as the reference (smoke).");
  await p.getByRole("button", { name: "Save" }).click();
  await toast("Payment accounts saved");
});
await step("club money: void", async () => {
  await go("/club-money/");
  await p.getByRole("button", { name: "Void" }).first().click();
  await confirmWith("Void entry", { reason: "Entered twice (smoke)" });
  await toast("Entry voided");
});
await step("announcements: add", async () => {
  await go("/announcements/");
  await p.getByRole("button", { name: "New announcement" }).click();
  await sheet().getByLabel("Title").fill("Smoke announcement");
  await sheet().getByLabel("Message").fill("Hello from the smoke test.");
  await sheet()
    .getByRole("button", { name: /Save draft/ })
    .click();
  await toast("Saved");
});
await step("website: save", async () => {
  await go("/website/");
  await p.getByLabel("Version shown").fill("9.9.9");
  await p.getByRole("button", { name: "Save" }).click();
  await toast("Website settings saved");
});
await step("admins: add", async () => {
  await go("/admins/");
  await p.getByRole("button", { name: "Add admin" }).click();
  await sheet().getByLabel("E-mail").fill("smoke@cricketclub.app");
  await sheet().getByRole("button", { name: "Add admin" }).click();
  await toast("Admin added");
});
await step("audit log: shows what was just done", async () => {
  // Sample data lives in the page: move with the menu, not a reload.
  await p.getByRole("link", { name: "Audit log" }).click();
  await p.waitForURL(/audit/);
  await p.getByText("Admins · add").first().waitFor();
});
await step("search: club and match", async () => {
  await go("/");
  await p.keyboard.press("Control+k");
  await p.keyboard.type("Lahore");
  await p.getByRole("option").first().waitFor();
  await p.keyboard.press("Enter");
  await p.waitForURL(/club\/\?id=|matches\/\?open=/);
});

console.log(results.join("\n"));
console.log(errors.length ? `console errors:\n${errors.join("\n")}` : "no console errors");
await b.close();
process.exit(results.some((r) => r.startsWith("FAIL")) || errors.length ? 1 : 0);
