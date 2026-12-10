import { existsSync } from "node:fs";
import { resolve } from "node:path";

import { describe, expect, it } from "vitest";

import { clubAccess, has } from "../data/api";
import { demoBackend } from "../data/demo-backend";
import { demoAudit, demoClubs, demoMembers } from "../data/demo";
import { format } from "../format";
import { isActive, NAV } from "../nav";
import { whatsappLink } from "../phone";

describe("whatsappLink", () => {
  it("turns Pakistani numbers into wa.me links", () => {
    expect(whatsappLink("0300 1234567")).toBe("https://wa.me/923001234567");
    expect(whatsappLink("+92 300-1234567")).toBe("https://wa.me/923001234567");
    expect(whatsappLink("0092 300 1234567")).toBe("https://wa.me/923001234567");
    expect(whatsappLink("0300 1234567", "Salam, Ali")).toBe("https://wa.me/923001234567?text=Salam%2C%20Ali");
  });
  it("gives up on numbers too short to dial", () => {
    expect(whatsappLink("")).toBeNull();
    expect(whatsappLink("12345")).toBeNull();
  });
});

describe("clubAccess", () => {
  const day = 86_400_000;
  const at = (ms: number) => new Date(Date.now() + ms).toISOString();
  it("Pro until it runs out, trial while it lasts, else Free", () => {
    expect(clubAccess({ plan: "pro", planExpiresAt: at(day), trialEndsAt: null })).toBe("PRO");
    expect(clubAccess({ plan: "pro", planExpiresAt: null, trialEndsAt: null })).toBe("PRO");
    expect(clubAccess({ plan: "pro", planExpiresAt: at(-day), trialEndsAt: null })).toBe("EXPIRED");
    expect(clubAccess({ plan: "free", planExpiresAt: null, trialEndsAt: at(day) })).toBe("TRIAL");
    expect(clubAccess({ plan: "free", planExpiresAt: null, trialEndsAt: at(-day) })).toBe("FREE");
  });
});

describe("search", () => {
  it("matches any field, ignoring case and spaces around the query", () => {
    expect(has(" lions ", "Lahore Lions", null)).toBe(true);
    expect(has("karachi", "Lahore Lions", undefined, "Lahore")).toBe(false);
    expect(has("", "anything")).toBe(true);
  });
});

describe("format", () => {
  it("rupees, counts and initials", () => {
    expect(format.pkr(2800).replace(/\s/g, " ")).toBe("PKR 2,800");
    expect(format.pkr(null)).toBe("—");
    expect(format.compact(12_500)).toBe("12.5K");
    expect(format.count(1, "club")).toBe("1 club");
    expect(format.count(1200, "club")).toBe("1,200 clubs");
    expect(format.count(0, "match", "matches")).toBe("0 matches");
    expect(format.count(1, "entry", "entries")).toBe("1 entry");
    expect(format.enum("TRIAL_EXTENDED")).toBe("Trial extended");
    expect(format.initials("Lahore Lions")).toBe("LL");
  });
});

describe("navigation", () => {
  it("every menu item has a page", () => {
    for (const item of NAV.flatMap((g) => g.items)) {
      const dir = resolve(__dirname, "../../app/(panel)", `.${item.href}`);
      expect(existsSync(resolve(dir, "page.tsx")), item.href).toBe(true);
    }
  });
  it("highlights the right item, trailing slash or not", () => {
    const clubs = NAV.flatMap((g) => g.items).find((i) => i.href === "/clubs")!;
    expect(isActive("/clubs/", clubs)).toBe(true);
    expect(isActive("/club/", clubs)).toBe(true);
    expect(isActive("/club-money/", clubs)).toBe(false);
  });
});

describe("sample data backend", () => {
  it("adds, edits and removes a member, and logs each step", async () => {
    const club = demoClubs[0];
    const before = demoMembers.length;
    await demoBackend.saveMember({ clubId: club.id, name: "Test Member", phone: "03001234567", role: "member", status: "active", monthlyFee: 500 });
    const m = demoMembers.find((x) => x.name === "Test Member")!;
    expect(demoMembers).toHaveLength(before + 1);
    await demoBackend.saveMember({ ...m, role: "scorer" });
    expect(demoMembers.find((x) => x.id === m.id)?.role).toBe("scorer");
    await demoBackend.deleteMember(m.id);
    expect(demoMembers).toHaveLength(before);
    expect(demoAudit.slice(0, 3).map((a) => a.action)).toEqual(["member.delete", "member.update", "member.add"]);
  });

  it("lists a member's devices and signs them out", async () => {
    const m = demoMembers.find((x) => x.userId)!;
    const d = (await demoBackend.userDevices(m.userId!))!;
    expect(d.sessions.length).toBeGreaterThan(0);
    expect(await demoBackend.userDevices(m.userId!)).toEqual(d); // the same devices every time
    expect(await demoBackend.signOutDevices(m.userId!, m.name, d.sessions[0].id)).toBe(1);
    expect((await demoBackend.userDevices(m.userId!))!.sessions).toHaveLength(d.sessions.length - 1);
    await demoBackend.signOutDevices(m.userId!, m.name);
    const after = (await demoBackend.userDevices(m.userId!))!;
    expect(after.sessions).toEqual([]);
    expect(after.history[0]).toMatchObject({ kind: "signed_out_remote", byDevice: "admin" });
    expect(demoAudit[0]).toMatchObject({ action: "user.sign_out", targetName: m.name });
    expect(demoMembers.filter((x) => !x.hasAccount).every((x) => x.userId === null)).toBe(true);
  });
});
