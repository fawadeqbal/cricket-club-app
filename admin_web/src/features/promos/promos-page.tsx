"use client";

import { Plus, TicketPercent, Trash2 } from "lucide-react";
import * as React from "react";

import { Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { FormSheet } from "@/components/common/form-sheet";
import { PageHeader } from "@/components/common/page";
import { StatCard } from "@/components/common/stat-card";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, SearchInput } from "@/components/data-table/filters";
import { Badge, type Tone } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Segmented, Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, has, keys, usePromoCodes } from "@/lib/data/api";
import type { PromoInput } from "@/lib/data/backend";
import type { PromoCode } from "@/lib/data/types";
import { format } from "@/lib/format";

/** What the code gives, in a few words. */
export const promoWhat = (p: Pick<PromoCode, "kind" | "value">) =>
  p.kind === "percent" ? `${p.value}% off` : p.kind === "amount" ? `${format.pkr(p.value)} off` : `${p.value} days of Pro free`;

/** Live, off, expired or used up: whether a club can use it now. */
export function promoState(p: PromoCode): [string, Tone] {
  if (!p.active) return ["Off", "neutral"];
  if (p.expiresAt && p.expiresAt < new Date().toISOString()) return ["Expired", "warn"];
  if (p.maxUses != null && p.used + p.pending >= p.maxUses) return ["Used up", "warn"];
  return ["Live", "ok"];
}

const FOR: Record<PromoCode["appliesTo"], string> = { both: "Monthly and yearly", year: "Yearly only", month: "Monthly only" };

const columns: Column<PromoCode>[] = [
  {
    id: "code",
    header: "Code",
    className: "min-w-48",
    cell: (p) => (
      <span>
        <span className="block font-mono text-sm font-semibold tracking-wide text-text">{p.code}</span>
        {p.note && <span className="line-clamp-1 text-xs text-muted">{p.note}</span>}
      </span>
    ),
  },
  {
    id: "what",
    header: "Gives",
    cell: (p) => <Badge tone={p.kind === "days" ? "trust" : "money"}>{promoWhat(p)}</Badge>,
  },
  {
    id: "for",
    header: "For",
    className: "hidden md:table-cell",
    cell: (p) => (
      <span className="text-xs text-text-2">
        {p.kind === "days" ? "Any club" : FOR[p.appliesTo]}
        {p.firstPaymentOnly && <span className="block text-muted">First payment only</span>}
      </span>
    ),
  },
  {
    id: "uses",
    header: "Used",
    align: "right",
    cell: (p) => (
      <span className="tabular">
        {p.used}
        {p.maxUses != null && <span className="text-muted"> / {p.maxUses}</span>}
        {p.pending > 0 && <span className="block text-xs text-warn">{p.pending} to check</span>}
      </span>
    ),
  },
  {
    id: "given",
    header: "Discount given",
    align: "right",
    className: "hidden lg:table-cell",
    cell: (p) => <span className="tabular text-text-2">{p.kind === "days" ? "—" : format.pkr(p.given)}</span>,
  },
  {
    id: "expires",
    header: "Ends",
    className: "hidden sm:table-cell",
    cell: (p) => (p.expiresAt ? <Time iso={p.expiresAt} mode="date" className="text-text-2" /> : <span className="text-xs text-muted">Never</span>),
  },
  {
    id: "state",
    header: "Status",
    cell: (p) => {
      const [label, tone] = promoState(p);
      return (
        <Badge tone={tone} dot>
          {label}
        </Badge>
      );
    },
  },
];

export function PromosPage() {
  const q = usePromoCodes();
  const [f, setF] = useUrlState({ q: "" });
  const [edit, setEdit] = React.useState<PromoCode | "new" | null>(null);
  const can = useCan();
  const rows = (q.data ?? []).filter((p) => has(f.q, p.code, p.note));
  const live = (q.data ?? []).filter((p) => promoState(p)[0] === "Live").length;
  const used = (q.data ?? []).reduce((a, p) => a + p.used, 0);
  const given = (q.data ?? []).reduce((a, p) => a + p.given, 0);
  return (
    <div>
      <PageHeader
        title="Promo codes"
        description="Codes clubs type in the app when they get Pro: a % or PKR amount off a payment, or free days of Pro with nothing to pay. Each club can use a code once."
        actions={
          can("billing") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> New code
            </Button>
          )
        }
      />
      <div className="mb-5 grid gap-3 sm:grid-cols-3">
        <StatCard label="Live codes" value={live} icon={TicketPercent} tone="primary" loading={q.isLoading} />
        <StatCard label="Times used" value={used} loading={q.isLoading} />
        <StatCard label="Discount given" value={format.pkr(given)} tone="money" loading={q.isLoading} />
      </div>
      <DataTable
        columns={columns}
        rows={rows}
        getRowId={(p) => p.id}
        loading={q.isLoading}
        error={q.error}
        onRetry={() => void q.refetch()}
        onRowClick={setEdit}
        empty={{ icon: TicketPercent, title: "No promo codes yet", description: "Make one to run an offer, e.g. WINTER20 for 20% off yearly." }}
        toolbar={
          <FilterBar>
            <SearchInput value={f.q} onChange={(v) => setF({ q: v })} placeholder="Code or note" />
          </FilterBar>
        }
      />
      {edit && <PromoForm key={edit === "new" ? "new" : edit.id} p={edit} onClose={() => setEdit(null)} />}
    </div>
  );
}

const blank: PromoInput = {
  code: "",
  kind: "percent",
  value: 20,
  appliesTo: "both",
  firstPaymentOnly: false,
  maxUses: null,
  expiresAt: null,
  active: true,
  note: "",
};

