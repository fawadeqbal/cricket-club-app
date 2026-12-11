"use client";

import { Gift } from "lucide-react";
import * as React from "react";

import { ClubCell, Time } from "@/components/common/bits";
import { ErrorState, PageHeader } from "@/components/common/page";
import { StatCard } from "@/components/common/stat-card";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, SearchInput } from "@/components/data-table/filters";
import { Badge, type Tone } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardFooter, CardHeader } from "@/components/ui/card";
import { Skeleton, Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, has, keys, useReferralSettings, useReferrals } from "@/lib/data/api";
import type { Referral, ReferralSettings } from "@/lib/data/types";
import { format } from "@/lib/format";

const STATUS: Record<Referral["status"], [string, Tone]> = {
  rewarded: ["Rewarded", "ok"],
  approved: ["Paid", "ok"],
  pending: ["Payment to check", "warn"],
  rejected: ["Payment rejected", "bad"],
};

const columns: Column<Referral>[] = [
  { id: "from", header: "Invited by", className: "min-w-48", cell: (r) => <ClubCell club={{ id: r.referrerId, name: r.referrerName }} /> },
  { id: "to", header: "New club", className: "min-w-48", cell: (r) => <ClubCell club={{ id: r.referredId, name: r.referredName }} /> },
  {
    id: "discount",
    header: "Their discount",
    align: "right",
    className: "hidden md:table-cell",
    cell: (r) => <span className="tabular">{format.pkr(r.discount)}</span>,
  },
  {
    id: "reward",
    header: "Reward",
    align: "right",
    cell: (r) =>
      r.rewardDays ? (
        <span className="tabular font-medium whitespace-nowrap text-ok">+{r.rewardDays} days</span>
      ) : (
        <span className="text-xs whitespace-nowrap text-muted">Not yet</span>
      ),
  },
  {
    id: "status",
    header: "Status",
    cell: (r) => (
      <Badge tone={STATUS[r.status][1]} dot>
        {STATUS[r.status][0]}
      </Badge>
    ),
  },
  { id: "at", header: "When", className: "hidden 2xl:table-cell", cell: (r) => <Time iso={r.at} className="text-text-2" /> },
];

/** Clubs that brought other clubs, and the reward settings. */
export function ReferralsPage() {
  const q = useReferrals();
  const settings = useReferralSettings();
  const [f, setF] = useUrlState({ q: "" });
  const rows = (q.data ?? []).filter((r) => has(f.q, r.referrerName, r.referredName));
  const rewarded = (q.data ?? []).filter((r) => r.status === "rewarded");
  const days = rewarded.reduce((a, r) => a + (r.rewardDays ?? 0), 0);
  const inviters = new Set(rewarded.map((r) => r.referrerId)).size;
  return (
    <div className="space-y-5">
      <PageHeader
        title="Invite rewards"
        description="Every club has its own invite code in the app. A new club that pays with it gets a discount on its first payment; when you approve that payment, the club that invited it gets free days of Pro."
      />
      <div className="grid gap-5 xl:grid-cols-[1fr_340px]">
        <div className="min-w-0 space-y-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <StatCard label="Clubs brought in" value={rewarded.length} icon={Gift} tone="primary" loading={q.isLoading} />
            <StatCard label="Clubs rewarded" value={inviters} loading={q.isLoading} />
            <StatCard label="Free days given" value={days} tone="money" loading={q.isLoading} />
          </div>
          <DataTable
            columns={columns}
            rows={rows}
            getRowId={(r) => r.id}
            loading={q.isLoading}
            error={q.error}
            onRetry={() => void q.refetch()}
            empty={{ icon: Gift, title: "No invites used yet", description: "When a club pays with another club's code it shows here." }}
            toolbar={
              <FilterBar>
                <SearchInput value={f.q} onChange={(v) => setF({ q: v })} placeholder="Club name" />
              </FilterBar>
            }
          />
        </div>
        <aside>
          {settings.error ? (
            <ErrorState error={settings.error} onRetry={() => void settings.refetch()} />
          ) : !settings.data ? (
            <Skeleton className="h-72 rounded-xl" />
          ) : (
            <SettingsForm key={JSON.stringify(settings.data)} saved={settings.data} />
          )}
        </aside>
      </div>
    </div>
  );
}

function SettingsForm({ saved }: { saved: ReferralSettings }) {
  const [v, setV] = React.useState(saved);
  const can = useCan();
  const ro = !can("settings");
  const save = useAction((x: ReferralSettings) => backend().saveReferralSettings(x), {
    success: "Invite rewards saved",
    invalidate: [keys.referralSettings, keys.audit],
  });
  const dirty = JSON.stringify(v) !== JSON.stringify(saved);
  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        save.mutate(v);
      }}
    >
      <Card>
        <CardHeader title="Rewards" />
        <CardBody className="space-y-4">
          <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
            <span>
              <span className="block text-sm font-medium text-text">Invites on</span>
              <span className="block text-xs text-muted">Off: codes stop giving discounts and rewards.</span>
            </span>
            <Switch disabled={ro} checked={v.on} onCheckedChange={(on) => setV({ ...v, on })} />
          </label>
          <Field label="Free Pro days for the club that invites" hint="Added after any Pro it still has.">
            <Input disabled={ro} type="number" min={0} max={365} value={v.rewardDays} onChange={(e) => setV({ ...v, rewardDays: Number(e.target.value) })} />
          </Field>
          <Field label="Discount for the new club (%)" hint="On its first payment only.">
            <Input disabled={ro} type="number" min={0} max={90} value={v.discountPct} onChange={(e) => setV({ ...v, discountPct: Number(e.target.value) })} />
          </Field>
          <Field label="Most rewards a club can earn in a year" hint="Stops one club farming free Pro.">
            <Input disabled={ro} type="number" min={0} max={100} value={v.maxPerYear} onChange={(e) => setV({ ...v, maxPerYear: Number(e.target.value) })} />
          </Field>
          <ul className="list-disc space-y-1 rounded-lg border border-line p-3 pl-7 text-xs text-text-2">
            <li>Rewards are given only when you approve the new club&apos;s payment.</li>
            <li>Clubs that share an owner, admin, treasurer or phone can&apos;t invite each other.</li>
            <li>A code works on a club&apos;s first payment only, once per club.</li>
            <li>After 10 wrong codes in an hour, a person can&apos;t try codes for an hour.</li>
          </ul>
          <p className="rounded-lg bg-surface-2 p-3 text-xs text-text-2">
            In the app: “Get {v.rewardDays} days of Pro free for every club that joins with your code. They get {v.discountPct}% off their first payment.”
          </p>
        </CardBody>
        {!ro && (
          <CardFooter>
            <Button disabled={!dirty} onClick={() => setV(saved)}>
              Undo
            </Button>
            <Button type="submit" variant="primary" disabled={!dirty} loading={save.isPending}>
              Save
            </Button>
          </CardFooter>
        )}
      </Card>
      {ro && <p className="mt-2 text-xs text-muted">Only an owner can change invite rewards.</p>}
    </form>
  );
}
