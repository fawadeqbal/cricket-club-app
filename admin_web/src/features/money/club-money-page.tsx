"use client";

import { Ban, Wallet } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { StatCard } from "@/components/common/stat-card";
import { PageHeader } from "@/components/common/page";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/controls";
import { useAction } from "@/hooks/use-action";
import { useNow } from "@/hooks/use-now";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, has, keys, useClubOptions, useGoals, useTransactions } from "@/lib/data/api";
import type { FundGoal, Transaction } from "@/lib/data/types";
import { format } from "@/lib/format";
import { cn } from "@/lib/utils";

function VoidButton({ t }: { t: Transaction }) {
  const confirm = useConfirm();
  const can = useCan();
  const run = useAction((v: { id: string; reason: string }) => backend().voidTransaction(v.id, v.reason), {
    success: "Entry voided",
    invalidate: [keys.transactions, keys.clubs, ["club"], keys.goals, keys.audit],
  });
  if (t.status === "void" || !can("billing")) return null;
  return (
    <Button
      size="xs"
      variant="danger-ghost"
      onClick={(e) => {
        e.stopPropagation();
        void confirm({
          title: `Void ${format.pkr(t.amount)} ${t.category}?`,
          description: "It stays in the club's ledger, crossed out, and stops counting in their totals. The club sees your reason.",
          tone: "danger",
          confirmLabel: "Void entry",
          reason: { required: true, label: "Reason" },
          action: ({ reason }) => run.mutateAsync({ id: t.id, reason }),
        });
      }}
    >
      <Ban /> Void
    </Button>
  );
}

const txColumns: Column<Transaction>[] = [
  {
    id: "amount",
    header: "Amount",
    align: "right",
    cell: (t) => (
      <span className={cn("font-medium tabular", t.status === "void" ? "text-muted line-through" : t.direction === "in" ? "text-ok" : "text-text")}>
        {t.direction === "in" ? "+" : "−"}
        {format.pkr(t.amount)}
      </span>
    ),
  },
  {
    id: "what",
    header: "What",
    className: "min-w-44",
    cell: (t) => (
      <span>
        <span className="block text-text">{t.category}</span>
        <span className="text-xs text-muted">
          {t.partyName || "—"} · {t.method}
        </span>
      </span>
    ),
  },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (t) => <ClubCell club={{ id: t.clubId, name: t.clubName }} /> },
  {
    id: "status",
    header: "",
    className: "hidden sm:table-cell",
    cell: (t) => (t.status === "void" ? <Badge title={t.voidReason}>Void · {t.voidReason}</Badge> : null),
  },
  { id: "date", header: "Date", cell: (t) => <Time iso={t.date} mode="date" className="text-text-2" /> },
  { id: "x", header: "", align: "right", cell: (t) => <VoidButton t={t} /> },
];

const goalColumns: Column<FundGoal>[] = [
  { id: "title", header: "Goal", className: "min-w-44", cell: (g) => <span className="font-medium text-text">{g.title}</span> },
  { id: "club", header: "Club", className: "hidden md:table-cell", cell: (g) => <ClubCell club={{ id: g.clubId, name: g.clubName }} /> },
  {
    id: "progress",
    header: "Raised",
    cell: (g) => (
      <span className="block w-44">
        <span className="flex justify-between text-xs tabular">
          <span className="text-text">{format.pkr(g.raised)}</span>
          <span className="text-muted">of {format.pkr(g.target)}</span>
        </span>
        <span className="mt-1 block h-1.5 rounded-full bg-surface-3">
          <span className="block h-full rounded-full bg-chart-1" style={{ width: `${Math.min(100, (g.raised / g.target) * 100)}%` }} />
        </span>
      </span>
    ),
  },
  { id: "deadline", header: "By", cell: (g) => <Time iso={g.deadline} mode="date" className="text-text-2" /> },
];

const DEFAULTS = { q: "", dir: "", club: "", status: "", tab: "ledger" };

/** Members' fees, donations and expenses that clubs record in the app. */
export function ClubMoneyPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const tx = useTransactions();
  const goals = useGoals();
  const clubs = useClubOptions();
  const rows = tx.data?.filter(
    (t) =>
      (!f.dir || t.direction === f.dir) &&
      (!f.club || t.clubId === f.club) &&
      (!f.status || t.status === f.status) &&
      has(f.q, t.category, t.partyName, t.clubName, t.note),
  );
  const filtered = ["q", "dir", "club", "status"].some((k) => f[k as keyof typeof f] !== "");
  const now = useNow();
  const active = (tx.data ?? []).filter((t) => t.status === "active" && now - Date.parse(t.date) < 30 * 86_400_000);
  const sum = (d: string) => active.filter((t) => t.direction === d).reduce((a, t) => a + t.amount, 0);
  return (
    <div className="space-y-5">
      <PageHeader
        title="Club fees and funds"
        description="The money clubs record in the app: members' fees, donations, sponsors and expenses. You can void a wrong entry; entries are never deleted."
      />
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="Money in, 30 days" value={format.pkr(sum("in"))} tone="ok" loading={tx.isLoading} />
        <StatCard label="Money out, 30 days" value={format.pkr(sum("out"))} tone="warn" loading={tx.isLoading} />
        <StatCard label="Entries, 30 days" value={format.number(active.length)} loading={tx.isLoading} />
        <StatCard
          label="Fund goals running"
          value={format.number((goals.data ?? []).filter((g) => g.raised < g.target).length)}
          tone="primary"
          loading={goals.isLoading}
        />
      </div>
      <Tabs value={f.tab} onValueChange={(tab) => setF({ tab })}>
        <TabsList>
          <TabsTrigger value="ledger" count={tx.data?.length}>
            Ledger
          </TabsTrigger>
          <TabsTrigger value="goals" count={goals.data?.length}>
            Fund goals
          </TabsTrigger>
        </TabsList>
        <div className="pt-4">
          <TabsContent value="ledger">
            <DataTable
              columns={txColumns}
              rows={rows ?? []}
              getRowId={(t) => t.id}
              loading={tx.isLoading}
              error={tx.error}
              onRetry={() => void tx.refetch()}
              rowClassName={(t) => (t.status === "void" ? "opacity-60" : undefined)}
              empty={{ icon: Wallet, title: filtered ? "Nothing matches these filters" : "No money recorded yet" }}
              toolbar={
                <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "entry", "entries")}</span>}>
                  <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Category, person, club" />
                  <FilterSelect
                    label="In or out"
                    value={f.dir}
                    onChange={(dir) => setF({ dir })}
                    options={[
                      { value: "in", label: "Money in" },
                      { value: "out", label: "Money out" },
                    ]}
                  />
                  <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
                  <FilterSelect
                    label="Status"
                    value={f.status}
                    onChange={(status) => setF({ status })}
                    options={[
                      { value: "active", label: "Counted" },
                      { value: "void", label: "Void" },
                    ]}
                  />
                  <ResetFilters show={filtered} onReset={reset} />
                </FilterBar>
              }
            />
          </TabsContent>
          <TabsContent value="goals">
            <DataTable
              columns={goalColumns}
              rows={goals.data ?? []}
              getRowId={(g) => g.id}
              loading={goals.isLoading}
              error={goals.error}
              empty={{ title: "No fund goals yet", description: "Pro clubs set goals like new kit or a bowling machine." }}
            />
          </TabsContent>
        </div>
      </Tabs>
    </div>
  );
}
