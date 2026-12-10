"use client";

import { Building2, Download, Plus } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { BulkBar, FilterBar, FilterMulti, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { useUrlState } from "@/hooks/use-url-state";
import { clubAccess, useClubs } from "@/lib/data/api";
import type { Club } from "@/lib/data/types";
import { format } from "@/lib/format";

const DEFAULTS = { q: "", access: [] as string[], city: "", status: "" };
const CITIES = ["Lahore", "Karachi", "Islamabad", "Rawalpindi", "Faisalabad", "Multan", "Peshawar", "Sialkot", "Quetta", "Gujranwala"];

/** Pro until 12 Mar / Trial · 5 days left / Free / Expired 3 days ago. */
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
  { id: "club", header: "Club", className: "min-w-60", cell: (c) => <ClubCell club={c} sub={`${c.city} · ${c.ownerName}`} /> },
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
  { id: "members", header: "Members", align: "right", className: "hidden sm:table-cell", cell: (c) => <span className="tabular">{format.number(c.members)}</span> },
  { id: "matches", header: "Matches", align: "right", className: "hidden lg:table-cell", cell: (c) => <span className="tabular">{format.number(c.matches)} <span className="text-xs text-muted">· {c.matchesThisMonth} this month</span></span> },
  { id: "money", header: "Money in", align: "right", className: "hidden xl:table-cell", cell: (c) => <span className="tabular">{format.pkr(c.moneyIn)}</span> },
  { id: "active", header: "Last active", className: "hidden lg:table-cell", cell: (c) => <Time iso={c.lastActivity} className="text-text-2" /> },
  { id: "joined", header: "Joined", cell: (c) => <Time iso={c.createdAt} className="text-text-2" /> },
];

export function ClubsPage() {
  const router = useRouter();
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const list = useClubs(f);
  const filtered = Object.entries(f).some(([k, v]) => String(v) !== String(DEFAULTS[k as keyof typeof DEFAULTS]));
  const [selected, setSelected] = React.useState<Set<string>>(new Set());

  return (
    <div>
      <PageHeader
        title="Clubs"
        description="Every club using the app. Search by name, owner, city or invite code. Click a row to manage the club."
        actions={
          <>
            <Button size="sm">
              <Download /> Export CSV
            </Button>
            <Button size="sm" variant="primary">
              <Plus /> Add club
            </Button>
          </>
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
        onLoadMore={() => undefined}
        rowClassName={(c) => (c.status === "suspended" ? "opacity-70" : undefined)}
        selection={{ selected, onChange: setSelected }}
        empty={{ icon: Building2, title: filtered ? "No clubs match these filters" : "No clubs yet", description: filtered ? "Try fewer filters or a different search." : undefined }}
        toolbar={
          <>
            <FilterBar>
              <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Name, owner, city, invite code" />
              <FilterMulti label="Plan" value={f.access} onChange={(access) => setF({ access })} options={[{ value: "PRO", label: "Pro" }, { value: "TRIAL", label: "Trial" }, { value: "FREE", label: "Free" }, { value: "EXPIRED", label: "Pro expired" }]} />
              <FilterSelect label="City" value={f.city} onChange={(city) => setF({ city })} options={CITIES.map((c) => ({ value: c, label: c }))} />
              <FilterSelect label="Status" value={f.status} onChange={(status) => setF({ status })} options={[{ value: "active", label: "Active" }, { value: "suspended", label: "Suspended" }]} />
              <ResetFilters show={filtered} onReset={reset} />
            </FilterBar>
            <BulkBar count={selected.size} onClear={() => setSelected(new Set())}>
              <Button size="sm">Extend trial</Button>
              <Button size="sm" variant="primary">
                Send announcement
              </Button>
            </BulkBar>
          </>
        }
      />
    </div>
  );
}
