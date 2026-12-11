"use client";

import { Receipt } from "lucide-react";

import { ClubCell, Time } from "@/components/common/bits";
import { StatCard } from "@/components/common/stat-card";
import { PageHeader } from "@/components/common/page";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Badge, type Tone } from "@/components/ui/badge";
import { useNow } from "@/hooks/use-now";
import { useUrlState } from "@/hooks/use-url-state";
import { has, useBilling, useClubOptions } from "@/lib/data/api";
import type { BillingEvent } from "@/lib/data/types";
import { format } from "@/lib/format";

export const KIND: Record<string, [string, Tone]> = {
  payment: ["Payment", "ok"],
  payment_rejected: ["Payment rejected", "bad"],
  refund: ["Refund", "warn"],
  manual_grant: ["Pro given", "money"],
  plan_changed: ["Plan changed", "info"],
  trial_started: ["Trial started", "trust"],
  trial_extended: ["Trial extended", "trust"],
  payment_sent: ["Payment sent", "warn"],
  promo_days: ["Free days (code)", "money"],
  referral_reward: ["Invite reward", "money"],
};

export const billingColumns: Column<BillingEvent>[] = [
  { id: "kind", header: "What", cell: (b) => <Badge tone={KIND[b.kind]?.[1] ?? "neutral"}>{KIND[b.kind]?.[0] ?? format.enum(b.kind.toUpperCase())}</Badge> },
  { id: "club", header: "Club", className: "min-w-52", cell: (b) => <ClubCell club={{ id: b.clubId, name: b.clubName }} /> },
  { id: "note", header: "Details", className: "hidden md:table-cell", cell: (b) => <span className="line-clamp-1 text-text-2">{b.note || "—"}</span> },
  {
    id: "amount",
    header: "Amount",
    align: "right",
    cell: (b) => (b.amount ? <span className="font-medium tabular">{format.pkr(b.amount)}</span> : <span className="text-xs text-muted">—</span>),
  },
  { id: "at", header: "When", cell: (b) => <Time iso={b.at} className="text-text-2" /> },
];

const DEFAULTS = { q: "", kind: "", club: "", from: "", to: "" };

export function BillingPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useBilling();
  const clubs = useClubOptions();
  const rows = all.data?.filter((b) => (!f.kind || b.kind === f.kind) && (!f.club || b.clubId === f.club) && has(f.q, b.clubName, b.note));
  const filtered = Object.entries(f).some(([k, v]) => v !== DEFAULTS[k as keyof typeof DEFAULTS]);
  const now = useNow();
  const paid = (days: number) =>
    (all.data ?? []).filter((b) => b.kind === "payment" && now - Date.parse(b.at) < days * 86_400_000).reduce((a, b) => a + b.amount, 0);
  return (
    <div className="space-y-5">
      <PageHeader title="Billing history" description="Every payment, plan change and trial, newest first. Shown in each club's page too." />
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        <StatCard label="Paid this week" value={format.pkr(paid(7))} tone="money" loading={all.isLoading} />
        <StatCard label="Paid in 30 days" value={format.pkr(paid(30))} tone="money" loading={all.isLoading} />
        <StatCard label="Paid all time" value={format.pkr(paid(100000))} tone="money" loading={all.isLoading} />
        <StatCard
          label="Trials started in 30 days"
          value={(all.data ?? []).filter((b) => b.kind === "trial_started" && now - Date.parse(b.at) < 30 * 86_400_000).length}
          tone="trust"
          loading={all.isLoading}
        />
      </div>
      <DataTable
        columns={billingColumns}
        rows={rows ?? []}
        getRowId={(b) => b.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        empty={{ icon: Receipt, title: filtered ? "Nothing matches these filters" : "No billing yet" }}
        toolbar={
          <FilterBar end={<span className="text-xs text-muted tabular">{format.count(rows?.length ?? 0, "entry", "entries")}</span>}>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Club or details" />
            <FilterSelect
              label="What"
              value={f.kind}
              onChange={(kind) => setF({ kind })}
              options={Object.entries(KIND).map(([value, [label]]) => ({ value, label }))}
            />
            <FilterSelect label="Club" value={f.club} onChange={(club) => setF({ club })} options={clubs} />
            <ResetFilters show={filtered} onReset={reset} />
          </FilterBar>
        }
      />
    </div>
  );
}
