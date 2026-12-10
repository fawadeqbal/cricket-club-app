"use client";

import { CalendarDays, ExternalLink, Eye, EyeOff, Plus, Radio, Trash2 } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { ClubSelect, FormSheet, Row } from "@/components/common/form-sheet";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterBool, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input, NativeSelect } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import type { MatchInput } from "@/lib/data/backend";
import { backend, has, keys, useMatches } from "@/lib/data/api";
import type { Match } from "@/lib/data/types";
import { format } from "@/lib/format";
import { publicUrl } from "@/lib/site";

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

export function MatchStatus({ m }: { m: Match }) {
  return (
    <span className="flex flex-wrap items-center gap-1">
      <StatusBadge status={m.status} />
      {m.kind === "practice" && <Badge tone="outline">Practice</Badge>}
      {m.streaming && (
        <Badge tone="bad">
          <Radio /> {format.compact(m.viewers)} watching
        </Badge>
      )}
    </span>
  );
}

const columns: Column<Match>[] = [
  { id: "match", header: "Match", className: "min-w-64 py-2", cell: (m) => <MatchScore m={m} /> },
  { id: "status", header: "Status", cell: (m) => <MatchStatus m={m} /> },
  {
    id: "club",
    header: "Club",
    className: "hidden md:table-cell",
    cell: (m) => <ClubCell club={{ id: m.clubId, name: m.clubName }} sub={m.tournament ?? "Friendly"} />,
  },
  {
    id: "format",
    header: "Format",
    className: "hidden lg:table-cell",
    cell: (m) => (
      <span className="text-text-2">
        {m.format} · {format.enum(m.ballType.toUpperCase())} ball
      </span>
    ),
  },
  { id: "venue", header: "Venue", className: "hidden xl:table-cell", cell: (m) => <span className="text-text-2">{m.venue || "—"}</span> },
  {
    id: "public",
    header: "Page",
    className: "hidden lg:table-cell",
    cell: (m) =>
      m.isPublic ? (
        <span className="inline-flex items-center gap-1 text-xs text-text-2">
          <Eye className="size-3.5" /> Public
        </span>
      ) : (
        <span className="inline-flex items-center gap-1 text-xs text-muted">
          <EyeOff className="size-3.5" /> Private
        </span>
      ),
  },
  { id: "when", header: "When", cell: (m) => <Time iso={m.startsAt} className="text-text-2" /> },
];

const DEFAULTS = { q: "", status: "", streaming: "", club: "" };

