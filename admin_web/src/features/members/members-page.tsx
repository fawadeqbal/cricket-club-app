"use client";

import { Plus, Users } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterBool, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { has, useClubOptions, useMembers } from "@/lib/data/api";
import type { Member } from "@/lib/data/types";
import { format } from "@/lib/format";

import { MemberSheet, ROLES, roleLabel } from "./member-sheet";

export const roleTone = (r: string) =>
  (r === "owner" ? "primary" : r === "treasurer" ? "money" : r === "admin" ? "trust" : r === "scorer" ? "info" : "neutral") as "primary";

const columns: Column<Member>[] = [
  {
    id: "name",
    header: "Member",
    className: "min-w-48",
    cell: (m) => (
      <span>
        <span className="block font-medium text-text">{m.name}</span>
        <span className="text-xs text-muted">{m.phone || "No phone"}</span>
      </span>
    ),
  },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (m) => <ClubCell club={{ id: m.clubId, name: m.clubName }} /> },
  { id: "role", header: "Role", cell: (m) => <Badge tone={roleTone(m.role)}>{roleLabel(m.role)}</Badge> },
  {
    id: "fee",
    header: "Monthly fee",
    align: "right",
    className: "hidden sm:table-cell",
    cell: (m) => <span className="tabular">{format.pkr(m.monthlyFee)}</span>,
  },
  {
    id: "app",
    header: "In the app",
    className: "hidden lg:table-cell",
    cell: (m) =>
      m.hasAccount ? (
        <Badge tone="ok" dot>
          Signed up
        </Badge>
      ) : (
        <span className="text-xs text-muted">Not yet</span>
      ),
  },
  { id: "status", header: "Status", cell: (m) => <StatusBadge status={m.status} /> },
  { id: "joined", header: "Joined", className: "hidden xl:table-cell", cell: (m) => <Time iso={m.joinedOn} mode="date" className="text-text-2" /> },
];

const DEFAULTS = { q: "", role: "", status: "", club: "", app: "" };

export function MembersPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useMembers();
  const clubs = useClubOptions();
  const rows = all.data?.filter(
    (m) =>
      (!f.role || m.role === f.role) &&
      (!f.status || m.status === f.status) &&
      (!f.club || m.clubId === f.club) &&
      (!f.app || String(m.hasAccount) === f.app) &&
      has(f.q, m.name, m.phone, m.clubName),
  );
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  const [edit, setEdit] = React.useState<Member | "new" | null>(null);
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Members"
        description="Everyone on every club's roster: owners, treasurers, scorers, players and supporters."
        actions={
          can("clubs") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> Add member
            </Button>
          )
        }
      />
      <DataTable
        columns={columns}
        rows={rows ?? []}
        getRowId={(m) => m.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        onRowClick={setEdit}
        rowClassName={(m) => (m.status === "inactive" ? "opacity-70" : undefined)}
        empty={{ icon: Users, title: filtered ? "No members match these filters" : "No members yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "member")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Name, phone, club" />
            <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
            <FilterSelect label="Role" value={f.role} onChange={(role) => setF({ role })} options={ROLES.map((r) => ({ value: r, label: roleLabel(r) }))} />
            <FilterSelect
              label="Status"
              value={f.status}
              onChange={(status) => setF({ status })}
              options={[
                { value: "active", label: "Active" },
                { value: "inactive", label: "Inactive" },
              ]}
            />
            <FilterBool label="Signed up" value={f.app} onChange={(app) => setF({ app })} />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
      <MemberSheet member={edit} onClose={() => setEdit(null)} />
    </div>
  );
}
