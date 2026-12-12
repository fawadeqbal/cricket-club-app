import type { SupportTicket, TicketCategory, TicketPriority, TicketStatus } from "./data/types";

/**
 * The rules of a support ticket, as the database has them
 * (supabase/migrations/20270118000000_support_tickets.sql), so the panel only
 * offers what the database will accept.
 *
 *   open → in_progress → waiting_on_user → resolved → closed
 */
export const TICKET_STATUSES: TicketStatus[] = ["open", "in_progress", "waiting_on_user", "resolved", "closed"];
export const TICKET_PRIORITIES: TicketPriority[] = ["urgent", "high", "normal", "low"];
export const TICKET_CATEGORIES: TicketCategory[] = ["general", "account", "billing", "scoring", "live", "bug", "other"];

export const STATUS_LABEL: Record<TicketStatus, string> = {
  open: "Open",
  in_progress: "In progress",
  waiting_on_user: "Waiting on user",
  resolved: "Resolved",
  closed: "Closed",
};
export const PRIORITY_LABEL: Record<TicketPriority, string> = { low: "Low", normal: "Normal", high: "High", urgent: "Urgent" };
export const CATEGORY_LABEL: Record<TicketCategory, string> = {
  general: "General",
  account: "Account and sign-in",
  billing: "Billing and Pro",
  scoring: "Scoring",
  live: "Live and streaming",
  bug: "Something's broken",
  other: "Other",
};

/** Where an admin may move a ticket from each state (only an admin reopens a closed one). */
export const MOVES: Record<TicketStatus, TicketStatus[]> = {
  open: ["in_progress", "waiting_on_user", "resolved", "closed"],
  in_progress: ["open", "waiting_on_user", "resolved", "closed"],
  waiting_on_user: ["open", "in_progress", "resolved", "closed"],
  resolved: ["open", "closed"],
  closed: ["open"],
};
export const canMove = (from: TicketStatus, to: TicketStatus) => MOVES[from].includes(to);

/** The button for each move. Back to open is "Reopen" from resolved or closed. */
export function moveLabel(from: TicketStatus, to: TicketStatus): string {
  switch (to) {
    case "open":
      return from === "resolved" || from === "closed" ? "Reopen" : "Mark as open";
    case "in_progress":
      return "Start working";
    case "waiting_on_user":
      return "Waiting on user";
    case "resolved":
      return "Resolve";
    case "closed":
      return "Close ticket";
  }
}

/** The usual next steps, shown as buttons; the rest of the allowed moves go in the ⋯ menu. */
export function mainMoves(from: TicketStatus): TicketStatus[] {
  const main: Record<TicketStatus, TicketStatus[]> = {
    open: ["in_progress", "resolved"],
    in_progress: ["resolved"],
    waiting_on_user: ["in_progress", "resolved"],
    resolved: ["open", "closed"],
    closed: ["open"],
  };
  return main[from];
}

/** Where an admin's reply leaves the ticket (admin_support_reply): open and in progress move to waiting on user. */
export function afterReply(from: TicketStatus, to?: TicketStatus | null): TicketStatus {
  if (to) return to;
  return from === "open" || from === "in_progress" ? "waiting_on_user" : from;
}

/** A change of state in the conversation, in words. */
export function eventText(status: string, fromAdmin: boolean, author: string): string {
  if (!fromAdmin)
    return status === "open"
      ? `${author} wrote again, so it's open`
      : status === "closed"
        ? `${author} closed the ticket`
        : `${author} moved it to ${status.replace(/_/g, " ")}`;
  switch (status) {
    case "open":
      return `${author} reopened the ticket`;
    case "in_progress":
      return `${author} marked it in progress`;
    case "waiting_on_user":
      return `${author} marked it waiting on user`;
    case "resolved":
      return `${author} resolved the ticket`;
    case "closed":
      return `${author} closed the ticket`;
    default:
      return `${author} moved it to ${status.replace(/_/g, " ")}`;
  }
}

/** Needs an answer from us: open, or they wrote and nobody has read it yet (closed ones aside). */
export const needsReply = (t: Pick<SupportTicket, "status" | "adminUnread">) => t.status === "open" || (t.adminUnread > 0 && t.status !== "closed");

