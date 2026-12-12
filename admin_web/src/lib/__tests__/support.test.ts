import { describe, expect, it } from "vitest";

import { demoBackend } from "../data/demo-backend";
import { demoSupportFiles, demoTickets } from "../data/demo-support";
import { demoAudit } from "../data/demo";
import type { SupportTicket, TicketStatus } from "../data/types";
import {
  afterReply,
  canMove,
  eventText,
  fileProblem,
  fileType,
  filterTickets,
  mainMoves,
  MOVES,
  moveLabel,
  needsReply,
  safeFileName,
  supportFilePath,
  tabCounts,
  TICKET_STATUSES,
} from "../support";

const row = (o: Partial<SupportTicket>): SupportTicket => ({
  id: "t",
  number: 1,
  subject: "Help",
  category: "general",
  status: "open",
  priority: "normal",
  source: "app",
  name: "Ali Raza",
  email: "ali@example.com",
  phone: "",
  userId: null,
  clubId: null,
  clubName: "",
  createdAt: "2026-12-01T10:00:00Z",
  updatedAt: "2026-12-01T10:00:00Z",
  lastMessageAt: "2026-12-01T10:00:00Z",
  lastFrom: "user",
  adminUnread: 0,
  messages: 1,
  files: 0,
  preview: "",
  ...o,
});

describe("ticket moves (as support_private.move allows them)", () => {
  it("matches the database's table", () => {
    expect(MOVES).toEqual({
      open: ["in_progress", "waiting_on_user", "resolved", "closed"],
      in_progress: ["open", "waiting_on_user", "resolved", "closed"],
      waiting_on_user: ["open", "in_progress", "resolved", "closed"],
      resolved: ["open", "closed"],
      closed: ["open"],
    });
    expect(canMove("resolved", "in_progress")).toBe(false);
    expect(canMove("closed", "resolved")).toBe(false);
    expect(canMove("closed", "open")).toBe(true);
  });
  it("only offers allowed moves as buttons, never the current state", () => {
    for (const s of TICKET_STATUSES)
      for (const to of mainMoves(s)) {
        expect(canMove(s, to), `${s} → ${to}`).toBe(true);
        expect(to).not.toBe(s);
      }
  });
  it("names each move", () => {
    expect(moveLabel("open", "in_progress")).toBe("Start working");
    expect(moveLabel("closed", "open")).toBe("Reopen");
    expect(moveLabel("resolved", "open")).toBe("Reopen");
    expect(moveLabel("in_progress", "open")).toBe("Mark as open");
    expect(moveLabel("open", "resolved")).toBe("Resolve");
  });
  it("a reply moves open and in-progress tickets to waiting on user, unless told otherwise", () => {
    expect(afterReply("open")).toBe("waiting_on_user");
    expect(afterReply("in_progress")).toBe("waiting_on_user");
    expect(afterReply("waiting_on_user")).toBe("waiting_on_user");
    expect(afterReply("resolved")).toBe("resolved");
    expect(afterReply("open", "resolved")).toBe("resolved");
  });
  it("tells a change of state in words", () => {
    expect(eventText("in_progress", true, "Fawad")).toBe("Fawad marked it in progress");
    expect(eventText("open", false, "Ali")).toBe("Ali wrote again, so it's open");
    expect(eventText("closed", false, "Ali")).toBe("Ali closed the ticket");
  });
});

describe("the support list", () => {
  const rows = [
    row({ id: "a", number: 1001, status: "open", priority: "normal", lastMessageAt: "2026-12-01T09:00:00Z" }),
    row({ id: "b", number: 1002, status: "open", priority: "urgent", lastMessageAt: "2026-12-01T11:00:00Z", source: "website" }),
    row({ id: "c", number: 1003, status: "in_progress", adminUnread: 1, lastMessageAt: "2026-12-01T12:00:00Z", clubName: "Lahore Lions CC" }),
    row({ id: "d", number: 1004, status: "waiting_on_user", lastMessageAt: "2026-12-01T13:00:00Z" }),
    row({ id: "e", number: 1005, status: "closed", adminUnread: 2, lastMessageAt: "2026-12-01T14:00:00Z" }),
  ];
  const f = { tab: "reply", q: "", source: "", priority: "" };

  it("needs reply: open, or an unread reply on a ticket that isn't closed", () => {
    expect(rows.filter(needsReply).map((r) => r.id)).toEqual(["a", "b", "c"]);
    expect(tabCounts(rows)).toEqual({ reply: 3, in_progress: 1, waiting_on_user: 1, resolved: 0, closed: 1, all: 5 });
  });
  it("puts the most urgent first, then whoever waited longest", () => {
    expect(filterTickets(rows, f).map((r) => r.id)).toEqual(["b", "a", "c"]);
    expect(filterTickets(rows, { ...f, tab: "all" }).map((r) => r.id)).toEqual(["e", "d", "c", "b", "a"]);
  });
  it("searches the number, subject, name, e-mail and club, and filters by source and priority", () => {
    expect(filterTickets(rows, { ...f, tab: "all", q: "#1004" }).map((r) => r.id)).toEqual(["d"]);
    expect(filterTickets(rows, { ...f, tab: "all", q: "1004" }).map((r) => r.id)).toEqual(["d"]);
    expect(filterTickets(rows, { ...f, tab: "all", q: "lions" }).map((r) => r.id)).toEqual(["c"]);
    expect(filterTickets(rows, { ...f, tab: "all", source: "website" }).map((r) => r.id)).toEqual(["b"]);
    expect(filterTickets(rows, { ...f, tab: "all", priority: "urgent" }).map((r) => r.id)).toEqual(["b"]);
  });
});

