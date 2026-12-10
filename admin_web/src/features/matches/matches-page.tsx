"use client";

import { CalendarDays, Eye, EyeOff, Plus, Radio } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterBool, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { useUrlState } from "@/hooks/use-url-state";
import { useMatches } from "@/lib/data/api";
import type { Match } from "@/lib/data/types";
import { format } from "@/lib/format";

/** Two teams with their scores, the result underneath. */
export function MatchScore({ m }: { m: Match }) {
  return (
    <span className="block min-w-0">
      <span className="flex items-baseline gap-2 text-sm">
        <span className="truncate font-medium text-text">{m.teamA}</span>
        {m.scoreA && <span className="text-xs text-text-2 tabular">{m.scoreA}</span>}
      </span>
      <span className="flex items-baseline gap-2 text-sm">
        <span className="truncate font-medium text-text">{m.teamB}</span>
        {m.scoreB && <span className="text-xs text-text-2 tabular">{m.scoreB}</span>}
      </span>
      {m.result && <span className="block text-xs text-ok">{m.result}</span>}
    </span>
  );
}

const columns: Column<Match>[] = [
  { id: "match", header: "Match", className: "min-w-64 py-2", cell: (m) => <MatchScore m={m} /> },
  {
    id: "status",
    header: "Status",
    cell: (m) => (
      <span className="flex flex-wrap items-center gap-1">
        <StatusBadge status={m.status} />
        {m.streaming && (
          <Badge tone="bad">
            <Radio /> {format.compact(m.viewers)} watching
          </Badge>
        )}
      </span>
    ),
  },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (m) => <ClubCell club={{ id: m.clubId, name: m.clubName }} sub={m.tournament ?? "Friendly"} /> },
  { id: "format", header: "Format", className: "hidden lg:table-cell", cell: (m) => <span className="text-text-2">{m.format} · {format.enum(m.ballType.toUpperCase())} ball</span> },
  { id: "venue", header: "Venue", className: "hidden xl:table-cell", cell: (m) => <span className="text-text-2">{m.venue}</span> },
  { id: "public", header: "Page", className: "hidden lg:table-cell", cell: (m) => (m.isPublic ? <span className="inline-flex items-center gap-1 text-xs text-text-2"><Eye className="size-3.5" /> Public</span> : <span className="inline-flex items-center gap-1 text-xs text-muted"><EyeOff className="size-3.5" /> Private</span>) },
  { id: "when", header: "When", cell: (m) => <Time iso={m.startsAt} className="text-text-2" /> },
];

const DEFAULTS = { q: "", status: "", streaming: "" };

export function MatchesPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const list = useMatches(f);
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  return (
    <div>
      <PageHeader
        title="Matches"
        description="Every match scored in the app, from all clubs. Open one to fix the score, hide its public page or end a stuck stream."
        actions={
          <Button size="sm" variant="primary">
            <Plus /> Add match
          </Button>
        }
      />
      <DataTable
        columns={columns}
        rows={list.data ?? []}
        getRowId={(m) => m.id}
        loading={list.isLoading}
        error={list.error}
        onRowClick={() => undefined}
        onLoadMore={() => undefined}
        empty={{ icon: CalendarDays, title: filtered ? "No matches match these filters" : "No matches yet" }}
        toolbar={
          <FilterBar>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Team, club, venue, tournament" />
            <FilterSelect label="Status" value={f.status} onChange={(status) => setF({ status })} options={[{ value: "live", label: "Live" }, { value: "upcoming", label: "Upcoming" }, { value: "completed", label: "Completed" }]} />
            <FilterBool label="Streaming" value={f.streaming} onChange={(streaming) => setF({ streaming })} />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
    </div>
  );
}
