"use client";

import { Building2, CalendarPlus, Download } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { BulkBar, FilterBar, FilterMulti, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, clubAccess, clubWide, useAllClubs, useClubs } from "@/lib/data/api";
import type { Club } from "@/lib/data/types";
import { format } from "@/lib/format";

const DEFAULTS = { q: "", access: [] as string[], city: "", status: "" };
const ACCESS_LABEL = { PRO: "Pro", TRIAL: "Trial", FREE: "Free", EXPIRED: "Pro expired" } as const;

/** Pro till 12 Mar / Trial till … / Free / Expired 3 days ago. */
export function AccessBadge({ club }: { club: Club }) {
  const a = clubAccess(club);
  const until = a === "PRO" ? club.planExpiresAt : a === "TRIAL" ? club.trialEndsAt : a === "EXPIRED" ? club.planExpiresAt : null;
  return (
    <span className="flex items-center gap-1.5">
      <StatusBadge status={a} />
      {until && <span className="text-xs text-muted">{a === "EXPIRED" ? format.ago(until) : `till ${format.date(until)}`}</span>}
    </span>
  );
}

const columns: Column<Club>[] = [
  { id: "club", header: "Club", className: "min-w-60", cell: (c) => <ClubCell club={c} sub={[c.city, c.ownerName].filter(Boolean).join(" · ") || "—"} /> },
  { id: "plan", header: "Plan", cell: (c) => <AccessBadge club={c} /> },
  {
    id: "state",
    header: "State",
    className: "hidden md:table-cell",
    cell: (c) => (
      <span className="flex flex-wrap gap-1">
        {c.status === "suspended" && <StatusBadge status="SUSPENDED" />}
        {c.pendingPayments > 0 && <Badge tone="warn">Payment to check</Badge>}
        {c.status === "active" && !c.pendingPayments && <span className="text-xs text-muted">—</span>}
      </span>
    ),
  },
  {
    id: "members",
    header: "Members",
    align: "right",
    className: "hidden sm:table-cell",
    cell: (c) => <span className="tabular">{format.number(c.members)}</span>,
  },
  {
    id: "matches",
    header: "Matches",
    align: "right",
    className: "hidden lg:table-cell",
    cell: (c) => (
      <span className="tabular">
        {format.number(c.matches)} <span className="text-xs text-muted">· {c.matchesThisMonth} this month</span>
      </span>
    ),
  },
  { id: "money", header: "Money in", align: "right", className: "hidden xl:table-cell", cell: (c) => <span className="tabular">{format.pkr(c.moneyIn)}</span> },
  { id: "active", header: "Last active", className: "hidden lg:table-cell", cell: (c) => <Time iso={c.lastActivity} className="text-text-2" /> },
  { id: "joined", header: "Joined", cell: (c) => <Time iso={c.createdAt} className="text-text-2" /> },
];

function toCsv(rows: Club[]) {
  const esc = (v: unknown) => `"${String(v ?? "").replaceAll('"', '""')}"`;
  const head = [
    "Club",
    "City",
    "Owner",
    "Owner e-mail",
    "Owner phone",
    "Plan now",
    "Pro until",
    "Trial ends",
    "Status",
    "Members",
    "Matches",
    "Tournaments",
    "Money in",
    "Money out",
    "Last active",
    "Joined",
    "Invite code",
  ];
  const body = rows.map((c) =>
    [
      c.name,
      c.city,
      c.ownerName,
      c.ownerEmail,
      c.ownerPhone,
      ACCESS_LABEL[clubAccess(c)],
      c.planExpiresAt?.slice(0, 10),
      c.trialEndsAt?.slice(0, 10),
      c.status,
      c.members,
      c.matches,
      c.tournaments,
      c.moneyIn,
      c.moneyOut,
      c.lastActivity?.slice(0, 10),
      c.createdAt.slice(0, 10),
      c.inviteCode,
    ]
      .map(esc)
      .join(","),
  );
  return [head.map(esc).join(","), ...body].join("\n");
}

export function ClubsPage() {
  const router = useRouter();
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const list = useClubs(f);
  const all = useAllClubs();
  const cities = [...new Set((all.data ?? []).map((c) => c.city).filter(Boolean))]
    .sort()
    .map((c) => ({ value: c, label: c, count: (all.data ?? []).filter((x) => x.city === c).length }));
  const filtered = Object.entries(f).some(([k, v]) => String(v) !== String(DEFAULTS[k as keyof typeof DEFAULTS]));
  const [selected, setSelected] = React.useState<Set<string>>(new Set());
  const can = useCan();
  const confirm = useConfirm();
  const trial = useAction(
    async (v: { ids: string[]; days: number }) => {
      for (const id of v.ids) await backend().extendTrial(id, v.days);
    },
    { success: "Trials extended", invalidate: clubWide, onSuccess: () => setSelected(new Set()) },
  );

  const exportCsv = () => {
    const blob = new Blob([`﻿${toCsv(list.data ?? [])}`], { type: "text/csv;charset=utf-8" });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = `clubs-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(a.href);
  };

  return (
    <div>
      <PageHeader
        title="Clubs"
        description="Every club using the app. Search by name, owner, city or invite code. Click a row to manage the club."
        actions={
          <Button size="sm" onClick={exportCsv} disabled={!list.data?.length}>
            <Download /> Export CSV
          </Button>
        }
      />
      <DataTable
        columns={columns}
        rows={list.data ?? []}
        getRowId={(c) => c.id}
        loading={list.isLoading}
        error={list.error}
        onRetry={() => void list.refetch()}
        onRowClick={(c) => router.push(`/club?id=${c.id}`)}
        rowClassName={(c) => (c.status === "suspended" ? "opacity-70" : undefined)}
        selection={can("billing") || can("clubs") ? { selected, onChange: setSelected, isSelectable: (c) => clubAccess(c) !== "PRO" } : undefined}
        empty={{
          icon: Building2,
          title: filtered ? "No clubs match these filters" : "No clubs yet",
          description: filtered ? "Try fewer filters or a different search." : undefined,
        }}
        toolbar={
          <>
            <FilterBar end={<span className="text-xs text-muted tabular">{format.count(list.data?.length ?? 0, "club")}</span>}>
              <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Name, owner, city, invite code" />
              <FilterMulti
                label="Plan"
                value={f.access}
                onChange={(access) => setF({ access })}
                options={Object.entries(ACCESS_LABEL).map(([value, label]) => ({ value, label }))}
              />
              <FilterSelect label="City" value={f.city} onChange={(city) => setF({ city })} options={cities} />
              <FilterSelect
                label="Status"
                value={f.status}
                onChange={(status) => setF({ status })}
                options={[
                  { value: "active", label: "Active" },
                  { value: "suspended", label: "Suspended" },
                ]}
              />
              <ResetFilters show={filtered} onReset={reset} />
            </FilterBar>
            <BulkBar count={selected.size} onClear={() => setSelected(new Set())}>
              <Button
                size="sm"
                variant="primary"
                loading={trial.isPending}
                onClick={() =>
                  void confirm({
                    title: `Give ${format.count(selected.size, "club")} 7 more trial days?`,
                    description: "Each gets Pro features for 7 more days, then goes back to Free on its own.",
                    confirmLabel: "Extend trials",
                    action: () => trial.mutateAsync({ ids: [...selected], days: 7 }),
                  })
                }
              >
                <CalendarPlus /> Extend trial 7 days
              </Button>
            </BulkBar>
          </>
        }
      />
    </div>
  );
}