function PromoForm({ p, onClose }: { p: PromoCode | "new"; onClose: () => void }) {
  const existing = p !== "new" ? p : null;
  const [v, setV] = React.useState<PromoInput>(() =>
    existing
      ? {
          id: existing.id,
          code: existing.code,
          kind: existing.kind,
          value: existing.value,
          appliesTo: existing.appliesTo,
          firstPaymentOnly: existing.firstPaymentOnly,
          maxUses: existing.maxUses,
          expiresAt: existing.expiresAt,
          active: existing.active,
          note: existing.note,
        }
      : blank,
  );
  const [err, setErr] = React.useState("");
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.promos, keys.audit];
  const save = useAction((x: PromoInput) => backend().savePromo(x), { success: "Saved", invalidate: inv });
  const del = useAction((id: string) => backend().deletePromo(id), { success: "Deleted", invalidate: inv });
  const set = (x: Partial<PromoInput>) => setV((cur) => ({ ...cur, ...x }));
  const used = existing ? existing.used + existing.pending : 0;

  const submit = () => {
    const code = v.code.trim().toUpperCase();
    if (!/^[A-Z0-9]{3,20}$/.test(code)) return (setErr("3 to 20 letters and numbers, no spaces."), false);
    if (v.kind === "percent" && (v.value < 1 || v.value > 90)) return (setErr("A % code is between 1 and 90."), false);
    if (v.kind === "days" && (v.value < 1 || v.value > 366)) return (setErr("Free days are between 1 and 366."), false);
    if (v.value < 1) return (setErr("Enter an amount."), false);
    setErr("");
    return save.mutateAsync({ ...v, code });
  };

  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? `Code ${existing.code}` : "New promo code"}
      description={existing ? `Used ${format.count(existing.used, "time")}${existing.pending ? ` · ${existing.pending} to check` : ""}` : undefined}
      submitLabel={existing ? "Save" : "Create code"}
      pending={save.isPending}
      readOnly={!can("billing")}
      onSubmit={submit}
      danger={
        existing && (
          <Button
            variant="danger-ghost"
            onClick={async () => {
              if (
                await confirm({
                  title: `Delete ${existing.code}?`,
                  description: used ? "Clubs already used it. Their payments keep the code; switching it off is usually better." : "Nobody has used it yet.",
                  tone: "danger",
                  confirmLabel: "Delete",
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
      <Field label="Code" error={err} hint="Clubs type this in the app. Letters and numbers only.">
        <Input
          required
          maxLength={20}
          className="font-mono uppercase tracking-wide"
          value={v.code}
          onChange={(e) => set({ code: e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, "") })}
          placeholder="WINTER20"
        />
      </Field>
      <Field label="Gives">
        <Segmented
          value={v.kind}
          onChange={(kind) => set({ kind, value: kind === "percent" ? 20 : kind === "amount" ? 1000 : 30 })}
          options={[
            { value: "percent", label: "% off" },
            { value: "amount", label: "PKR off" },
            { value: "days", label: "Free days" },
          ]}
        />
      </Field>
      <Field label={v.kind === "percent" ? "Percent off" : v.kind === "amount" ? "PKR off" : "Days of Pro"}>
        <Input
          type="number"
          min={1}
          max={v.kind === "percent" ? 90 : v.kind === "days" ? 366 : undefined}
          required
          value={v.value}
          onChange={(e) => set({ value: Number(e.target.value) })}
        />
      </Field>
      {v.kind !== "days" && (
        <Field label="Works on">
          <Segmented
            value={v.appliesTo}
            onChange={(appliesTo) => set({ appliesTo })}
            options={[
              { value: "both", label: "Both" },
              { value: "year", label: "Yearly" },
              { value: "month", label: "Monthly" },
            ]}
          />
        </Field>
      )}
      <div className="grid gap-4 sm:grid-cols-2">
        <Field label="Total uses" optional hint="Empty = no limit">
          <Input type="number" min={1} value={v.maxUses ?? ""} onChange={(e) => set({ maxUses: e.target.value ? Number(e.target.value) : null })} />
        </Field>
        <Field label="Last day" optional hint="Empty = never ends">
          <Input
            type="date"
            value={v.expiresAt ? v.expiresAt.slice(0, 10) : ""}
            onChange={(e) => set({ expiresAt: e.target.value ? new Date(`${e.target.value}T23:59:59`).toISOString() : null })}
          />
        </Field>
      </div>
      <Toggle
        label="First payment only"
        hint="Only for clubs that have never paid."
        checked={v.firstPaymentOnly}
        onChange={(firstPaymentOnly) => set({ firstPaymentOnly })}
      />
      <Toggle label="Live" hint="Off: clubs see “This code is not active”." checked={v.active} onChange={(active) => set({ active })} />
      <Field label="Note" optional hint="Only admins see this.">
        <Input maxLength={200} value={v.note} onChange={(e) => set({ note: e.target.value })} placeholder="Where you shared it" />
      </Field>
      <div className="rounded-xl border border-line bg-surface-2 p-3 text-sm">
        <p className="mb-1 text-xs text-muted">In the app</p>
        <p className="font-mono font-semibold">{v.code || "CODE"}</p>
        <p className="text-text-2">
          {v.kind === "days" ? `Turn on ${v.value} days of Pro free` : `${promoWhat(v)}${v.appliesTo === "both" ? "" : ` · ${FOR[v.appliesTo].toLowerCase()}`}`}
        </p>
      </div>
    </FormSheet>
  );
}

function Toggle({ label, hint, checked, onChange }: { label: string; hint: string; checked: boolean; onChange: (v: boolean) => void }) {
  return (
    <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
      <span>
        <span className="block text-sm font-medium text-text">{label}</span>
        <span className="block text-xs text-muted">{hint}</span>
      </span>
      <Switch checked={checked} onCheckedChange={onChange} />
    </label>
  );
}
