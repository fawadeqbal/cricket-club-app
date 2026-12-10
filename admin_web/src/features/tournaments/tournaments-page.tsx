"use client";

import { ExternalLink, Plus, Trash2, Trophy } from "lucide-react";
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
import { Input, NativeSelect } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import type { TournamentInput } from "@/lib/data/backend";
import { backend, has, keys, useClubOptions, useTournaments } from "@/lib/data/api";
import { TOURNAMENT_FORMAT, type Tournament } from "@/lib/data/types";
import { format } from "@/lib/format";

// The app's names (Schedule screen).

function Progress({ t }: { t: Tournament }) {
  const pct = t.matchesTotal ? t.matchesPlayed / t.matchesTotal : 0;
  return (
    <span className="block w-32">
      <span className="flex justify-between text-xs text-text-2 tabular">
        <span>
          {t.matchesPlayed} of {t.matchesTotal}
        </span>
        {t.matchesTotal > 0 && t.matchesPlayed === t.matchesTotal && <span className="text-ok">Done</span>}
      </span>
      <span className="mt-1 block h-1.5 rounded-full bg-surface-3">
        <span className="block h-full rounded-full bg-chart-1" style={{ width: `${pct * 100}%` }} />
      </span>
    </span>
  );
}

const columns: Column<Tournament>[] = [
  {
    id: "name",
    header: "Tournament",
    className: "min-w-52",
    cell: (t) => (
      <span>
        <span className="block font-medium text-text">{t.name}</span>
        <span className="text-xs text-muted">
          {TOURNAMENT_FORMAT[t.format]} · {t.overs} overs · {format.enum(t.ballType.toUpperCase())} ball
        </span>
      </span>
    ),
  },
  {
    id: "club",
    header: "Organiser",
    className: "hidden md:table-cell",
    cell: (t) => <ClubCell club={{ id: t.clubId, name: t.clubName }} sub={t.organiserName && t.organiserName !== t.clubName ? t.organiserName : undefined} />,
  },
  { id: "teams", header: "Teams", align: "right", className: "hidden sm:table-cell", cell: (t) => <span className="tabular">{t.teams}</span> },
  { id: "played", header: "Matches played", cell: (t) => <Progress t={t} /> },
  {
    id: "fee",
    header: "Entry fee",
    align: "right",
    className: "hidden lg:table-cell",
    cell: (t) => (t.entryFee ? <span className="tabular">{format.pkr(t.entryFee)}</span> : <span className="text-xs text-muted">Free</span>),
  },
  {
    id: "public",
    header: "Page",
    className: "hidden lg:table-cell",
    cell: (t) =>
      t.isPublic ? (
        <Badge tone="ok" dot>
          Public
        </Badge>
      ) : (
        <Badge>Private</Badge>
      ),
  },
  { id: "start", header: "Starts", cell: (t) => <Time iso={t.startDate} mode="date" className="text-text-2" /> },
];

const DEFAULTS = { q: "", club: "", format: "" };

