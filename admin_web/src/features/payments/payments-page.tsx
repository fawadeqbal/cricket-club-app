"use client";

import { Check, CreditCard, ImageIcon, X } from "lucide-react";
import * as React from "react";
import { toast } from "sonner";

import { ClubCell, IdChip, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { DescriptionList, PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Button } from "@/components/ui/button";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/controls";
import { Dialog, SheetContent } from "@/components/ui/dialog";
import { useUrlState } from "@/hooks/use-url-state";
import { usePayments } from "@/lib/data/api";
import type { Payment } from "@/lib/data/types";
import { format } from "@/lib/format";

const DEFAULTS = { status: "pending", q: "" };

const columns: Column<Payment>[] = [
  { id: "club", header: "Club", className: "min-w-56", cell: (p) => <ClubCell club={{ id: p.clubId, name: p.clubName }} sub={`${p.payerName} · ${p.payerNumber}`} /> },
  { id: "amount", header: "Amount", align: "right", cell: (p) => <span className="font-medium tabular">{format.pkr(p.amount)}</span> },
  { id: "for", header: "For", className: "hidden sm:table-cell", cell: (p) => (p.period === "year" ? "Pro · 1 year" : "Pro · 1 month") },
  { id: "method", header: "Paid with", className: "hidden md:table-cell", cell: (p) => p.method },
  { id: "status", header: "Status", cell: (p) => <StatusBadge status={p.status} /> },
  { id: "result", header: "Result", className: "hidden lg:table-cell", cell: (p) => (p.status === "approved" ? <span className="text-xs text-text-2">Pro till {format.date(p.proUntil)}</span> : p.status === "rejected" ? <span className="line-clamp-1 text-xs text-bad">{p.rejectReason}</span> : <span className="text-xs text-muted">—</span>) },
  { id: "sent", header: "Sent", cell: (p) => <Time iso={p.createdAt} className="text-text-2" /> },
];

export function PaymentsPage() {
  const [f, setF, reset] = useUrlState(DEFAULTS);
  const list = usePayments({ status: f.status === "all" ? "" : f.status, q: f.q });
  const all = usePayments({ status: "", q: "" });
  const counts = (s: string) => (all.data ?? []).filter((p) => p.status === s).length;
  const [open, setOpen] = React.useState<Payment | null>(null);
  const confirm = useConfirm();

  const decide = async (p: Payment, approve: boolean) => {
    const ok = await confirm(
      approve
        ? { title: `Approve ${format.pkr(p.amount)} from ${p.clubName}?`, description: `${p.clubName} gets Pro for ${p.period === "year" ? "1 year" : "1 month"}, added after any Pro time it still has.`, confirmLabel: "Approve and give Pro" }
        : { title: "Reject this payment?", description: "The club sees your reason in the app and can send a new receipt.", tone: "danger", confirmLabel: "Reject", reason: { required: true, label: "Reason", placeholder: "e.g. The amount on the receipt doesn't match." } },
    );
    if (ok) {
      toast.success(approve ? "Approved · Pro is on" : "Rejected");
      setOpen(null);
    }
  };

  return (
    <div>
      <PageHeader title="Payments" description="Payments clubs sent from the app with a receipt photo. Check the receipt against your account, then approve to turn Pro on." />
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
        columns={columns}
        rows={list.data ?? []}
        getRowId={(p) => p.id}
        loading={list.isLoading}
        error={list.error}
        onRowClick={setOpen}
        empty={{ icon: CreditCard, title: f.status === "pending" ? "Nothing to check" : "No payments here", description: f.status === "pending" ? "New payments from the app show up here." : undefined }}
        toolbar={
          <FilterBar>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="Club, payer name or number" />
            <ResetFilters show={!!f.q} onReset={reset} />
          </FilterBar>
        }
      />
      <Dialog open={!!open} onOpenChange={(o) => !o && setOpen(null)}>
        {open && (
          <SheetContent
            title={`${format.pkr(open.amount)} from ${open.clubName}`}
            description={`Pro · ${open.period === "year" ? "1 year" : "1 month"} · ${open.method}`}
            footer={
              open.status === "pending" && (
                <>
                  <Button variant="danger-ghost" onClick={() => void decide(open, false)}>
                    <X /> Reject
                  </Button>
                  <Button variant="primary" onClick={() => void decide(open, true)}>
                    <Check /> Approve and give Pro
                  </Button>
                </>
              )
            }
          >
            <div className="space-y-5">
              <div className="flex items-center justify-between gap-3">
                <ClubCell club={{ id: open.clubId, name: open.clubName }} sub={open.payerName} />
                <StatusBadge status={open.status} />
              </div>
              <div className="flex aspect-[3/4] max-h-80 w-full flex-col items-center justify-center gap-2 rounded-xl border border-dashed border-line-strong bg-surface-2 text-sm text-muted">
                <ImageIcon className="size-6" />
                Receipt photo
              </div>
              <DescriptionList
                items={[
                  { label: "Payment id", value: <IdChip id={open.id} /> },
                  { label: "Amount", value: format.pkr(open.amount) },
                  { label: "Paid with", value: open.method },
                  { label: "From number", value: open.payerNumber },
                  { label: "Sent", value: format.dateTime(open.createdAt) },
                  { label: "Decided", value: open.decidedAt ? format.dateTime(open.decidedAt) : "Not yet" },
                ]}
              />
            </div>
          </SheetContent>
        )}
      </Dialog>
    </div>
  );
}
