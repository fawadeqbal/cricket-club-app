"use client";

import { Check, CreditCard, ImageIcon, X } from "lucide-react";
import { useQuery } from "@tanstack/react-query";
import * as React from "react";
import { toast } from "sonner";

import { ClubCell, IdChip, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { DescriptionList, PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Button } from "@/components/ui/button";
import { Skeleton, Tabs, TabsList, TabsTrigger } from "@/components/ui/controls";
import { Dialog, SheetContent } from "@/components/ui/dialog";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, clubWide, has, usePayments } from "@/lib/data/api";
import type { Payment } from "@/lib/data/types";
import { format } from "@/lib/format";

export const paymentColumns: Column<Payment>[] = [
  {
    id: "club",
    header: "Club",
    className: "min-w-56",
    cell: (p) => <ClubCell club={{ id: p.clubId, name: p.clubName }} sub={`${p.payerName} · ${p.payerNumber}`} />,
  },
  {
    id: "amount",
    header: "Amount",
    align: "right",
    cell: (p) => (
      <span className="font-medium tabular">
        {format.pkr(p.amount)}
        {p.code && <span className="block font-mono text-[11px] font-normal text-money">{p.code}</span>}
      </span>
    ),
  },
  { id: "for", header: "For", className: "hidden sm:table-cell", cell: (p) => (p.period === "year" ? "Pro · 1 year" : "Pro · 1 month") },
  { id: "method", header: "Paid with", className: "hidden md:table-cell", cell: (p) => p.method || "—" },
  { id: "status", header: "Status", cell: (p) => <StatusBadge status={p.status} /> },
  {
    id: "result",
    header: "Result",
    className: "hidden lg:table-cell",
    cell: (p) =>
      p.status === "approved" ? (
        <span className="text-xs text-text-2">Pro till {format.date(p.proUntil)}</span>
      ) : p.status === "rejected" ? (
        <span className="line-clamp-1 text-xs text-bad">{p.rejectReason}</span>
      ) : (
        <span className="text-xs text-muted">—</span>
      ),
  },
  { id: "sent", header: "Sent", cell: (p) => <Time iso={p.createdAt} className="text-text-2" /> },
];

const DEFAULTS = { status: "pending", q: "" };