export function MatchesPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useMatches();
  const rows = all.data?.filter(
    (m) =>
      (!f.status || m.status === f.status) &&
      (!f.club || m.clubId === f.club) &&
      (!f.streaming || String(m.streaming) === f.streaming) &&
      has(f.q, m.teamA, m.teamB, m.clubName, m.venue, m.tournament, m.publicCode),
  );
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  // The open match lives in the URL (?open=<id>), so search and other screens can link straight to it.
  const [o, setO] = useUrlState({ open: "" });
  const edit: Match | "new" | null = o.open === "new" ? "new" : (all.data?.find((m) => m.id === o.open) ?? null);
  const setEdit = (m: Match | "new" | null) => setO({ open: m === "new" ? "new" : (m?.id ?? "") });
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Matches"
        description="Every match from all clubs. Open one to fix the teams, status or result, hide its public page, or delete it."
        actions={
          can("cricket") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> Add match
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
        empty={{ icon: CalendarDays, title: filtered ? "No matches match these filters" : "No matches yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "match", "matches")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Team, club, venue, tournament, page code" />
            <FilterSelect
              label="Status"
              value={f.status}
              onChange={(status) => setF({ status })}
              options={[
                { value: "live", label: "Live" },
                { value: "upcoming", label: "Upcoming" },
                { value: "completed", label: "Completed" },
              ]}
            />
            <FilterBool label="Streaming" value={f.streaming} onChange={(streaming) => setF({ streaming })} />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
      <MatchSheet match={edit} onClose={() => setEdit(null)} />
    </div>
  );
}

const toInput = (m: Match | "new", clubId = ""): MatchInput =>
  m === "new"
    ? {
        clubId,
        teamA: "",
        teamB: "",
        format: "T20",
        overs: 20,
        ballType: "tape",
        venue: "",
        startsAt: new Date().toISOString(),
        status: "upcoming",
        result: "",
        isPublic: true,
        kind: "match",
      }
    : {
        id: m.id,
        clubId: m.clubId,
        teamA: m.teamA,
        teamB: m.teamB,
        format: m.format,
        overs: m.overs,
        ballType: m.ballType,
        venue: m.venue,
        startsAt: m.startsAt,
        status: m.status,
        result: m.result,
        isPublic: m.isPublic,
        kind: m.kind,
      };

const localInput = (iso: string) => {
  const d = new Date(iso);
  return new Date(d.getTime() - d.getTimezoneOffset() * 60_000).toISOString().slice(0, 16);
};

/** Add or edit a match. Scoring stays in the app; here you fix the details around it. */
export function MatchSheet({ match, onClose, clubId }: { match: Match | "new" | null; onClose: () => void; clubId?: string }) {
  if (!match) return null;
  return <MatchForm key={match === "new" ? "new" : match.id} match={match} onClose={onClose} clubId={clubId} />;
}

function MatchForm({ match, onClose, clubId }: { match: Match | "new"; onClose: () => void; clubId?: string }) {
  const [v, setV] = React.useState<MatchInput>(() => toInput(match, clubId));
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.matches, ["club"], keys.dashboard, keys.audit];
  const save = useAction((m: MatchInput) => backend().saveMatch(m), { success: "Match saved", invalidate: inv });
  const del = useAction((id: string) => backend().deleteMatch(id), { success: "Match deleted", invalidate: inv });
  const set = (p: Partial<MatchInput>) => setV((cur) => ({ ...cur, ...p }));
  const existing = match !== "new" ? match : null;
  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? `${existing.teamA} v ${existing.teamB}` : "Add a match"}
      description={
        existing ? `${existing.clubName}${existing.tournament ? ` · ${existing.tournament}` : ""}` : "Scoring happens in the app. Add the fixture here."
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
                  title: "Delete this match?",
                  description: "Deletes the match, its ball-by-ball score and its public page. This can't be undone.",
                  tone: "danger",
                  confirmLabel: "Delete match",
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
      {existing?.publicCode && (
        <a
          href={publicUrl(`m/${existing.publicCode}`)}
          target="_blank"
          rel="noreferrer"
          className="inline-flex items-center gap-1 text-sm font-medium text-primary hover:underline"
        >
          Open the public scorecard <ExternalLink className="size-3.5" />
        </a>
      )}
      <ClubSelect value={v.clubId} onChange={(clubId) => set({ clubId })} disabled={!!existing} />
      <Row>
        <Field label="Team A">
          <Input required value={v.teamA} onChange={(e) => set({ teamA: e.target.value })} />
        </Field>
        <Field label="Team B">
          <Input required value={v.teamB} onChange={(e) => set({ teamB: e.target.value })} />
        </Field>
      </Row>
      <Row>
        <Field label="Starts">
          <Input
            type="datetime-local"
            required
            value={localInput(v.startsAt)}
            onChange={(e) => e.target.value && set({ startsAt: new Date(e.target.value).toISOString() })}
          />
        </Field>
        <Field label="Venue" optional>
          <Input value={v.venue} onChange={(e) => set({ venue: e.target.value })} />
        </Field>
      </Row>
      <Row>
        <Field label="Overs">
          <Input
            type="number"
            min={1}
            max={100}
            required
            value={v.overs}
            onChange={(e) => set({ overs: Number(e.target.value), format: `T${e.target.value}` })}
          />
        </Field>
        <Field label="Ball">
          <NativeSelect value={v.ballType} onChange={(e) => set({ ballType: e.target.value })}>
            <option value="tape">Tape ball</option>
            <option value="tennis">Tennis ball</option>
            <option value="hard">Hard ball</option>
          </NativeSelect>
        </Field>
      </Row>
      <Row>
        <Field label="Status">
          <NativeSelect value={v.status} onChange={(e) => set({ status: e.target.value as MatchInput["status"] })}>
            <option value="upcoming">Upcoming</option>
            <option value="live">Live</option>
            <option value="completed">Completed</option>
          </NativeSelect>
        </Field>
        <Field label="Type">
          <NativeSelect value={v.kind} onChange={(e) => set({ kind: e.target.value as MatchInput["kind"] })}>
            <option value="match">Match</option>
            <option value="practice">Practice</option>
          </NativeSelect>
        </Field>
      </Row>
      <Field label="Result" optional hint="Shown on the scorecard, e.g. “Lions won by 12 runs”.">
        <Input value={v.result} onChange={(e) => set({ result: e.target.value })} />
      </Field>
      <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
        <span>
          <span className="block text-sm font-medium text-text">Public page</span>
          <span className="block text-xs text-muted">Anyone with the link can follow the score.</span>
        </span>
        <Switch checked={v.isPublic} onCheckedChange={(isPublic) => set({ isPublic })} />
      </label>
    </FormSheet>
  );
}
