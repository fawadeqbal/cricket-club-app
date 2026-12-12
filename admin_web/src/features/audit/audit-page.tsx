"use client";

import { FileClock } from "lucide-react";
import Link from "next/link";

import { Time } from "@/components/common/bits";
import { PageHeader } from "@/components/common/page";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge, type Tone } from "@/components/ui/badge";
import { Avatar } from "@/components/ui/controls";
import { useUrlState } from "@/hooks/use-url-state";
import { has, useAudit } from "@/lib/data/api";
import type { AdminAction } from "@/lib/data/types";
import { format } from "@/lib/format";

const AREA: Record<string, string> = {
  club: "Clubs",
  billing: "Billing",
  payment: "Billing",
  member: "Members",
  user: "Devices",
  player: "Players",
  team: "Teams",
  match: "Matches",
  tournament: "Tournaments",
  stream: "Streams",
  plan: "Plans",
  announcement: "Announcements",
  settings: "Settings",
  admin: "Admins",
  money: "Club money",
  support: "Support",
};
const TONE: Record<string, Tone> = {
  delete: "bad",
  suspend: "bad",
  remove: "bad",
  void: "warn",
  payment_rejected: "bad",
  stop: "warn",
  sign_out: "warn",
  publish: "ok",
  payment: "ok",
  approve: "ok",
  add: "info",
  reply: "info",
};

const verb = (a: string) => {
  // The support functions log support_reply, support_status, support_priority.
  const [area, what = ""] = (a.includes(".") ? a : a.replace(/^support_/, "support.")).split(".");
  return { area, what, label: `${AREA[area] ?? area} · ${what.replaceAll("_", " ")}`, tone: TONE[what] ?? "neutral" };
};
const link = (r: AdminAction) => {
  if (!r.targetId || r.action.endsWith(".delete")) return null;
  if (r.targetType === "club") return `/club?id=${r.targetId}`;
  if (r.targetType === "match") return `/matches?open=${r.targetId}`;
  if (r.targetType === "ticket") return `/support/ticket?id=${r.targetId}`;
  return null;
};

const columns: Column<AdminAction>[] = [
  { id: "at", header: "When", cell: (r) => <Time iso={r.at} className="text-text-2" /> },
  {
    id: "who",
    header: "Who",
    className: "hidden sm:table-cell",
    cell: (r) => (
      <span className="flex items-center gap-2">
        <Avatar name={r.actor} size={24} />
        <span className="text-text">{r.actor}</span>
      </span>
    ),
  },
  { id: "what", header: "What", cell: (r) => <Badge tone={verb(r.action).tone}>{verb(r.action).label}</Badge> },
  {
    id: "target",
    header: "On",
    className: "min-w-52",
    cell: (r) => {
      const href = link(r);
      return (
        <span className="block min-w-0">
          {href ? (
            <Link href={href} className="font-medium text-text hover:text-primary" onClick={(e) => e.stopPropagation()}>
              {r.targetName || "—"}
            </Link>
          ) : (
            <span className="font-medium text-text">{r.targetName || "—"}</span>
          )}
          {r.summary && <span className="line-clamp-1 text-xs text-muted">{r.summary}</span>}
        </span>
      );
    },
  },
];

const DEFAULTS = { q: "", area: "", who: "" };

/** Everything done in this panel: who, what, on which club or record. */
export function AuditPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const q = useAudit();
  const rows = q.data?.filter(
    (r) => (!f.area || verb(r.action).area === f.area) && (!f.who || r.actor === f.who) && has(f.q, r.targetName, r.summary, r.action, r.actor),
  );
  const people = [...new Set((q.data ?? []).map((r) => r.actor))].map((p) => ({ value: p, label: p }));
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  return (
    <div>
      <PageHeader title="Audit log" description="Everything admins did in this panel, newest first. Kept for good; nobody can edit it." />
      <DataTable
        columns={columns}
        rows={rows ?? []}
        getRowId={(r) => r.id}
        loading={q.isLoading}
        error={q.error}
        onRetry={() => void q.refetch()}
        empty={{ icon: FileClock, title: filtered ? "Nothing matches these filters" : "Nothing yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "entry", "entries")}</span>}>
            <SearchInput value={f.q} onChange={(v) => setF({ q: v })} placeholder="Club, record or details" />
            <FilterSelect
              label="Area"
              value={f.area}
              onChange={(area) => setF({ area })}
              options={Object.entries(AREA)
                .filter(([k]) => k !== "payment")
                .map(([value, label]) => ({ value, label }))}
            />
            <FilterSelect label="Who" value={f.who} onChange={(who) => setF({ who })} options={people} />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
    </div>
  );
}