export function PaymentsPage() {
  const [f, setF] = useUrlState(DEFAULTS);
  const all = usePayments();
  const rows = all.data?.filter((p) => (f.status === "all" || p.status === f.status) && has(f.q, p.clubName, p.payerName, p.payerNumber, p.method));
  const counts = (s: string) => (all.data ?? []).filter((p) => p.status === s).length;
  const [open, setOpen] = React.useState<Payment | null>(null);

  return (
    <div>
      <PageHeader
        title="Payments"
        description="Payments clubs sent from the app with a receipt photo. Check the receipt against your account, then approve to turn Pro on."
      />
      <Tabs value={f.status} onValueChange={(status) => setF({ status })}>
        <TabsList className="mb-4">
          <TabsTrigger value="pending" count={counts("pending")}>
            To check
          </TabsTrigger>
          <TabsTrigger value="approved" count={counts("approved")}>
            Approved
          </TabsTrigger>
          <TabsTrigger value="rejected" count={counts("rejected")}>
            Rejected
          </TabsTrigger>
          <TabsTrigger value="all">All</TabsTrigger>
        </TabsList>
      </Tabs>
      <DataTable
        columns={paymentColumns}
        rows={rows ?? []}
        getRowId={(p) => p.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        onRowClick={setOpen}
        empty={{
          icon: CreditCard,
          title: f.status === "pending" ? "Nothing to check" : "No payments here",
          description: f.status === "pending" ? "New payments from the app show up here." : undefined,
        }}
        toolbar={
          <FilterBar>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Club, payer name or number" />
            <ResetFilters show={!!f.q} onReset={() => setF({ q: "" })} />
          </FilterBar>
        }
      />
      <PaymentSheet payment={open} onClose={() => setOpen(null)} />
    </div>
  );
}

function Receipt({ payment }: { payment: Payment }) {
  const path = payment.receiptPath;
  const url = useQuery({ queryKey: ["receipt", payment.id, path], queryFn: () => backend().receiptUrl(payment), staleTime: 5 * 60_000 });
  if (url.isLoading) return <Skeleton className="aspect-[3/4] max-h-96 w-full rounded-xl" />;
  if (!url.data)
    return (
      <div className="flex aspect-[3/4] max-h-80 w-full flex-col items-center justify-center gap-2 rounded-xl border border-dashed border-line-strong bg-surface-2 text-sm text-muted">
        <ImageIcon className="size-6" />
        {path ? "Couldn't load the receipt" : "No receipt photo"}
      </div>
    );
  return (
    <a href={url.data} target="_blank" rel="noreferrer" className="block overflow-hidden rounded-xl border border-line bg-surface-2">
      {/* eslint-disable-next-line @next/next/no-img-element -- signed URL from storage */}
      <img src={url.data} alt="Receipt" className="max-h-[28rem] w-full object-contain" />
    </a>
  );
}

/** Receipt and details in the right-hand panel; approve or reject from its footer. */
export function PaymentSheet({ payment: p, onClose }: { payment: Payment | null; onClose: () => void }) {
  const confirm = useConfirm();
  const can = useCan();
  const decide = useAction((v: { id: string; approve: boolean; reason: string }) => backend().decidePayment(v.id, v.approve, v.reason), {
    invalidate: clubWide,
    onSuccess: (_r, v) => toast.success(v.approve ? "Approved · Pro is on" : "Rejected"),
  });

  const run = async (approve: boolean) => {
    if (!p) return;
    const ok = await confirm(
      approve
        ? {
            title: `Approve ${format.pkr(p.amount)} from ${p.clubName}?`,
            description: `${p.clubName} gets Pro for ${p.period === "year" ? "1 year" : "1 month"}, added after any Pro time it still has.`,
            confirmLabel: "Approve and give Pro",
            action: () => decide.mutateAsync({ id: p.id, approve: true, reason: "" }),
          }
        : {
            title: "Reject this payment?",
            description: "The club sees your reason in the app and can send a new receipt.",
            tone: "danger",
            confirmLabel: "Reject",
            reason: { required: true, label: "Reason", placeholder: "e.g. The amount on the receipt doesn't match." },
            action: ({ reason }) => decide.mutateAsync({ id: p.id, approve: false, reason }),
          },
    );
    if (ok) onClose();
  };

  return (
    <Dialog open={!!p} onOpenChange={(o) => !o && onClose()}>
      {p && (
        <SheetContent
          title={`${format.pkr(p.amount)} from ${p.clubName}`}
          description={`Pro · ${p.period === "year" ? "1 year" : "1 month"}${p.method ? ` · ${p.method}` : ""}`}
          footer={
            p.status === "pending" && can("billing") ? (
              <>
                <Button variant="danger-ghost" onClick={() => void run(false)}>
                  <X /> Reject
                </Button>
                <Button variant="primary" onClick={() => void run(true)}>
                  <Check /> Approve and give Pro
                </Button>
              </>
            ) : undefined
          }
        >
          <div className="space-y-5">
            <div className="flex items-center justify-between gap-3">
              <ClubCell club={{ id: p.clubId, name: p.clubName }} sub={p.payerName} />
              <StatusBadge status={p.status} />
            </div>
            {p.reviewNotes.length > 0 && (
              <div className="rounded-lg border border-warn/40 bg-warn-soft p-3 text-sm text-warn">
                <p className="mb-1 font-semibold">Check before approving</p>
                <ul className="list-disc space-y-0.5 pl-4">
                  {p.reviewNotes.map((x) => (
                    <li key={x}>{x}</li>
                  ))}
                </ul>
              </div>
            )}
            <Receipt payment={p} />
            <DescriptionList
              items={[
                { label: "Payment id", value: <IdChip id={p.id} /> },
                { label: "Amount to check", value: <span className="font-semibold">{format.pkr(p.amount)}</span> },
                { label: "Plan price", value: format.pkr(p.listPrice), hidden: !p.discount },
                { label: "Code", value: <span className="font-mono">{p.code}</span>, hidden: !p.code },
                { label: "Invited by", value: `${p.referrerName} · gets free Pro days when you approve`, hidden: !p.referrerName },
                { label: "Discount", value: `− ${format.pkr(p.discount)}`, hidden: !p.discount },
                { label: "Paid with", value: p.method || "—" },
                { label: "From number", value: p.payerNumber || "—" },
                { label: "Sent", value: format.dateTime(p.createdAt) },
                { label: "Decided", value: p.decidedAt ? format.dateTime(p.decidedAt) : "Not yet" },
                { label: "Pro until", value: p.proUntil ? format.date(p.proUntil) : "—", hidden: p.status !== "approved" },
                { label: "Reason", value: p.rejectReason, hidden: p.status !== "rejected" },
              ]}
            />
          </div>
        </SheetContent>
      )}
    </Dialog>
  );
}