export function TournamentsPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useTournaments();
  const clubs = useClubOptions();
  const rows = all.data?.filter(
    (t) => (!f.club || t.clubId === f.club) && (!f.format || t.format === f.format) && has(f.q, t.name, t.clubName, t.organiserName),
  );
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  const [edit, setEdit] = React.useState<Tournament | "new" | null>(null);
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Tournaments"
        description="Leagues and cups clubs run in the app: format, teams, progress and their public pages."
        actions={
          can("cricket") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> Add tournament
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
        empty={{ icon: Trophy, title: filtered ? "No tournaments match these filters" : "No tournaments yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "tournament")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Tournament, club, organiser" />
            <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
            <FilterSelect
              label="Format"
              value={f.format}
              onChange={(v) => setF({ format: v })}
              options={Object.entries(TOURNAMENT_FORMAT).map(([value, label]) => ({ value, label }))}
            />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
      <TournamentSheet t={edit} onClose={() => setEdit(null)} />
    </div>
  );
}

function TournamentSheet({ t, onClose }: { t: Tournament | "new" | null; onClose: () => void }) {
  if (!t) return null;
  return <TournamentForm key={t === "new" ? "new" : t.id} t={t} onClose={onClose} />;
}

function TournamentForm({ t, onClose }: { t: Tournament | "new"; onClose: () => void }) {
  const existing = t !== "new" ? t : null;
  const [v, setV] = React.useState<TournamentInput>(() =>
    existing
      ? {
          id: existing.id,
          clubId: existing.clubId,
          name: existing.name,
          format: existing.format,
          overs: existing.overs,
          ballType: existing.ballType,
          startDate: existing.startDate,
          entryFee: existing.entryFee,
          isPublic: existing.isPublic,
          organiserName: existing.organiserName,
        }
      : {
          clubId: "",
          name: "",
          format: "groups_knockout",
          overs: 20,
          ballType: "tape",
          startDate: new Date().toISOString().slice(0, 10),
          entryFee: 0,
          isPublic: true,
          organiserName: "",
        },
  );
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.tournaments, keys.matches, ["club"], keys.audit];
  const save = useAction((x: TournamentInput) => backend().saveTournament(x), { success: "Tournament saved", invalidate: inv });
  const del = useAction((id: string) => backend().deleteTournament(id), { success: "Tournament deleted", invalidate: inv });
  const set = (p: Partial<TournamentInput>) => setV((cur) => ({ ...cur, ...p }));
  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? existing.name : "Add a tournament"}
      description={
        existing
          ? `${existing.clubName} · ${format.count(existing.teams, "team")} · ${existing.matchesPlayed} of ${format.count(existing.matchesTotal, "match", "matches")} played`
          : "Teams and fixtures are set up in the app."
      }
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
                  description: "Deletes its teams, fixtures and table. Matches already played stay, as friendlies.",
                  tone: "danger",
                  confirmLabel: "Delete tournament",
                  typeToConfirm: "DELETE",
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
      <Field label="Organiser" optional hint="Shown on the public page when it isn't the club itself.">
        <Input value={v.organiserName} onChange={(e) => set({ organiserName: e.target.value })} />
      </Field>
      <Row>
        <Field label="Format" hint={existing ? "Fixtures follow it, so it changes in the app." : undefined}>
          <NativeSelect value={v.format} disabled={!!existing} onChange={(e) => set({ format: e.target.value as TournamentInput["format"] })}>
            {Object.entries(TOURNAMENT_FORMAT).map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </NativeSelect>
        </Field>
        <Field label="Starts">
          <Input type="date" required value={v.startDate} onChange={(e) => set({ startDate: e.target.value })} />
        </Field>
      </Row>
      <Row>
        <Field label="Overs">
          <Input type="number" min={1} max={100} required value={v.overs} onChange={(e) => set({ overs: Number(e.target.value) })} />
        </Field>
        <Field label="Ball">
          <NativeSelect value={v.ballType} onChange={(e) => set({ ballType: e.target.value })}>
            <option value="tape">Tape ball</option>
            <option value="tennis">Tennis ball</option>
            <option value="hard">Hard ball</option>
          </NativeSelect>
        </Field>
      </Row>
      <Field label="Entry fee (PKR)">
        <Input type="number" min={0} step={500} value={v.entryFee} onChange={(e) => set({ entryFee: Number(e.target.value) })} />
      </Field>
      <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
        <span>
          <span className="block text-sm font-medium text-text">Public page</span>
          <span className="block text-xs text-muted">Table, fixtures and results on the website.</span>
        </span>
        <Switch checked={v.isPublic} onCheckedChange={(isPublic) => set({ isPublic })} />
      </label>
      {existing && v.isPublic && (
        <p className="flex items-center gap-1 text-xs text-muted">
          <ExternalLink className="size-3" /> The page link is shared from the app.
        </p>
      )}
    </FormSheet>
  );
}