export type SupportTab = "reply" | "in_progress" | "waiting_on_user" | "resolved" | "closed" | "all";
export const SUPPORT_TABS: { value: SupportTab; label: string }[] = [
  { value: "reply", label: "Needs reply" },
  { value: "in_progress", label: "In progress" },
  { value: "waiting_on_user", label: "Waiting on user" },
  { value: "resolved", label: "Resolved" },
  { value: "closed", label: "Closed" },
  { value: "all", label: "All" },
];
export function inTab(t: SupportTicket, tab: string): boolean {
  if (tab === "all") return true;
  if (tab === "reply") return needsReply(t);
  return t.status === tab;
}

const RANK: Record<TicketPriority, number> = { urgent: 3, high: 2, normal: 1, low: 0 };

export interface SupportFilters {
  tab: string;
  q: string;
  source: string;
  priority: string;
}

/**
 * The list as the Support screen shows it. Search covers the number (with or
 * without #), subject, name, e-mail and club. Needs reply puts the most urgent
 * first, then whoever has waited longest; the other tabs show the latest first.
 */
export function filterTickets(rows: SupportTicket[], f: SupportFilters): SupportTicket[] {
  const q = f.q.trim().toLowerCase().replace(/^#/, "");
  return rows
    .filter((t) => inTab(t, f.tab))
    .filter((t) => !f.source || t.source === f.source)
    .filter((t) => !f.priority || t.priority === f.priority)
    .filter((t) => !q || String(t.number) === q || [t.subject, t.name, t.email, t.clubName, t.phone].some((x) => (x ?? "").toLowerCase().includes(q)))
    .sort((a, b) =>
      f.tab === "reply"
        ? RANK[b.priority] - RANK[a.priority] || a.lastMessageAt.localeCompare(b.lastMessageAt)
        : b.lastMessageAt.localeCompare(a.lastMessageAt),
    );
}

export const tabCounts = (rows: SupportTicket[]) =>
  Object.fromEntries(SUPPORT_TABS.map((t) => [t.value, rows.filter((r) => inTab(r, t.value)).length])) as Record<SupportTab, number>;

// ---------------------------------------------------------------- files
export const MAX_FILES = 5;
export const MAX_FILE_BYTES = 10 * 1024 * 1024;
/** What the support-files bucket takes. */
export const FILE_TYPES: Record<string, string> = {
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  png: "image/png",
  webp: "image/webp",
  heic: "image/heic",
  gif: "image/gif",
  pdf: "application/pdf",
  txt: "text/plain",
  mp4: "video/mp4",
};
export const FILE_ACCEPT = [...new Set(Object.values(FILE_TYPES)), ...Object.keys(FILE_TYPES).map((x) => `.${x}`)].join(",");

/** The file's type, from the browser or else its extension ("" when the bucket won't take it). */
export function fileType(f: { name: string; type: string }): string {
  const byExt = FILE_TYPES[f.name.split(".").pop()?.toLowerCase() ?? ""] ?? "";
  if (f.type && Object.values(FILE_TYPES).includes(f.type)) return f.type;
  return byExt;
}

/** Why a file can't be sent, or null when it can. */
export function fileProblem(f: { name: string; type: string; size: number }): string | null {
  if (!fileType(f)) return `${f.name}: photos, PDFs, text files and MP4 videos only`;
  if (f.size > MAX_FILE_BYTES) return `${f.name} is over 10 MB`;
  return null;
}

/** A storage-safe file name: letters, digits, dot, dash and underscore, at most 80 characters, keeping the extension. */
export function safeFileName(name: string): string {
  const clean = name
    .normalize("NFKD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/[^\w.-]+/g, "-")
    .replace(/-{2,}/g, "-")
    .replace(/-+\./g, ".")
    .replace(/^[-.]+|-+$/g, "");
  if (!clean || clean.startsWith(".")) return `file${clean}`;
  if (!clean.includes(".") && /\.\w{1,5}$/.test(name)) return `file.${clean}`;
  if (clean.length <= 80) return clean;
  const dot = clean.lastIndexOf(".");
  const ext = dot > 0 && clean.length - dot <= 6 ? clean.slice(dot) : "";
  return clean.slice(0, 80 - ext.length) + ext;
}

/** Where a new file goes in the ticket's folder: t/<fileKey>/<random>-<safe name>. */
export function supportFilePath(fileKey: string, name: string, random: string): string {
  return `t/${fileKey}/${random}-${safeFileName(name)}`;
}

export const isImage = (type: string, name = "") => type.startsWith("image/") || /\.(jpe?g|png|webp|gif|heic)$/i.test(name);

/** 2048 → "2 KB". */
export function fileSize(bytes: number): string {
  if (!bytes) return "";
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}