describe("support files", () => {
  it("keeps names safe for storage, with the extension", () => {
    expect(safeFileName("Match report (final).pdf")).toBe("Match-report-final.pdf");
    expect(safeFileName("ٹکٹ.png")).toBe("file.png");
    expect(safeFileName("")).toBe("file");
    expect(safeFileName("../../etc/passwd")).toBe("etc-passwd");
    expect(safeFileName(`${"a".repeat(200)}.jpeg`)).toMatch(/^a{75}\.jpeg$/);
    expect(supportFilePath("k-1", "My photo.JPG", "ab12")).toBe("t/k-1/ab12-My-photo.JPG");
  });
  it("takes what the bucket takes, up to 10 MB", () => {
    expect(fileType({ name: "x.HEIC", type: "" })).toBe("image/heic");
    expect(fileType({ name: "x.exe", type: "application/octet-stream" })).toBe("");
    expect(fileProblem({ name: "a.pdf", type: "application/pdf", size: 1000 })).toBeNull();
    expect(fileProblem({ name: "a.zip", type: "application/zip", size: 1000 })).toMatch(/only/);
    expect(fileProblem({ name: "a.mp4", type: "video/mp4", size: 11 * 1024 * 1024 })).toMatch(/over 10 MB/);
  });
});

describe("sample support desk", () => {
  it("has app and website tickets in every state, and a thread with a photo and a PDF", async () => {
    const list = await demoBackend.supportTickets();
    expect(new Set(list.map((t) => t.source))).toEqual(new Set(["app", "website"]));
    expect(new Set(list.map((t) => t.status))).toEqual(new Set<TicketStatus>(TICKET_STATUSES));
    const t = await demoBackend.supportThread("tkt_1012");
    const files = t.messages.flatMap((m) => m.files);
    expect(files.some((f) => f.type.startsWith("image/"))).toBe(true);
    expect(files.some((f) => f.type === "application/pdf")).toBe(true);
    expect(files.every((f) => demoSupportFiles[f.path])).toBe(true);
    expect((await demoBackend.dashboard(7)).queues.supportToAnswer).toBe(list.filter(needsReply).length);
  });

  it("reads, replies with a file, resolves, closes, reopens, as the database would", async () => {
    const id = "tkt_1002";
    expect(demoTickets.find((x) => x.id === id)!.adminUnread).toBe(2);
    await demoBackend.supportThread(id);
    expect((await demoBackend.supportTickets()).find((x) => x.id === id)!.adminUnread).toBe(0);

    const t = await demoBackend.supportThread(id);
    const up = await demoBackend.supportUpload(t.fileKey, new File(["hello"], "steps.txt", { type: "text/plain" }));
    expect(up.path.startsWith(`t/${t.fileKey}/`)).toBe(true);
    let r = await demoBackend.supportReply(id, "  You can share the invite code in the group.  ", [up]);
    expect(r.status).toBe("waiting_on_user");
    expect(r.messages.slice(-2).map((m) => [m.kind, m.body])).toEqual([
      ["message", "You can share the invite code in the group."],
      ["event", "waiting_on_user"],
    ]);
    expect(r.messages.at(-2)!.files[0]).toMatchObject({ name: "steps.txt", size: 5, type: "text/plain" });
    expect(await demoBackend.supportFileUrl(up.path)).toMatch(/^blob:/);
    expect(demoAudit[0]).toMatchObject({ action: "support_reply", targetType: "ticket", targetId: id });

    await expect(demoBackend.supportReply(id, "   ", [])).rejects.toThrow(/Write a message/);
    r = await demoBackend.supportReply(id, "Closing this as sorted.", [], "resolved");
    expect(r.status).toBe("resolved");
    expect(r.resolvedAt).toBeTruthy();
    await expect(demoBackend.supportSet(id, { status: "in_progress" })).rejects.toThrow(/can't be moved/);
    r = await demoBackend.supportSet(id, { status: "closed", priority: "high" });
    expect(r).toMatchObject({ status: "closed", priority: "high" });
    await expect(demoBackend.supportReply(id, "One more thing", [])).rejects.toThrow(/Reopen the ticket/);
    r = await demoBackend.supportSet(id, { status: "open" });
    expect(r).toMatchObject({ status: "open", closedAt: null, resolvedAt: null });
  });
});
