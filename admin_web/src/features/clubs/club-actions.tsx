"use client";

import { Ban, CalendarPlus, Crown, MessageCircle, MoreHorizontal, Pencil, Receipt, Trash2, Undo2 } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { toast } from "sonner";

import { useConfirm } from "@/components/common/confirm";
import { FormSheet, Row } from "@/components/common/form-sheet";
import { Button } from "@/components/ui/button";
import { Segmented } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { Menu, MenuContent, MenuItem, MenuSeparator, MenuTrigger } from "@/components/ui/menu";
import { useAction } from "@/hooks/use-action";
import { useNow } from "@/hooks/use-now";
import { useCan } from "@/lib/auth";
import { backend, clubAccess, clubWide } from "@/lib/data/api";
import type { Club } from "@/lib/data/types";
import { format } from "@/lib/format";

const DAY = 86_400_000;
const addMonths = (from: Date, m: number) => {
  const d = new Date(from);
  d.setMonth(d.getMonth() + m);
  return d;
};

/** wa.me wants the number with the country code and no + or spaces; Pakistani numbers start 03… */
export function whatsappLink(phone: string, text = "") {
  let n = phone.replace(/[^\d+]/g, "");
  if (n.startsWith("+")) n = n.slice(1);
  else if (n.startsWith("00")) n = n.slice(2);
  else if (n.startsWith("0")) n = `92${n.slice(1)}`;
  return n.length >= 10 ? `https://wa.me/${n}${text ? `?text=${encodeURIComponent(text)}` : ""}` : null;
}

type Open = "pro" | "trial" | "payment" | "edit" | null;

