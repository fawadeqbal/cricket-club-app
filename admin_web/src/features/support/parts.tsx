"use client";

import { ArrowDown, ArrowUp, Download, FileText, Flame, Globe, ImageIcon, Smartphone, Video } from "lucide-react";
import * as React from "react";

import { Badge } from "@/components/ui/badge";
import { Skeleton } from "@/components/ui/controls";
import { useSupportFileUrl } from "@/lib/data/api";
import type { SupportFile, TicketPriority, TicketSource } from "@/lib/data/types";
import { fileSize, isImage, PRIORITY_LABEL } from "@/lib/support";
import { cn } from "@/lib/utils";

/** Urgent and high stand out; normal and low stay quiet so the list doesn't shout. */
export function PriorityBadge({ priority, className }: { priority: TicketPriority; className?: string }) {
  if (priority === "urgent")
    return (
      <Badge tone="bad" className={className}>
        <Flame /> Urgent
      </Badge>
    );
  if (priority === "high")
    return (
      <Badge tone="warn" className={className}>
        <ArrowUp /> High
      </Badge>
    );
  return (
    <span className={cn("inline-flex items-center gap-1 text-xs text-muted [&_svg]:size-3", className)}>
      {priority === "low" && <ArrowDown />}
      {PRIORITY_LABEL[priority]}
    </span>
  );
}

export function SourceBadge({ source, className }: { source: TicketSource; className?: string }) {
  return source === "website" ? (
    <Badge tone="outline" className={className}>
      <Globe /> Website
    </Badge>
  ) : (
    <Badge tone="outline" className={className}>
      <Smartphone /> App
    </Badge>
  );
}

/** A file on a message: photos as thumbnails, everything else as a chip. Opens through a signed link. */
export function Attachment({ file, align = "start" }: { file: SupportFile; align?: "start" | "end" }) {
  const url = useSupportFileUrl(file.path);
  const image = isImage(file.type, file.name);
  if (image)
    return url.isLoading ? (
      <Skeleton className="size-36 rounded-xl" />
    ) : url.data ? (
      <a
        href={url.data}
        target="_blank"
        rel="noreferrer"
        title={`${file.name} · ${fileSize(file.size)}`}
        className="group/att relative block size-36 overflow-hidden rounded-xl border border-line bg-surface-2"
      >
        {/* eslint-disable-next-line @next/next/no-img-element -- signed link from storage */}
        <img src={url.data} alt={file.name} className="size-full object-cover object-top transition-transform group-hover/att:scale-[1.03]" />
        <span className="absolute inset-x-0 bottom-0 truncate bg-gradient-to-t from-black/70 to-transparent px-2 pt-4 pb-1.5 text-left text-[11px] font-medium text-white">
          {file.name}
        </span>
      </a>
    ) : (
      <FileChip file={file} broken align={align} />
    );
  return <FileChip file={file} href={url.data ?? undefined} align={align} />;
}

function FileChip({ file, href, broken, align }: { file: SupportFile; href?: string; broken?: boolean; align: "start" | "end" }) {
  const Icon = broken ? ImageIcon : file.type.startsWith("video/") ? Video : FileText;
  const pdf = file.type === "application/pdf" || /\.pdf$/i.test(file.name);
  const inner = (
    <>
      <span className={cn("flex size-9 shrink-0 items-center justify-center rounded-lg", pdf ? "bg-bad-soft text-bad" : "bg-surface-3 text-text-2")}>
        <Icon className="size-4" />
      </span>
      <span className="min-w-0 flex-1 text-left">
        <span className="block truncate text-sm font-medium text-text">{file.name}</span>
        <span className="block text-[11px] text-muted">
          {broken ? "Couldn't load this file" : [pdf ? "PDF" : file.type.split("/")[1]?.toUpperCase(), fileSize(file.size)].filter(Boolean).join(" · ")}
        </span>
      </span>
      {href && <Download className="size-4 shrink-0 text-muted" />}
    </>
  );
  const cls = cn(
    "flex w-80 max-w-full items-center gap-2.5 rounded-xl border border-line bg-surface p-2 pr-3 shadow-card",
    href && "transition-colors hover:border-line-strong hover:bg-surface-2",
    align === "end" && "ml-auto",
  );
  return href ? (
    <a href={href} target="_blank" rel="noreferrer" download={file.name} className={cls}>
      {inner}
    </a>
  ) : (
    <span className={cls}>{inner}</span>
  );
}

/** "Today", "Yesterday" or "Mon 7 Dec" for the line between days in a conversation. */
export function dayLabel(iso: string, now = Date.now()): string {
  const d = new Date(iso);
  const start = (t: number) => new Date(new Date(t).toDateString()).getTime();
  const days = Math.round((start(now) - start(d.getTime())) / 86_400_000);
  if (days === 0) return "Today";
  if (days === 1) return "Yesterday";
  return d.toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "short", ...(days > 300 ? { year: "numeric" } : {}) });
}

export const timeOfDay = (iso: string) => new Date(iso).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });

/** Keeps a scroll box at the bottom when new messages arrive, unless the reader scrolled up. */
export function useStickToBottom(dep: unknown) {
  const ref = React.useRef<HTMLDivElement>(null);
  const pinned = React.useRef(true);
  React.useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const onScroll = () => {
      pinned.current = el.scrollHeight - el.scrollTop - el.clientHeight < 80;
    };
    // The box shrinks as the reply grows: stay at the bottom if we were there.
    const ro = new ResizeObserver(() => {
      if (pinned.current) el.scrollTop = el.scrollHeight;
    });
    ro.observe(el);
    el.addEventListener("scroll", onScroll, { passive: true });
    return () => {
      ro.disconnect();
      el.removeEventListener("scroll", onScroll);
    };
  }, []);
  React.useLayoutEffect(() => {
    const el = ref.current;
    if (el && pinned.current) el.scrollTop = el.scrollHeight;
  }, [dep]);
  return ref;
}
