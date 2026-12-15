"use client";

import { BatteryLow, BatteryMedium, Square, Video } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { PageHeader } from "@/components/common/page";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge, type Tone } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Switch } from "@/components/ui/controls";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, has, keys, useLiveSwitches, useStreams } from "@/lib/data/api";
import type { Stream } from "@/lib/data/types";
import { format } from "@/lib/format";

const STATE: Record<Stream["state"], [string, Tone]> = {
  live: ["Live", "bad"],
  reconnecting: ["Reconnecting", "warn"],
  waiting: ["Waiting for camera", "info"],
  ended: ["Ended", "neutral"],
};

export function StreamState({ s }: { s: Stream }) {
  const [label, tone] = STATE[s.state];
  return (
    <span className="flex flex-wrap items-center gap-1">
      <Badge tone={tone} dot>
        {label}
      </Badge>
      {s.stopRequested && s.state !== "ended" && <Badge tone="warn">Stopping…</Badge>}
    </span>
  );
}

function StopButton({ s }: { s: Stream }) {
  const confirm = useConfirm();
  const can = useCan();
  const stop = useAction((id: string) => backend().stopStream(id), { success: "Asked the camera to stop", invalidate: [keys.streams, keys.audit] });
  if (s.state === "ended" || s.stopRequested || !can("cricket")) return null;
  return (
    <Button
      size="xs"
      variant="danger-ghost"
      onClick={(e) => {
        e.stopPropagation();
        void confirm({
          title: "Stop this stream?",
          description: `${s.title} ends on ${s.destination ?? "Facebook"} within a few seconds. The scorer can start it again from the app.`,
          tone: "danger",
          confirmLabel: "Stop stream",
          action: () => stop.mutateAsync(s.id),
        });
      }}
    >
      <Square /> Stop
    </Button>
  );
}

export const streamColumns: Column<Stream>[] = [
  {
    id: "title",
    header: "Stream",
    className: "min-w-56",
    cell: (s) => (
      <span>
        <span className="block font-medium text-text">{s.title || "Untitled"}</span>
        <span className="text-xs text-muted">{s.subtitle}</span>
      </span>
    ),
  },
  { id: "state", header: "State", cell: (s) => <StreamState s={s} /> },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (s) => <ClubCell club={{ id: s.clubId, name: s.clubName }} /> },
  {
    id: "to",
    header: "Streaming to",
    className: "hidden lg:table-cell",
    cell: (s) =>
      s.destination ? (
        <span className="text-text-2">
          {s.destination} <span className="text-xs text-muted">· {format.enum(s.destinationKind?.toUpperCase())}</span>
        </span>
      ) : (
        <span className="text-xs text-muted">—</span>
      ),
  },
  {
    id: "camera",
    header: "Camera phone",
    className: "hidden lg:table-cell",
    cell: (s) => (
      <span className="text-xs text-text-2">
        {s.device || "—"}
        {s.battery != null && (
          <span className={s.battery < 20 ? "ml-1.5 inline-flex items-center gap-0.5 text-bad" : "ml-1.5 inline-flex items-center gap-0.5"}>
            {s.battery < 20 ? <BatteryLow className="size-3.5" /> : <BatteryMedium className="size-3.5" />}
            {s.battery}%
          </span>
        )}
        {s.cameraSeenAt && (
          <span className="block text-muted">
            seen <Time iso={s.cameraSeenAt} />
          </span>
        )}
      </span>
    ),
  },
  {
    id: "viewers",
    header: "Watching",
    align: "right",
    className: "hidden md:table-cell",
    cell: (s) =>
      s.viewers != null || s.peak != null ? (
        <span className="text-right tabular">
          <span className="block text-text">{s.viewers != null ? format.number(s.viewers) : "—"}</span>
          {s.peak != null && <span className="block text-xs text-muted">peak {format.number(s.peak)}</span>}
        </span>
      ) : (
        <span className="text-xs text-muted">—</span>
      ),
  },
  {
    id: "since",
    header: "Live since",
    className: "hidden sm:table-cell",
    cell: (s) => (s.liveSince ? <Time iso={s.liveSince} className="text-text-2" /> : <span className="text-xs text-muted">—</span>),
  },
  { id: "x", header: "", align: "right", cell: (s) => <StopButton s={s} /> },
];

/**
 * The platform's switch for live video on club websites. Off: no club's
 * page or app shows the player and the relay refuses public viewers, which
 * saves the server's upload for each viewer. Facebook lives carry on.
 */
export function WebsiteVideoSwitch() {
  const q = useLiveSwitches();
  const can = useCan();
  const confirm = useConfirm();
  const save = useAction((on: boolean) => backend().saveLiveSwitches({ websiteVideo: on }), {
    success: "Website live video saved",
    invalidate: [keys.liveSwitches, keys.audit],
  });
  const on = q.data?.websiteVideo ?? true;
  const ro = !can("settings");
  const flip = (next: boolean) => {
    if (next) return void save.mutate(true);
    void confirm({
      title: "Turn off website live video?",
      description:
        "For every club: the video leaves club websites and the app within a minute, and the server stops sending it to website viewers. Viewers already watching keep it until they leave. Facebook lives keep going.",
      tone: "danger",
      confirmLabel: "Turn off",
      action: () => save.mutateAsync(false),
    });
  };
  return (
    <Card className="mb-4 flex items-center justify-between gap-4 px-4 py-3">
      <span className="min-w-0">
        <span className="flex items-center gap-2 text-sm font-medium text-text">
          Website live video
          <Badge tone={on ? "ok" : "neutral"}>{on ? "On" : "Off"}</Badge>
        </span>
        <span className="block text-xs text-muted">
          {on
            ? "Club websites and the app show the live video. Each viewer uses the server's upload."
            : "Off for every club: no website player, no upload for viewers. Facebook lives work as usual."}
          {ro && " Only an owner can change it."}
        </span>
      </span>
      <Switch
        aria-label="Website live video"
        disabled={ro || q.isLoading || save.isPending}
        checked={on}
        onCheckedChange={flip}
      />
    </Card>
  );
}

const DEFAULTS = { q: "", state: "" };

export function StreamsPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useStreams();
  const rows = all.data?.filter((s) => (!f.state || s.state === f.state) && has(f.q, s.title, s.subtitle, s.clubName, s.destination));
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  return (
    <div>
      <PageHeader
        title="Streams and cameras"
        description="Camera links clubs made to stream matches to Facebook. Updates every 15 seconds. Stream keys and camera links stay hidden."
      />
      <WebsiteVideoSwitch />
      <DataTable
        columns={streamColumns}
        rows={rows ?? []}
        getRowId={(s) => s.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        rowClassName={(s) => (s.state === "ended" ? "opacity-70" : undefined)}
        empty={{
          icon: Video,
          title: filtered ? "No streams match these filters" : "No streams yet",
          description: "Pro clubs start one from the scoring screen.",
        }}
        toolbar={
          <FilterBar>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Match, club, page" />
            <FilterSelect
              label="State"
              value={f.state}
              onChange={(state) => setF({ state })}
              options={Object.entries(STATE).map(([value, [label]]) => ({ value, label }))}
            />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
    </div>
  );
}