/** Message owner, Give Pro, and the ⋯ menu for everything else on one club. */
export function ClubActions({ club }: { club: Club }) {
  const [open, setOpen] = React.useState<Open>(null);
  const close = () => setOpen(null);
  const confirm = useConfirm();
  const can = useCan();
  const router = useRouter();
  const suspended = club.status === "suspended";
  const access = clubAccess(club);
  const wa = whatsappLink(club.ownerPhone, `Assalam o alaikum ${club.ownerName.split(" ")[0]}, this is Cricket Club Manager about ${club.name}.`);

  const setPlan = useAction((v: { plan: "free" | "pro"; expires: string | null; note: string }) => backend().setPlan(club.id, v.plan, v.expires, v.note), {
    success: "Plan changed",
    invalidate: clubWide,
  });
  const status = useAction((v: { status: "active" | "suspended"; reason: string }) => backend().setStatus(club.id, v.status, v.reason), {
    success: suspended ? "Club reactivated" : "Club suspended",
    invalidate: clubWide,
  });
  const del = useAction(() => backend().deleteClub(club.id), { success: "Club deleted", invalidate: clubWide, onSuccess: () => router.push("/clubs") });

  return (
    <>
      {wa ? (
        <Button size="sm" asChild>
          <a href={wa} target="_blank" rel="noreferrer">
            <MessageCircle /> WhatsApp owner
          </a>
        </Button>
      ) : club.ownerEmail ? (
        <Button size="sm" asChild>
          <a href={`mailto:${club.ownerEmail}`}>
            <MessageCircle /> E-mail owner
          </a>
        </Button>
      ) : null}
      {can("billing") && (
        <Button size="sm" variant="primary" onClick={() => setOpen("pro")}>
          <Crown /> {access === "PRO" ? "Extend Pro" : "Give Pro"}
        </Button>
      )}
      <Menu>
        <MenuTrigger asChild>
          <Button size="icon-sm" aria-label="More actions">
            <MoreHorizontal />
          </Button>
        </MenuTrigger>
        <MenuContent className="w-56">
          {(can("billing") || can("clubs")) && access !== "PRO" && (
            <MenuItem icon={<CalendarPlus />} onSelect={() => setOpen("trial")}>
              {access === "TRIAL" ? "Extend trial" : "Give a trial"}
            </MenuItem>
          )}
          {can("billing") && (
            <MenuItem icon={<Receipt />} onSelect={() => setOpen("payment")}>
              Record a payment
            </MenuItem>
          )}
          {can("clubs") && (
            <MenuItem icon={<Pencil />} onSelect={() => setOpen("edit")}>
              Edit name and city
            </MenuItem>
          )}
          {can("billing") && (access === "PRO" || access === "TRIAL" || access === "EXPIRED") && (
            <MenuItem
              icon={<Undo2 />}
              onSelect={() =>
                void confirm({
                  title: `Move ${club.name} to Free?`,
                  description: "Pro features and any running trial stop now. Their data stays; Free limits apply to new members, matches and tournaments.",
                  confirmLabel: "Move to Free",
                  tone: "danger",
                  reason: { label: "Note", placeholder: "Why (kept in billing history)" },
                  action: ({ reason }) => setPlan.mutateAsync({ plan: "free", expires: null, note: reason }),
                })
              }
            >
              Move to Free
            </MenuItem>
          )}
          {can("clubs") && (
            <>
              <MenuSeparator />
              <MenuItem
                tone={suspended ? undefined : "danger"}
                icon={<Ban />}
                onSelect={() =>
                  void confirm(
                    suspended
                      ? {
                          title: `Reactivate ${club.name}?`,
                          description: "Members can use the club again straight away.",
                          confirmLabel: "Reactivate",
                          action: () => status.mutateAsync({ status: "active", reason: "" }),
                        }
                      : {
                          title: `Suspend ${club.name}?`,
                          description: "The club becomes read-only for its members until you reactivate it. Nothing is deleted.",
                          tone: "danger",
                          confirmLabel: "Suspend",
                          reason: { required: true, label: "Reason", placeholder: "e.g. Fake payments, abuse" },
                          action: ({ reason }) => status.mutateAsync({ status: "suspended", reason }),
                        },
                  )
                }
              >
                {suspended ? "Reactivate club" : "Suspend club"}
              </MenuItem>
            </>
          )}
          {can("delete") && (
            <MenuItem
              tone="danger"
              icon={<Trash2 />}
              onSelect={() =>
                void confirm({
                  title: `Delete ${club.name}?`,
                  description: "Deletes the club with its members, money records, matches, tournaments and streams, for everyone. This can't be undone.",
                  tone: "danger",
                  confirmLabel: "Delete club forever",
                  typeToConfirm: "DELETE",
                  action: () => del.mutateAsync(),
                })
              }
            >
              Delete club
            </MenuItem>
          )}
        </MenuContent>
      </Menu>
      {/* Mounted only while open, so each opens with fresh values. */}
      {open === "pro" && <GiveProDialog club={club} onClose={close} />}
      {open === "trial" && <TrialDialog club={club} onClose={close} />}
      {open === "payment" && <PaymentDialog club={club} onClose={close} />}
      {open === "edit" && <EditDialog club={club} onClose={close} />}
    </>
  );
}

type DialogProps = { club: Club; onClose: () => void };
const closer = (onClose: () => void) => (o: boolean) => !o && onClose();

