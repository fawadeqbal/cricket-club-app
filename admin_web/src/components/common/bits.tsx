"use client";

import { Check, Copy } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Tooltip } from "@/components/ui/controls";
import { format } from "@/lib/format";
import { cn } from "@/lib/utils";

/** Relative time with the exact time on hover. */
export function Time({ iso, mode = "ago", className }: { iso: string | null | undefined; mode?: "ago" | "date" | "dateTime"; className?: string }) {
  if (!iso) return <span className={cn("text-muted", className)}>—</span>;
  const text = mode === "ago" ? format.relative(iso) : mode === "date" ? format.date(iso) : format.dateTime(iso);
  return (
    <Tooltip content={format.dateTime(iso)}>
      <time dateTime={iso} className={cn("whitespace-nowrap", className)}>
        {text}
      </time>
    </Tooltip>
  );
}

/** Monospace id that copies on click. */
export function IdChip({ id, label, className }: { id: string; label?: string; className?: string }) {
  const [done, setDone] = React.useState(false);
  return (
    <button
      type="button"
      onClick={(e) => {
        e.stopPropagation();
        void navigator.clipboard?.writeText(id);
        setDone(true);
        toast.success(`${label ?? "ID"} copied`);
        setTimeout(() => setDone(false), 1200);
      }}
      className={cn(
        "inline-flex max-w-full items-center gap-1 rounded-md bg-surface-2 px-1.5 py-0.5 font-mono text-[11px] text-text-2 hover:bg-surface-3",
        className,
      )}
      title="Copy"
    >
      <span className="truncate">{id}</span>
      {done ? <Check className="size-3 text-ok" /> : <Copy className="size-3 text-muted" />}
    </button>
  );
}

/** Small "copy" button for a value that isn't an id (URLs, env lines). */
export function CopyButton({
  value,
  label = "Copied",
  title = "Copy",
  className,
  children,
}: {
  value: string;
  label?: string;
  title?: string;
  className?: string;
  children?: React.ReactNode;
}) {
  const [done, setDone] = React.useState(false);
  return (
    <button
      type="button"
      onClick={(e) => {
        e.stopPropagation();
        void navigator.clipboard?.writeText(value);
        setDone(true);
        toast.success(label);
        setTimeout(() => setDone(false), 1200);
      }}
      className={cn(
        "inline-flex shrink-0 items-center gap-1 rounded-md px-1.5 py-1 text-xs font-medium text-muted hover:bg-surface-2 hover:text-text",
        className,
      )}
      title={title}
      aria-label={title}
    >
      {done ? <Check className="size-3.5 text-ok" /> : <Copy className="size-3.5" />}
      {children}
    </button>
  );
}

/** Pretty-printed JSON in a scrollable block (payloads, provider responses). */
export function JsonBlock({ value, className }: { value: unknown; className?: string }) {
  if (value === null || value === undefined) return <p className="text-sm text-muted">—</p>;
  const text = typeof value === "string" ? value : JSON.stringify(value, null, 2);
  return (
    <pre
      className={cn(
        "max-h-80 overflow-auto rounded-lg border border-line bg-surface-2 p-3 font-mono text-[11px] leading-relaxed whitespace-pre-wrap break-all text-text-2",
        className,
      )}
    >
      {text}
    </pre>
  );
}

export function YesNo({ value, yes = "Yes", no = "No" }: { value: boolean; yes?: string; no?: string }) {
  return value ? <Badge tone="ok">{yes}</Badge> : <Badge>{no}</Badge>;
}

/** Club initials tile + name (+ city/owner line), linking to the club. */
export function ClubCell({ club, sub, link = true }: { club: { id: string; name: string }; sub?: React.ReactNode; link?: boolean }) {
  const inner = (
    <span className="flex min-w-0 items-center gap-2.5">
      <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-primary-soft text-xs font-semibold text-primary">
        {format.initials(club.name)}
      </span>
      <span className="min-w-0">
        <span className="block truncate text-sm font-medium text-text">{club.name}</span>
        {sub && <span className="block truncate text-xs text-muted">{sub}</span>}
      </span>
    </span>
  );
  return link ? (
    <Link href={`/club?id=${club.id}`} className="min-w-0 rounded-md hover:[&_span.text-sm]:text-primary" onClick={(e) => e.stopPropagation()}>
      {inner}
    </Link>
  ) : (
    inner
  );
}

/** Rupees: "PKR 9,999". */
export function Rupees({ value, className }: { value: number | null | undefined; className?: string }) {
  return <span className={cn("tabular", className)}>{format.pkr(value)}</span>;
}
