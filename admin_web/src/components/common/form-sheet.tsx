"use client";

import * as React from "react";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, SheetContent } from "@/components/ui/dialog";
import { Field } from "@/components/ui/field";
import { NativeSelect } from "@/components/ui/input";
import { useClubOptions } from "@/lib/data/api";

/**
 * A form in the right-hand sheet (or a centred dialog with `dialog`), with
 * Cancel / Save in the footer. `onSubmit` runs the write; the sheet closes
 * when it resolves and stays open (button stops spinning) when it throws
 * or returns false. With `readOnly` (a role that can look but not change)
 * the fields are disabled and the footer only offers Close. `after` goes
 * below the form, outside it (a section with its own buttons).
 */
export function FormSheet({
  open,
  onOpenChange,
  title,
  description,
  submitLabel = "Save",
  onSubmit,
  pending,
  dialog,
  children,
  danger,
  readOnly,
  after,
}: {
  open: boolean;
  onOpenChange: (o: boolean) => void;
  title: React.ReactNode;
  description?: React.ReactNode;
  submitLabel?: string;
  /** Return false to keep the form open (e.g. after showing a validation message). */
  onSubmit: () => Promise<unknown> | unknown;
  pending?: boolean;
  dialog?: boolean;
  danger?: React.ReactNode;
  readOnly?: boolean;
  after?: React.ReactNode;
  children: React.ReactNode;
}) {
  const id = React.useId();
  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (readOnly) return;
    try {
      if ((await onSubmit()) === false) return;
      onOpenChange(false);
    } catch {
      /* the global handler toasts the error; keep the form open */
    }
  };
  const footer = readOnly ? (
    <Button onClick={() => onOpenChange(false)}>Close</Button>
  ) : (
    <>
      {danger && <div className="mr-auto">{danger}</div>}
      <Button onClick={() => onOpenChange(false)}>Cancel</Button>
      <Button type="submit" form={id} variant="primary" loading={pending}>
        {submitLabel}
      </Button>
    </>
  );
  const body = (
    <>
      <form id={id} onSubmit={submit}>
        <fieldset disabled={readOnly} className="min-w-0 space-y-4">
          {children}
        </fieldset>
      </form>
      {after && <div className="mt-6">{after}</div>}
    </>
  );
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      {open &&
        (dialog ? (
          <DialogContent title={title} description={description} footer={footer}>
            {body}
          </DialogContent>
        ) : (
          <SheetContent title={title} description={description} footer={footer}>
            {body}
          </SheetContent>
        ))}
    </Dialog>
  );
}

/** "Which club?" for new rows. Locked once the row exists. */
export function ClubSelect({ value, onChange, disabled }: { value: string; onChange: (v: string) => void; disabled?: boolean }) {
  const options = useClubOptions();
  return (
    <Field label="Club">
      <NativeSelect required value={value} onChange={(e) => onChange(e.target.value)} disabled={disabled}>
        <option value="" disabled>
          Choose a club…
        </option>
        {options.map((o) => (
          <option key={o.value} value={o.value}>
            {o.label}
            {o.hint ? ` · ${o.hint}` : ""}
          </option>
        ))}
      </NativeSelect>
    </Field>
  );
}

/** Two fields side by side on wider sheets. */
export function Row({ children }: { children: React.ReactNode }) {
  return <div className="grid gap-4 sm:grid-cols-2">{children}</div>;
}
