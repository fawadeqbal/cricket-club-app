"use client";

import { Plus, Trash2, UserRound } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { ClubSelect, FormSheet, Row } from "@/components/common/form-sheet";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Field } from "@/components/ui/field";
import { Input, NativeSelect } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import type { PlayerInput } from "@/lib/data/backend";
import { backend, has, keys, useClubOptions, usePlayers, useTeams } from "@/lib/data/api";
import type { Player } from "@/lib/data/types";
import { format } from "@/lib/format";

const ROLE_LABEL: Record<string, string> = { batter: "Batter", bowler: "Bowler", allrounder: "All-rounder", keeper: "Wicket-keeper", "": "—" };

const columns: Column<Player>[] = [
  {
    id: "name",
    header: "Player",
    className: "min-w-44",
    cell: (p) => (
      <span>
        <span className="block font-medium text-text">{p.name}</span>
        <span className="text-xs text-muted">{p.phone || "No phone"}</span>
      </span>
    ),
  },
  {
    id: "role",
    header: "Plays as",
    cell: (p) => (p.role ? <Badge tone="outline">{ROLE_LABEL[p.role]}</Badge> : <span className="text-xs text-muted">—</span>),
  },
  { id: "team", header: "Team", className: "hidden sm:table-cell", cell: (p) => <span className="text-text-2">{p.team ?? "—"}</span> },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (p) => <ClubCell club={{ id: p.clubId, name: p.clubName }} /> },
  { id: "status", header: "Status", cell: (p) => <StatusBadge status={p.status} /> },
  { id: "added", header: "Added", className: "hidden lg:table-cell", cell: (p) => <Time iso={p.createdAt} className="text-text-2" /> },
];

const DEFAULTS = { q: "", role: "", club: "", status: "" };

export function PlayersPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = usePlayers();
  const clubs = useClubOptions();
  const rows = all.data?.filter(
    (p) =>
      (!f.role || p.role === f.role) &&
      (!f.club || p.clubId === f.club) &&
      (!f.status || p.status === f.status) &&
      has(f.q, p.name, p.phone, p.clubName, p.team),
  );
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  const [edit, setEdit] = React.useState<Player | "new" | null>(null);
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Players"
        description="Players picked in squads and scorecards, across all clubs and their teams."
        actions={
          can("cricket") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> Add player
            </Button>
          )
        }
      />
      <DataTable
        columns={columns}
        rows={rows ?? []}
        getRowId={(p) => p.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        onRowClick={setEdit}
        empty={{ icon: UserRound, title: filtered ? "No players match these filters" : "No players yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "player")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Name, phone, team, club" />
            <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
            <FilterSelect
              label="Plays as"
              value={f.role}
              onChange={(role) => setF({ role })}
              options={Object.entries(ROLE_LABEL)
                .filter(([k]) => k)
                .map(([value, label]) => ({ value, label }))}
            />
            <FilterSelect
              label="Status"
              value={f.status}
              onChange={(status) => setF({ status })}
              options={[
                { value: "active", label: "Active" },
                { value: "inactive", label: "Inactive" },
              ]}
            />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
      <PlayerSheet player={edit} onClose={() => setEdit(null)} />
    </div>
  );
}

function PlayerSheet({ player, onClose }: { player: Player | "new" | null; onClose: () => void }) {
  if (!player) return null;
  return <PlayerForm key={player === "new" ? "new" : player.id} player={player} onClose={onClose} />;
}

function PlayerForm({ player, onClose }: { player: Player | "new"; onClose: () => void }) {
  const existing = player !== "new" ? player : null;
  const [v, setV] = React.useState<PlayerInput>(() =>
    existing
      ? {
          id: existing.id,
          clubId: existing.clubId,
          name: existing.name,
          role: existing.role,
          teamId: existing.teamId,
          phone: existing.phone,
          status: existing.status === "merged" ? "inactive" : existing.status,
        }
      : { clubId: "", name: "", role: "", teamId: null, phone: "", status: "active" },
  );
  const teams = useTeams();
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.players, keys.teams, keys.audit];
  const save = useAction((p: PlayerInput) => backend().savePlayer(p), { success: "Player saved", invalidate: inv });
  const del = useAction((id: string) => backend().deletePlayer(id), { success: "Player deleted", invalidate: inv });
  const set = (p: Partial<PlayerInput>) => setV((cur) => ({ ...cur, ...p }));
  const clubTeams = (teams.data ?? []).filter((t) => t.clubId === v.clubId);
  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? existing.name : "Add a player"}
      description={existing?.clubName}
      pending={save.isPending}
      readOnly={!can("cricket")}
      onSubmit={() => save.mutateAsync(v)}
      danger={
        existing && (
          <Button
            variant="danger-ghost"
            onClick={async () => {
              if (
                await confirm({
                  title: `Delete ${existing.name}?`,
                  description: "Old scorecards keep the name. Their career stats stop counting new matches.",
                  tone: "danger",
                  confirmLabel: "Delete player",
                  action: () => del.mutateAsync(existing.id),
                })
              )
                onClose();
            }}
          >
            <Trash2 /> Delete
          </Button>
        )
      }
    >
      <ClubSelect value={v.clubId} onChange={(clubId) => set({ clubId, teamId: null })} disabled={!!existing} />
      <Field label="Name">
        <Input required value={v.name} onChange={(e) => set({ name: e.target.value })} />
      </Field>
      <Row>
        <Field label="Plays as">
          <NativeSelect value={v.role} onChange={(e) => set({ role: e.target.value as PlayerInput["role"] })}>
            {Object.entries(ROLE_LABEL).map(([value, label]) => (
              <option key={value} value={value}>
                {value ? label : "Not set"}
              </option>
            ))}
          </NativeSelect>
        </Field>
        <Field label="Team">
          <NativeSelect value={v.teamId ?? ""} onChange={(e) => set({ teamId: e.target.value || null })}>
            <option value="">No team</option>
            {clubTeams.map((t) => (
              <option key={t.id} value={t.id}>
                {t.name}
              </option>
            ))}
          </NativeSelect>
        </Field>
      </Row>
      <Row>
        <Field label="Phone" optional>
          <Input inputMode="tel" value={v.phone} onChange={(e) => set({ phone: e.target.value })} />
        </Field>
        <Field label="Status">
          <NativeSelect value={v.status} onChange={(e) => set({ status: e.target.value as PlayerInput["status"] })}>
            <option value="active">Active</option>
            <option value="inactive">Inactive</option>
          </NativeSelect>
        </Field>
      </Row>
    </FormSheet>
  );
}
