"use client";

import { Plus, Shirt, Trash2 } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { ClubSelect, FormSheet, Row } from "@/components/common/form-sheet";
import { PageHeader } from "@/components/common/page";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import type { TeamInput } from "@/lib/data/backend";
import { backend, has, keys, useClubOptions, useTeams } from "@/lib/data/api";
import type { Team } from "@/lib/data/types";
import { format } from "@/lib/format";

export function TeamBadge({ team }: { team: Pick<Team, "name" | "shortName" | "color"> }) {
  return (
    <span className="flex items-center gap-2.5">
      <span className="flex size-8 shrink-0 items-center justify-center rounded-lg text-[11px] font-bold text-white" style={{ background: team.color }}>
        {team.shortName || team.name.slice(0, 2).toUpperCase()}
      </span>
      <span className="truncate font-medium text-text">{team.name}</span>
    </span>
  );
}

const columns: Column<Team>[] = [
  { id: "team", header: "Team", className: "min-w-48", cell: (t) => <TeamBadge team={t} /> },
  { id: "own", header: "Side", cell: (t) => (t.isOwn ? <Badge tone="primary">Club’s own side</Badge> : <Badge tone="outline">Opponent</Badge>) },
  { id: "players", header: "Players", align: "right", cell: (t) => <span className="tabular">{t.players}</span> },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (t) => <ClubCell club={{ id: t.clubId, name: t.clubName }} /> },
  { id: "added", header: "Added", className: "hidden lg:table-cell", cell: (t) => <Time iso={t.createdAt} className="text-text-2" /> },
];

const DEFAULTS = { q: "", club: "", own: "" };

export function TeamsPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useTeams();
  const clubs = useClubOptions();
  const rows = all.data?.filter((t) => (!f.club || t.clubId === f.club) && (!f.own || String(t.isOwn) === f.own) && has(f.q, t.name, t.shortName, t.clubName));
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  const [edit, setEdit] = React.useState<Team | "new" | null>(null);
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Teams"
        description="Each club's own sides and the opponents they play, with their colours on scorecards and the live stream."
        actions={
          can("cricket") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> Add team
            </Button>
          )
        }
      />
      <DataTable
        columns={columns}
        rows={rows ?? []}
        getRowId={(t) => t.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        onRowClick={setEdit}
        empty={{ icon: Shirt, title: filtered ? "No teams match these filters" : "No teams yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "team")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Team or club" />
            <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
            <FilterSelect
              label="Side"
              value={f.own}
              onChange={(own) => setF({ own })}
              options={[
                { value: "true", label: "Club's own side" },
                { value: "false", label: "Opponents" },
              ]}
            />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
      <TeamSheet team={edit} onClose={() => setEdit(null)} />
    </div>
  );
}

function TeamSheet({ team, onClose }: { team: Team | "new" | null; onClose: () => void }) {
  if (!team) return null;
  return <TeamForm key={team === "new" ? "new" : team.id} team={team} onClose={onClose} />;
}

function TeamForm({ team, onClose }: { team: Team | "new"; onClose: () => void }) {
  const existing = team !== "new" ? team : null;
  const [v, setV] = React.useState<TeamInput>(() =>
    existing
      ? { id: existing.id, clubId: existing.clubId, name: existing.name, shortName: existing.shortName, color: existing.color, isOwn: existing.isOwn }
      : { clubId: "", name: "", shortName: "", color: "#157a5c", isOwn: false },
  );
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.teams, keys.players, keys.audit];
  const save = useAction((t: TeamInput) => backend().saveTeam(t), { success: "Team saved", invalidate: inv });
  const del = useAction((id: string) => backend().deleteTeam(id), { success: "Team deleted", invalidate: inv });
  const set = (p: Partial<TeamInput>) => setV((cur) => ({ ...cur, ...p }));
  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? existing.name : "Add a team"}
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
                  description: "Its players stay, without a team. Past scorecards keep the name.",
                  tone: "danger",
                  confirmLabel: "Delete team",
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
      <ClubSelect value={v.clubId} onChange={(clubId) => set({ clubId })} disabled={!!existing} />
      <Field label="Name">
        <Input required value={v.name} onChange={(e) => set({ name: e.target.value })} />
      </Field>
      <Row>
        <Field label="Short name" hint="Up to 4 letters, for the score strip.">
          <Input maxLength={4} value={v.shortName} onChange={(e) => set({ shortName: e.target.value.toUpperCase() })} />
        </Field>
        <Field label="Colour">
          <Input type="color" value={v.color} onChange={(e) => set({ color: e.target.value })} className="p-1" />
        </Field>
      </Row>
      <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
        <span>
          <span className="block text-sm font-medium text-text">The club’s own side</span>
          <span className="block text-xs text-muted">Off for opponents the club plays against.</span>
        </span>
        <Switch checked={v.isOwn} onCheckedChange={(isOwn) => set({ isOwn })} />
      </label>
      <div className="rounded-lg bg-surface-2 p-3">
        <p className="mb-2 text-xs text-muted">Preview</p>
        <TeamBadge team={{ name: v.name || "Team name", shortName: v.shortName, color: v.color }} />
      </div>
    </FormSheet>
  );
}
