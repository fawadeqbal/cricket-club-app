"use client";

import { Building2, ShieldCheck, Smartphone, UserPlus, UserRound, UserX } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { PageHeader } from "@/components/common/page";
import { StatCard } from "@/components/common/stat-card";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Avatar } from "@/components/ui/controls";
import { useNow } from "@/hooks/use-now";
import { useUrlState } from "@/hooks/use-url-state";
import { has, useClubOptions, useUsers } from "@/lib/data/api";
import type { AppUser } from "@/lib/data/types";
import { format } from "@/lib/format";

import { roleTone } from "../members/members-page";
import { ROLES, roleLabel } from "../members/member-sheet";
import { providerLabel, UserSheet } from "./user-sheet";

const DAY = 86_400_000;

/** Their highest role across their clubs, for the list and its filter. */
const topRole = (u: AppUser) => ROLES.find((r) => u.clubs.some((c) => c.role === r)) ?? null;

const columns: Column<AppUser>[] = [
  {
    id: "who",
    header: "User",
    className: "min-w-56",
    cell: (u) => (
      <span className="flex items-center gap-2.5">
        <Avatar name={u.name || u.email || "?"} size={32} />
        <span className="min-w-0">
          <span className="flex items-center gap-1.5 font-medium text-text">
            <span className="truncate">{u.name || "No name"}</span>
            {u.isAdmin && (
              <Badge tone="trust">
                <ShieldCheck /> Admin
              </Badge>
            )}
          </span>
          <span className="block truncate text-xs text-muted">{[u.email, u.phone].filter(Boolean).join(" · ") || "No e-mail or phone"}</span>
        </span>
      </span>
    ),
  },
  {
    id: "clubs",
    header: "Clubs",
    className: "min-w-52",
    cell: (u) =>
      u.clubs.length ? (
        <span className="flex items-center gap-2">
          <ClubCell
            club={{ id: u.clubs[0].clubId, name: u.clubs[0].clubName }}
            sub={u.clubs.length > 1 ? `+ ${format.count(u.clubs.length - 1, "more club")}` : u.clubs[0].city}
          />
        </span>
      ) : (
        <span className="text-xs text-muted">No club yet</span>
      ),
  },
  {
    id: "role",
    header: "Role",
    cell: (u) => {
      const r = topRole(u);
      return r ? <Badge tone={roleTone(r)}>{roleLabel(r)}</Badge> : <span className="text-xs text-muted">—</span>;
    },
  },
  { id: "with", header: "Signs in with", className: "hidden lg:table-cell", cell: (u) => <span className="text-text-2">{providerLabel(u.providers)}</span> },
  {
    id: "devices",
    header: "Devices",
    align: "right",
    className: "hidden md:table-cell",
    cell: (u) => <span className={u.devices ? "tabular text-text-2" : "text-xs text-muted"}>{u.devices || "None"}</span>,
  },
  {
    id: "seen",
    header: "Last signed in",
    className: "hidden sm:table-cell",
    cell: (u) => (u.lastSignInAt ? <Time iso={u.lastSignInAt} className="text-text-2" /> : <span className="text-xs text-muted">Never</span>),
  },
  { id: "joined", header: "Signed up", className: "hidden xl:table-cell", cell: (u) => <Time iso={u.createdAt} mode="date" className="text-text-2" /> },
];

const DEFAULTS = { q: "", club: "", role: "", has: "", user: "" };

export function UsersPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useUsers();
  const now = useNow();
  const clubs = useClubOptions();
  const rows = all.data?.filter(
    (u) =>
      (!f.club || u.clubs.some((c) => c.clubId === f.club)) &&
      (!f.role || u.clubs.some((c) => c.role === f.role)) &&
      (!f.has || (f.has === "none" ? !u.clubs.length : f.has === "owns" ? u.clubs.some((c) => c.role === "owner") : u.clubs.length > 0)) &&
      has(f.q, u.name, u.email, u.phone, ...u.clubs.map((c) => c.clubName)),
  );
  const filtered = Object.entries(f).some(([k, v]) => k !== "user" && v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  const open = all.data?.find((u) => u.id === f.user) ?? null;

  const data = all.data ?? [];
  const week = now - 7 * DAY;
  const newThisWeek = data.filter((u) => Date.parse(u.createdAt) >= week).length;
  const activeThisWeek = data.filter((u) => u.lastSignInAt && Date.parse(u.lastSignInAt) >= week).length;
  const noClub = data.filter((u) => !u.clubs.length).length;
  const owners = data.filter((u) => u.clubs.some((c) => c.role === "owner")).length;

  return (
    <div>
      <PageHeader title="Users" description="Every account that has signed up to the app, the clubs each one is in and their role there." />
      <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard
          label="Users"
          value={format.number(data.length)}
          hint={`${format.number(newThisWeek)} new in the last 7 days`}
          icon={UserPlus}
          tone="primary"
          loading={all.isLoading}
        />
        <StatCard label="Signed in, last 7 days" value={format.number(activeThisWeek)} icon={Smartphone} tone="ok" loading={all.isLoading} />
        <StatCard label="Own a club" value={format.number(owners)} icon={Building2} tone="trust" loading={all.isLoading} />
        <StatCard
          label="No club yet"
          value={format.number(noClub)}
          hint="Signed up but haven't made or joined a club"
          icon={UserX}
          tone="warn"
          loading={all.isLoading}
        />
      </div>
      <DataTable
        columns={columns}
        rows={rows ?? []}
        getRowId={(u) => u.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        onRowClick={(u) => setF({ user: u.id })}
        empty={{ icon: UserRound, title: filtered ? "No users match these filters" : "No one has signed up yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "user")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Name, e-mail, phone, club" />
            <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
            <FilterSelect label="Role" value={f.role} onChange={(role) => setF({ role })} options={ROLES.map((r) => ({ value: r, label: roleLabel(r) }))} />
            <FilterSelect
              label="Clubs"
              value={f.has}
              onChange={(v) => setF({ has: v })}
              options={[
                { value: "owns", label: "Owns a club" },
                { value: "any", label: "In a club" },
                { value: "none", label: "No club yet" },
              ]}
            />
            <ResetFilters show={filtered} onReset={() => (f.user ? setF({ ...DEFAULTS, user: f.user }) : reset())} />
          </FilterBar>
        }
      />
      <UserSheet user={open} onClose={() => setF({ user: "" })} />
    </div>
  );
}
