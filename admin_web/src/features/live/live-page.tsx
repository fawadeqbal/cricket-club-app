"use client";

import { Radio } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { StatCard } from "@/components/common/stat-card";
import { PageHeader } from "@/components/common/page";
import { DataTable } from "@/components/data-table/data-table";
import { Card, CardHeader } from "@/components/ui/card";
import { useNow } from "@/hooks/use-now";
import { useMatches, useStreams } from "@/lib/data/api";
import type { Match } from "@/lib/data/types";
import { format } from "@/lib/format";

import { MatchScore, MatchSheet, MatchStatus } from "../matches/matches-page";
import { streamColumns } from "../streams/streams-page";

/** What's happening right now: matches being scored and streams on air. */
export function LivePage() {
  const matches = useMatches();
  const streams = useStreams();
  const now = useNow();
  const live = (matches.data ?? []).filter((m) => m.status === "live");
  const today = (matches.data ?? []).filter((m) => m.status === "upcoming" && Date.parse(m.startsAt) - now < 86_400_000);
  const onAir = (streams.data ?? []).filter((s) => s.state !== "ended");
  const [edit, setEdit] = React.useState<Match | null>(null);
  return (
    <div className="space-y-5">
      <PageHeader title="Live now" description="Matches being scored and streams on air. Updates on its own." />
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="Matches live" value={live.length} icon={Radio} tone="bad" loading={matches.isLoading} />
        <StatCard
          label="Streams on air"
          value={onAir.filter((s) => s.state === "live").length}
          hint={`${format.number(onAir.reduce((a, s) => a + (s.viewers ?? 0), 0))} watching on Facebook · ${onAir.filter((s) => s.state === "reconnecting").length} reconnecting`}
          tone="bad"
          loading={streams.isLoading}
        />
        <StatCard label="Starting in 24 hours" value={today.length} tone="info" loading={matches.isLoading} />
        <StatCard label="Clubs scoring" value={new Set(live.map((m) => m.clubId)).size} tone="primary" loading={matches.isLoading} />
      </div>
      <Card>
        <CardHeader title="Matches live" />
        <DataTable
          className="rounded-t-none border-0 shadow-none"
          rows={live}
          loading={matches.isLoading}
          getRowId={(m) => m.id}
          onRowClick={setEdit}
          empty={{ icon: Radio, title: "No match is live right now" }}
          columns={[
            { id: "m", header: "Match", className: "py-2", cell: (m) => <MatchScore m={m} /> },
            { id: "s", header: "Status", cell: (m) => <MatchStatus m={m} /> },
            {
              id: "c",
              header: "Club",
              className: "hidden md:table-cell",
              cell: (m) => <ClubCell club={{ id: m.clubId, name: m.clubName }} sub={m.tournament ?? "Friendly"} />,
            },
            { id: "t", header: "Started", cell: (m) => <Time iso={m.startsAt} className="text-text-2" /> },
          ]}
        />
      </Card>
      <Card>
        <CardHeader title="Streams on air" description="Stop a stream that's stuck or shouldn't be running." />
        <DataTable
          className="rounded-t-none border-0 shadow-none"
          rows={onAir}
          loading={streams.isLoading}
          getRowId={(s) => s.id}
          columns={streamColumns}
          empty={{ title: "Nothing on air" }}
        />
      </Card>
      <Card>
        <CardHeader title="Starting in the next 24 hours" />
        <DataTable
          className="rounded-t-none border-0 shadow-none"
          rows={today}
          loading={matches.isLoading}
          getRowId={(m) => m.id}
          onRowClick={setEdit}
          empty={{ title: "Nothing scheduled" }}
          columns={[
            { id: "m", header: "Match", cell: (m) => <MatchScore m={m} /> },
            { id: "c", header: "Club", className: "hidden md:table-cell", cell: (m) => <ClubCell club={{ id: m.clubId, name: m.clubName }} /> },
            { id: "v", header: "Venue", className: "hidden lg:table-cell", cell: (m) => <span className="text-text-2">{m.venue || "—"}</span> },
            { id: "t", header: "Starts", cell: (m) => <Time iso={m.startsAt} className="text-text-2" /> },
          ]}
        />
      </Card>
      <MatchSheet match={edit} onClose={() => setEdit(null)} />
    </div>
  );
}
