"use client";

import { Check, Minus, Pencil } from "lucide-react";
import * as React from "react";

import { PageHeader } from "@/components/common/page";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardFooter, CardHeader } from "@/components/ui/card";
import { Skeleton, Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useCan } from "@/lib/auth";
import { backend, keys, usePlans } from "@/lib/data/api";
import type { Plan } from "@/lib/data/types";
import { format } from "@/lib/format";

const LIMITS: { key: "maxMembers" | "maxMatchesMonth" | "maxActiveTournaments" | "maxTournamentTeams"; label: string }[] = [
  { key: "maxMembers", label: "Members" },
  { key: "maxMatchesMonth", label: "Scored matches a month" },
  { key: "maxActiveTournaments", label: "Running tournaments" },
  { key: "maxTournamentTeams", label: "Teams in a tournament" },
];
const FEATURES: { key: "exports" | "fundGoals" | "autoReminders" | "liveStream" | "playerStats" | "brackets"; label: string }[] = [
  { key: "liveStream", label: "Live stream to Facebook" },
  { key: "playerStats", label: "Player career stats" },
  { key: "brackets", label: "Tournament brackets" },
  { key: "fundGoals", label: "Fund goals" },
  { key: "autoReminders", label: "Automatic fee reminders" },
  { key: "exports", label: "PDF and Excel exports" },
];

export function PlansPage() {
  const plans = usePlans();
  return (
    <div className="space-y-5">
      <PageHeader
        title="Plans and prices"
        description="What Free and Pro include and cost. The app, the website and the server rules all read these, so a change here needs no app update."
      />
      <div className="grid gap-5 lg:grid-cols-2">
        {plans.isLoading
          ? [0, 1].map((i) => <Skeleton key={i} className="h-[30rem] rounded-xl" />)
          : (plans.data ?? []).map((p) => <PlanCard key={p.id} plan={p} />)}
      </div>
    </div>
  );
}

function PlanCard({ plan }: { plan: Plan }) {
  const [edit, setEdit] = React.useState<Plan | null>(null);
  const can = useCan();
  const save = useAction((p: Plan) => backend().savePlan(p), {
    success: `${plan.name} saved`,
    invalidate: [keys.plans, keys.audit, keys.dashboard],
    onSuccess: () => setEdit(null),
  });
  const v = edit ?? plan;
  const set = (p: Partial<Plan>) => edit && setEdit({ ...edit, ...p });
  const num = (x: string) => (x.trim() === "" ? null : Math.max(0, Number(x)));
  return (
    <Card className={edit ? "ring-2 ring-ring" : undefined}>
      <CardHeader
        title={
          <span className="flex items-center gap-2">
            {plan.name} <Badge tone={plan.id === "pro" ? "money" : "neutral"}>{format.count(plan.clubs, "club")}</Badge>
          </span>
        }
        description={plan.id === "pro" ? "Paid plan. Clubs pay by Easypaisa, JazzCash or bank and send a receipt." : "Every new club starts here."}
        actions={
          !edit &&
          can("plans") && (
            <Button size="xs" onClick={() => setEdit(plan)}>
              <Pencil /> Edit
            </Button>
          )
        }
      />
      <CardBody className="space-y-5">
        {edit ? (
          <div className="grid gap-4 sm:grid-cols-3">
            <Field label="Monthly (PKR)">
              <Input type="number" min={0} value={v.priceMonth} onChange={(e) => set({ priceMonth: Number(e.target.value) })} />
            </Field>
            <Field label="Yearly (PKR)">
              <Input type="number" min={0} value={v.priceYear} onChange={(e) => set({ priceYear: Number(e.target.value) })} />
            </Field>
            <Field label="Trial days">
              <Input type="number" min={0} max={90} value={v.trialDays} onChange={(e) => set({ trialDays: Number(e.target.value) })} />
            </Field>
            {plan.id === "pro" && (
              <Field label="Grace days after Pro ends">
                <Input type="number" min={0} max={14} value={v.graceDays} onChange={(e) => set({ graceDays: Number(e.target.value) })} />
              </Field>
            )}
          </div>
        ) : (
          <div className="flex items-end gap-6">
            <div>
              <p className="text-3xl font-semibold tracking-tight text-text tabular">{plan.priceMonth ? format.pkr(plan.priceMonth) : "Free"}</p>
              {plan.priceMonth > 0 && <p className="text-xs text-muted">a month · {format.pkr(plan.priceYear)} a year</p>}
            </div>
            {plan.id === "pro" && <p className="pb-1 text-xs text-muted">{plan.trialDays}-day free trial · Pro keeps working {plan.graceDays} days after it ends</p>}
          </div>
        )}
        <div>
          <p className="mb-2 text-xs font-medium tracking-wide text-muted uppercase">Limits</p>
          <ul className="divide-y divide-line rounded-lg border border-line">
            {LIMITS.map((l) => (
              <li key={l.key} className="flex items-center justify-between gap-3 px-3 py-2 text-sm">
                <span className="text-text-2">{l.label}</span>
                {edit ? (
                  <Input
                    className="h-8 w-28 text-right"
                    type="number"
                    min={0}
                    placeholder="No limit"
                    value={v[l.key] ?? ""}
                    onChange={(e) => set({ [l.key]: num(e.target.value) } as Partial<Plan>)}
                    aria-label={l.label}
                  />
                ) : (
                  <span className="font-medium text-text tabular">{v[l.key] == null ? "No limit" : format.number(v[l.key])}</span>
                )}
              </li>
            ))}
          </ul>
        </div>
        <div>
          <p className="mb-2 text-xs font-medium tracking-wide text-muted uppercase">Features</p>
          <ul className="divide-y divide-line rounded-lg border border-line">
            {FEATURES.map((ft) => (
              <li key={ft.key} className="flex items-center justify-between gap-3 px-3 py-2 text-sm">
                <span className="text-text-2">{ft.label}</span>
                {edit ? (
                  <Switch checked={v[ft.key]} onCheckedChange={(c) => set({ [ft.key]: c } as Partial<Plan>)} aria-label={ft.label} />
                ) : v[ft.key] ? (
                  <Check className="size-4 text-ok" aria-label="Included" />
                ) : (
                  <Minus className="size-4 text-muted" aria-label="Not included" />
                )}
              </li>
            ))}
          </ul>
        </div>
      </CardBody>
      {edit && (
        <CardFooter>
          <Button onClick={() => setEdit(null)}>Cancel</Button>
          <Button variant="primary" loading={save.isPending} onClick={() => save.mutate(edit)}>
            Save {plan.name}
          </Button>
        </CardFooter>
      )}
    </Card>
  );
}
