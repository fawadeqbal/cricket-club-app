"use client";

import { Plus, Trash2 } from "lucide-react";
import * as React from "react";

import { ErrorState, PageHeader } from "@/components/common/page";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardFooter, CardHeader } from "@/components/ui/card";
import { Skeleton } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input, NativeSelect, Textarea } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useCan } from "@/lib/auth";
import { backend, keys, usePayInfo } from "@/lib/data/api";
import type { PayInfo, PayMethod } from "@/lib/data/types";

const KINDS = [
  { value: "easypaisa", label: "Easypaisa" },
  { value: "jazzcash", label: "JazzCash" },
  { value: "bank", label: "Bank account" },
  { value: "other", label: "Other" },
];

/** The accounts clubs pay into, shown on the app's Pro screen. */
export function PayAccountsPage() {
  const q = usePayInfo();
  return (
    <div className="space-y-5">
      <PageHeader
        title="Payment accounts"
        description="Where clubs send money for Pro. The app shows these on the Pro screen, with your note and WhatsApp number for questions."
      />
      {q.error ? (
        <ErrorState error={q.error} onRetry={() => void q.refetch()} />
      ) : !q.data ? (
        <Skeleton className="h-96 rounded-xl" />
      ) : (
        // Keyed by the saved values: a save (or a change elsewhere) starts a fresh draft.
        <PayAccountsForm key={JSON.stringify(q.data)} saved={q.data} />
      )}
    </div>
  );
}

function PayAccountsForm({ saved }: { saved: PayInfo }) {
  const [v, setV] = React.useState<PayInfo>(saved);
  const can = useCan();
  const save = useAction((p: PayInfo) => backend().savePayInfo(p), { success: "Payment accounts saved", invalidate: [keys.payInfo, keys.audit] });
  const dirty = JSON.stringify(v) !== JSON.stringify(saved);
  const setM = (i: number, p: Partial<PayMethod>) => setV((cur) => ({ ...cur, methods: cur.methods.map((m, j) => (j === i ? { ...m, ...p } : m)) }));
  const ro = !can("settings");

  return (
    <form
      onSubmit={(e) => {
        e.preventDefault();
        save.mutate(v);
      }}
      className="grid gap-5 xl:grid-cols-[1fr_360px]"
    >
      <div className="space-y-3">
        {v.methods.map((m, i) => (
          <Card key={i}>
            <CardHeader
              title={m.title || "New account"}
              actions={
                !ro && (
                  <Button
                    size="icon-xs"
                    variant="danger-ghost"
                    aria-label="Remove account"
                    onClick={() => setV({ ...v, methods: v.methods.filter((_, j) => j !== i) })}
                  >
                    <Trash2 />
                  </Button>
                )
              }
            />
            <CardBody className="grid gap-4 sm:grid-cols-2">
              <Field label="Type">
                <NativeSelect disabled={ro} value={m.kind} onChange={(e) => setM(i, { kind: e.target.value })}>
                  {KINDS.map((k) => (
                    <option key={k.value} value={k.value}>
                      {k.label}
                    </option>
                  ))}
                </NativeSelect>
              </Field>
              <Field label="Shown as" hint="e.g. Meezan Bank, Easypaisa">
                <Input disabled={ro} required value={m.title} onChange={(e) => setM(i, { title: e.target.value })} />
              </Field>
              <Field label="Account name">
                <Input disabled={ro} value={m.accountName} onChange={(e) => setM(i, { accountName: e.target.value })} />
              </Field>
              <Field label={m.kind === "bank" ? "IBAN or account number" : "Mobile number"}>
                <Input disabled={ro} required value={m.accountNumber} onChange={(e) => setM(i, { accountNumber: e.target.value })} className="font-mono" />
              </Field>
            </CardBody>
          </Card>
        ))}
        {!ro && (
          <Button onClick={() => setV({ ...v, methods: [...v.methods, { kind: "easypaisa", title: "", accountName: "", accountNumber: "" }] })}>
            <Plus /> Add an account
          </Button>
        )}
      </div>
      <aside className="space-y-5">
        <Card>
          <CardHeader title="Shown with the accounts" />
          <CardBody className="space-y-4">
            <Field label="Note for clubs" optional>
              <Textarea
                disabled={ro}
                rows={3}
                value={v.note}
                onChange={(e) => setV({ ...v, note: e.target.value })}
                placeholder="Use your club name as the payment reference."
              />
            </Field>
            <Field label="WhatsApp for questions" optional>
              <Input disabled={ro} inputMode="tel" value={v.whatsapp} onChange={(e) => setV({ ...v, whatsapp: e.target.value })} />
            </Field>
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
        {ro && <p className="text-xs text-muted">Only an owner can change payment accounts.</p>}
      </aside>
    </form>
  );
}