function GiveProDialog({ club, onClose }: DialogProps) {
  const now = useNow();
  const stillPro = clubAccess(club) === "PRO" && club.planExpiresAt;
  const base = stillPro ? new Date(club.planExpiresAt!) : new Date(now);
  const [months, setMonths] = React.useState<number | "date">(1);
  const [date, setDate] = React.useState(() => addMonths(base, 1).toISOString().slice(0, 10));
  const [note, setNote] = React.useState("");
  const until = months === "date" ? (date ? new Date(`${date}T23:59:00`) : null) : addMonths(base, months);
  const give = useAction((v: { expires: string; note: string }) => backend().setPlan(club.id, "pro", v.expires, v.note), {
    success: "Pro is on",
    invalidate: clubWide,
  });
  return (
    <FormSheet
      dialog
      open
      onOpenChange={closer(onClose)}
      title={stillPro ? "Extend Pro" : "Give Pro"}
      description={
        stillPro
          ? `${club.name} has Pro until ${format.date(club.planExpiresAt)}. Extra time is added after that.`
          : `${club.name} gets every Pro feature straight away. No payment is recorded; use “Record a payment” for money received.`
      }
      submitLabel={until ? `Pro until ${format.date(until.toISOString())}` : "Choose a date"}
      pending={give.isPending}
      onSubmit={() => {
        if (!until || until.getTime() < now) {
          toast.error("Pick a date in the future");
          return false;
        }
        return give.mutateAsync({ expires: until.toISOString(), note });
      }}
    >
      <Field label="For">
        <Segmented
          value={months}
          onChange={setMonths}
          options={[
            { value: 1, label: "1 month" },
            { value: 3, label: "3 months" },
            { value: 12, label: "1 year" },
            { value: "date", label: "Until…" },
          ]}
        />
      </Field>
      {months === "date" && (
        <Field label="Pro until">
          <Input type="date" required min={new Date(now + DAY).toISOString().slice(0, 10)} value={date} onChange={(e) => setDate(e.target.value)} />
        </Field>
      )}
      <Field label="Note" optional hint="Kept in billing history, e.g. “Gift for running the Ramzan cup”.">
        <Input value={note} onChange={(e) => setNote(e.target.value)} />
      </Field>
    </FormSheet>
  );
}

function TrialDialog({ club, onClose }: DialogProps) {
  const now = useNow();
  const [days, setDays] = React.useState(7);
  const run = useAction((d: number) => backend().extendTrial(club.id, d), { success: "Trial extended", invalidate: clubWide });
  const trialEnd = club.trialEndsAt ? new Date(club.trialEndsAt).getTime() : 0;
  const until = new Date(Math.max(trialEnd, now) + days * DAY).toISOString();
  return (
    <FormSheet
      dialog
      open
      onOpenChange={closer(onClose)}
      title={clubAccess(club) === "TRIAL" ? "Extend trial" : "Give a trial"}
      description={`${club.name} gets Pro features until ${format.date(until)}, then goes back to Free on its own.`}
      submitLabel={`Add ${days} days`}
      pending={run.isPending}
      onSubmit={() => run.mutateAsync(days)}
    >
      <Field label="Days">
        <Segmented value={days} onChange={setDays} options={[3, 7, 14, 30].map((d) => ({ value: d, label: `${d} days` }))} />
      </Field>
    </FormSheet>
  );
}

function PaymentDialog({ club, onClose }: DialogProps) {
  const [amount, setAmount] = React.useState(999);
  const [note, setNote] = React.useState("");
  const run = useAction((v: { amount: number; note: string }) => backend().recordPayment(club.id, v.amount, v.note), {
    success: "Payment recorded",
    invalidate: clubWide,
  });
  return (
    <FormSheet
      dialog
      open
      onOpenChange={closer(onClose)}
      title="Record a payment"
      description="For money received outside the app (cash, a transfer without a receipt). It counts in revenue. To turn Pro on, use Give Pro too."
      submitLabel="Record payment"
      pending={run.isPending}
      onSubmit={() => run.mutateAsync({ amount, note: note.trim() || "Recorded by admin" })}
    >
      <Row>
        <Field label="Amount (PKR)">
          <Input type="number" min={1} required value={amount} onChange={(e) => setAmount(Number(e.target.value))} />
        </Field>
        <Field label="Paid with" optional>
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Cash · Ahmed" />
        </Field>
      </Row>
    </FormSheet>
  );
}

function EditDialog({ club, onClose }: DialogProps) {
  const [name, setName] = React.useState(club.name);
  const [city, setCity] = React.useState(club.city);
  const run = useAction((v: { name: string; city: string }) => backend().updateClub(club.id, v), { success: "Club saved", invalidate: clubWide });
  return (
    <FormSheet dialog open onOpenChange={closer(onClose)} title="Edit club" pending={run.isPending} onSubmit={() => run.mutateAsync({ name, city })}>
      <Field label="Name">
        <Input required minLength={2} maxLength={80} value={name} onChange={(e) => setName(e.target.value)} />
      </Field>
      <Field label="City">
        <Input value={city} onChange={(e) => setCity(e.target.value)} />
      </Field>
    </FormSheet>
  );
}
