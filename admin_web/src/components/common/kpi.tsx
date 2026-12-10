"use client";

import { ArrowDownRight, ArrowUpRight, Minus } from "lucide-react";
import * as React from "react";

import { Segmented, Skeleton } from "@/components/ui/controls";
import { format } from "@/lib/format";
import { cn } from "@/lib/utils";

export function DaysSwitch({ value, onChange, today = true }: { value: number; onChange: (d: number) => void; today?: boolean }) {
  return (
    <Segmented
      value={value}
      onChange={onChange}
      options={[
        ...(today ? [{ value: 1, label: "Today" }] : []),
        { value: 7, label: "7 days" },
        { value: 30, label: "30 days" },
        { value: 90, label: "90 days" },
      ]}
    />
  );
}

/** ▲ 12% / ▼ 30% against the window before. Green when the move is good; flat under 3%. */
export function Delta({ cur, prev, lowerIsBetter = false, label }: { cur: number; prev: number; lowerIsBetter?: boolean; label: string }) {
  if (!prev && !cur) return <span className="text-xs text-muted">no data {label}</span>;
  if (!prev) return <span className="text-xs text-muted">new — nothing {label}</span>;
  const c = (cur - prev) / prev;
  const flat = Math.abs(c) < 0.03;
  const good = flat ? null : c > 0 !== lowerIsBetter;
  const Icon = flat ? Minus : c > 0 ? ArrowUpRight : ArrowDownRight;
  return (
    <span className={cn("inline-flex items-center gap-0.5 text-xs font-medium", good === null ? "text-muted" : good ? "text-ok" : "text-bad")}>
      <Icon className="size-3.5" aria-hidden />
      {flat ? "same" : format.percent(Math.abs(c))} <span className="font-normal text-muted">vs {label}</span>
    </span>
  );
}

/** Up, flat or a little down = green; down 5–20% = amber; down more = red. */
export const trend = (cur: number, prev: number): "good" | "warn" | "bad" | null => {
  if (!prev) return null;
  const c = (cur - prev) / prev;
  return c >= -0.05 ? "good" : c >= -0.2 ? "warn" : "bad";
};

/** A health number: big value, ▲▼ vs before, a coloured edge (green / amber / red). */
export function KpiCard({
  label,
  value,
  sub,
  delta,
  status,
  loading,
  help,
}: {
  label: string;
  value: React.ReactNode;
  sub?: React.ReactNode;
  delta?: React.ReactNode;
  status?: "good" | "warn" | "bad" | null;
  loading?: boolean;
  help?: string;
}) {
  return (
    <div
      className={cn(
        "relative h-full overflow-hidden rounded-xl border border-line bg-surface p-4 shadow-card",
        status && "before:absolute before:inset-y-0 before:left-0 before:w-1",
        status === "good" && "before:bg-ok",
        status === "warn" && "before:bg-warn",
        status === "bad" && "before:bg-bad",
      )}
      title={help}
    >
      <p className="text-xs font-medium text-muted">{label}</p>
      {loading ? (
        <Skeleton className="mt-2 h-8 w-24" />
      ) : (
        <p className="mt-1 text-2xl leading-tight font-semibold tracking-tight break-words text-text tabular-nums sm:text-[28px]">{value}</p>
      )}
      {!loading && sub ? <p className="mt-0.5 line-clamp-2 text-xs text-text-2">{sub}</p> : null}
      {!loading && delta ? <p className="mt-1.5">{delta}</p> : null}
    </div>
  );
}
