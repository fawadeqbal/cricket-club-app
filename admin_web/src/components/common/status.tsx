import { Badge, type Tone } from "@/components/ui/badge";
import { format } from "@/lib/format";

/**
 * Every status enum in the API → a badge colour, in one table, so the same
 * status looks the same on every screen.
 */
const TONE: Record<string, Tone> = {
  // club access
  PRO: "money",
  TRIAL: "trust",
  FREE: "neutral",
  EXPIRED: "warn",
  // club / member status
  ACTIVE: "ok",
  SUSPENDED: "bad",
  INACTIVE: "neutral",
  // payments
  PENDING: "warn",
  APPROVED: "ok",
  REJECTED: "bad",
  // matches
  UPCOMING: "info",
  LIVE: "bad",
  COMPLETED: "neutral",
  // support tickets
  OPEN: "info",
  IN_PROGRESS: "trust",
  WAITING_ON_USER: "money",
  RESOLVED: "ok",
  CLOSED: "neutral",
  // support priorities
  URGENT: "bad",
  HIGH: "warn",
  NORMAL: "neutral",
  LOW: "outline",
  // announcements
  DRAFT: "neutral",
  PUBLISHED: "ok",
};

const LABEL: Record<string, string> = {
  PENDING: "To check",
  PRO: "Pro",
};

export function StatusBadge({ status, className }: { status: string; className?: string }) {
  return (
    <Badge tone={TONE[status.toUpperCase()] ?? "neutral"} dot className={className}>
      {LABEL[status.toUpperCase()] ?? format.enum(status.toUpperCase())}
    </Badge>
  );
}
