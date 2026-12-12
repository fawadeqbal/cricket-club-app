"use client";

import { useQueryClient } from "@tanstack/react-query";
import {
  CheckCircle2,
  CircleDot,
  Clock,
  ExternalLink,
  Hourglass,
  Lock,
  Mail,
  MessageCircle,
  MoreHorizontal,
  Paperclip,
  Phone,
  PlayCircle,
  RotateCcw,
  Send,
  UserRound,
  X,
  XCircle,
  type LucideIcon,
} from "lucide-react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import * as React from "react";
import { toast } from "sonner";

import { ClubCell, CopyButton, IdChip, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { ErrorState, PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Avatar, Kbd, Skeleton } from "@/components/ui/controls";
import { NativeSelect } from "@/components/ui/input";
import { Menu, MenuContent, MenuItem, MenuTrigger } from "@/components/ui/menu";
import { useAction } from "@/hooks/use-action";
import { backend, keys, useSupportThread } from "@/lib/data/api";
import type { SupportMessage, SupportThread, TicketPriority, TicketStatus } from "@/lib/data/types";
import { format } from "@/lib/format";
import { whatsappLink } from "@/lib/phone";
import {
  afterReply,
  CATEGORY_LABEL,
  eventText,
  fileProblem,
  fileSize,
  FILE_ACCEPT,
  isImage,
  mainMoves,
  MAX_FILES,
  MOVES,
  moveLabel,
  PRIORITY_LABEL,
  STATUS_LABEL,
  TICKET_PRIORITIES,
} from "@/lib/support";
import { cn } from "@/lib/utils";

import { Attachment, dayLabel, PriorityBadge, SourceBadge, timeOfDay, useStickToBottom } from "./parts";

/** What a change touches besides the ticket itself: the list, the sidebar badge, the audit log. */
const touched = [keys.support, keys.dashboard, keys.audit];

export function TicketPage() {
  const id = useSearchParams().get("id") ?? "";
  const q = useSupportThread(id);
  const qc = useQueryClient();
  // Opening a ticket marks it read: refresh the list and the sidebar badge once.
  const seen = React.useRef("");
  React.useEffect(() => {
    if (q.data && seen.current !== id) {
      seen.current = id;
      void qc.invalidateQueries({ queryKey: keys.support });
      void qc.invalidateQueries({ queryKey: keys.dashboard });
    }
  }, [q.data, id, qc]);

  if (!id) return <ErrorState error={{ message: "No ticket picked. Open one from Support." }} />;
  if (q.error && !q.data) return <ErrorState error={q.error} onRetry={() => void q.refetch()} />;
  if (!q.data)
    return (
      <div className="space-y-4">
        <Skeleton className="h-16 w-2/3" />
        <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_320px]">
          <Skeleton className="h-[32rem]" />
          <Skeleton className="h-80" />
        </div>
      </div>
    );
  return <TicketView t={q.data} />;
}

const MOVE_ICON: Record<TicketStatus, LucideIcon> = {
  open: RotateCcw,
  in_progress: PlayCircle,
  waiting_on_user: Hourglass,
  resolved: CheckCircle2,
  closed: XCircle,
};
const MOVE_DONE: Record<TicketStatus, string> = {
  open: "Ticket is open",
  in_progress: "Marked in progress",
  waiting_on_user: "Marked waiting on user",
  resolved: "Ticket resolved",
  closed: "Ticket closed",
};

/** Writes the thread the server sent back straight into the page, then refreshes the rest. */
function useTicketWrite<I>(t: SupportThread, fn: (input: I) => Promise<SupportThread>, success: (r: SupportThread, input: I) => string) {
  const qc = useQueryClient();
  return useAction(fn, {
    invalidate: touched,
    onSuccess: (r, input) => {
      qc.setQueryData(keys.supportThread(t.id), r);
      toast.success(success(r, input));
    },
  });
}

function TicketView({ t }: { t: SupportThread }) {
  React.useEffect(() => {
    document.title = `#${t.number} ${t.subject} · Cricket Admin`;
  }, [t.number, t.subject]);

  return (
    <div>
      <PageHeader
        back={{ href: "/support", label: "Support" }}
        title={
          <span className="flex items-baseline gap-2.5">
            <span className="shrink-0 font-mono text-lg font-medium text-muted tabular">#{t.number}</span>
            <span className="min-w-0">{t.subject}</span>
          </span>
        }
        actions={<StatusActions t={t} />}
      >
        <div className="mt-2.5 flex flex-wrap items-center gap-1.5 text-xs text-muted">
          <StatusBadge status={t.status} />
          <PriorityBadge priority={t.priority} className={t.priority === "normal" || t.priority === "low" ? "px-1" : undefined} />
          <SourceBadge source={t.source} />
          <span className="px-1">·</span>
          <span>{CATEGORY_LABEL[t.category]}</span>
          <span className="px-1">·</span>
          <span>
            opened <Time iso={t.createdAt} /> by {t.name || "someone"}
          </span>
        </div>
      </PageHeader>

      <div className="grid items-start gap-5 xl:grid-cols-[minmax(0,1fr)_320px]">
        <Card className="flex h-[calc(100dvh-13.5rem)] min-h-[34rem] flex-col overflow-hidden">
          <Conversation t={t} />
          {t.status === "closed" ? <ClosedBar t={t} /> : <Composer key={t.id} t={t} />}
        </Card>
        <aside className="space-y-5">
          <Requester t={t} />
          <Details t={t} />
        </aside>
      </div>
    </div>
  );
}

// ------------------------------------------------------------- status
function StatusActions({ t }: { t: SupportThread }) {
  const confirm = useConfirm();
  const set = useTicketWrite(
    t,
    (to: TicketStatus) => backend().supportSet(t.id, { status: to }),
    (_r, to) => MOVE_DONE[to],
  );
  const main = mainMoves(t.status);
  const more = MOVES[t.status].filter((m) => !main.includes(m));

  const run = async (to: TicketStatus) => {
    if (to === "closed")
      await confirm({
        title: `Close ticket #${t.number}?`,
        description:
          t.source === "app"
            ? `${t.name || "They"} can't reply to a closed ticket; they'd open a new one. You can reopen it later.`
            : "The visitor can't reply to a closed ticket; they'd send a new message. You can reopen it later.",
        confirmLabel: "Close ticket",
        action: () => set.mutateAsync(to),
      });
    else set.mutate(to);
  };

  return (
    <>
      {main.map((to) => {
        const Icon = MOVE_ICON[to];
        return (
          <Button
            key={to}
            size="sm"
            variant={to === "resolved" || (to === "open" && t.status === "closed") ? "primary" : "secondary"}
            loading={set.isPending && set.variables === to}
            disabled={set.isPending}
            onClick={() => void run(to)}
          >
            <Icon /> {moveLabel(t.status, to)}
          </Button>
        );
      })}
      {more.length > 0 && (
        <Menu>
          <MenuTrigger asChild>
            <Button size="icon-sm" aria-label="More status actions" disabled={set.isPending}>
              <MoreHorizontal />
            </Button>
          </MenuTrigger>
          <MenuContent>
            {more.map((to) => {
              const Icon = MOVE_ICON[to];
              return (
                <MenuItem key={to} icon={<Icon />} tone={to === "closed" ? "danger" : undefined} onSelect={() => void run(to)}>
                  {to === "waiting_on_user" ? "Mark waiting on user" : moveLabel(t.status, to)}
                </MenuItem>
              );
            })}
          </MenuContent>
        </Menu>
      )}
    </>
  );
}

// ------------------------------------------------------- conversation
function Conversation({ t }: { t: SupportThread }) {
  const ref = useStickToBottom(t.messages.length);
  const days = t.messages.map((m) => dayLabel(m.at));
  return (
    <div ref={ref} className="min-h-0 flex-1 overflow-y-auto px-5 py-5" role="log" aria-label="Conversation">
      <div className="mx-auto max-w-3xl space-y-4">
        {t.messages.map((m, i) => {
          const day = days[i];
          const divider = i === 0 || day !== days[i - 1];
          return (
            <React.Fragment key={m.id}>
              {divider && (
                <div className="flex justify-center pt-1">
                  <span className="rounded-full border border-line bg-surface px-2.5 py-0.5 text-[11px] font-medium text-muted">{day}</span>
                </div>
              )}
              {m.kind === "event" ? <EventLine m={m} /> : <Bubble m={m} t={t} />}
            </React.Fragment>
          );
        })}
      </div>
    </div>
  );
}

function EventLine({ m }: { m: SupportMessage }) {
  const Icon = MOVE_ICON[m.body as TicketStatus] ?? CircleDot;
  return (
    <div className="flex items-center gap-3 text-xs text-muted" role="note">
      <span className="h-px flex-1 bg-line" />
      <span className="inline-flex items-center gap-1.5">
        <Icon className="size-3.5" />
        {eventText(m.body, m.fromAdmin, m.author)}
        <span aria-hidden>·</span>
        <time dateTime={m.at} title={format.dateTime(m.at)}>
          {timeOfDay(m.at)}
        </time>
      </span>
      <span className="h-px flex-1 bg-line" />
    </div>
  );
}

function Bubble({ m, t }: { m: SupportMessage; t: SupportThread }) {
  const mine = m.fromAdmin;
  return (
    <div className={cn("flex items-start gap-2.5", mine && "flex-row-reverse")}>
      {mine ? (
        <span
          className="flex size-8 shrink-0 items-center justify-center rounded-full bg-primary-solid text-[11px] font-semibold text-primary-fg"
          title={m.author}
        >
          {format.initials(m.author)}
        </span>
      ) : (
        <Avatar name={m.author || t.name || "?"} size={32} />
      )}
      <div className={cn("flex min-w-0 max-w-[min(36rem,80%)] flex-col gap-1.5", mine ? "items-end" : "items-start")}>
        <p className="text-xs text-muted">
          <span className="font-medium text-text-2">{m.author}</span>
          {mine && <span> · Support</span>}
          <span> · </span>
          <time dateTime={m.at} title={format.dateTime(m.at)}>
            {timeOfDay(m.at)}
          </time>
        </p>
        {m.body && (
          <div
            className={cn(
              "rounded-2xl px-3.5 py-2.5 text-sm leading-relaxed break-words whitespace-pre-wrap",
              mine ? "rounded-tr-md bg-primary-soft text-text ring-1 ring-primary/15" : "rounded-tl-md border border-line bg-surface-2 text-text",
            )}
          >
            {m.body}
          </div>
        )}
        {m.files.length > 0 && (
          <div className={cn("flex flex-wrap gap-2", mine && "justify-end")}>
            {m.files.map((f) => (
              <Attachment key={f.path} file={f} align={mine ? "end" : "start"} />
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

// ----------------------------------------------------------- composer
interface Pending {
  key: string;
  file: File;
  preview: string | null;
}

function Composer({ t }: { t: SupportThread }) {
  const [body, setBody] = React.useState("");
  const [files, setFiles] = React.useState<Pending[]>([]);
  const input = React.useRef<HTMLInputElement>(null);
  // Let go of the photo previews when the page closes.
  const previews = React.useRef(files);
  React.useEffect(() => {
    previews.current = files;
  }, [files]);
  React.useEffect(() => () => previews.current.forEach((f) => f.preview && URL.revokeObjectURL(f.preview)), []);

  const send = useTicketWrite(
    t,
    async (v: { status: TicketStatus | null }) => {
      const uploaded = await Promise.all(files.map((f) => backend().supportUpload(t.fileKey, f.file)));
      return backend().supportReply(t.id, body.trim(), uploaded, v.status);
    },
    (_r, v) => (v.status === "resolved" ? "Reply sent · ticket resolved" : "Reply sent"),
  );

  const add = (list: FileList | null) => {
    if (!list) return;
    const next: Pending[] = [];
    for (const file of Array.from(list)) {
      const problem = fileProblem(file);
      if (problem) {
        toast.error(problem);
        continue;
      }
      if (files.length + next.length >= MAX_FILES) {
        toast.error(`Up to ${MAX_FILES} files in one reply`);
        break;
      }
      next.push({ key: `${file.name}-${file.size}-${Math.random()}`, file, preview: isImage(file.type, file.name) ? URL.createObjectURL(file) : null });
    }
    setFiles((fs) => [...fs, ...next]);
    if (input.current) input.current.value = "";
  };
  const remove = (key: string) =>
    setFiles((fs) => {
      const f = fs.find((x) => x.key === key);
      if (f?.preview) URL.revokeObjectURL(f.preview);
      return fs.filter((x) => x.key !== key);
    });

  const ready = (body.trim() || files.length) && !send.isPending;
  const go = (status: TicketStatus | null) =>
    ready &&
    send.mutate(
      { status },
      {
        onSuccess: () => {
          setBody("");
          setFiles((fs) => {
            fs.forEach((f) => f.preview && URL.revokeObjectURL(f.preview));
            return [];
          });
        },
      },
    );
  const after = afterReply(t.status);
  const canResolve = MOVES[t.status].includes("resolved");
  const who = t.name?.split(" ")[0] || "They";

  return (
    <div className="border-t border-line bg-surface-2/40 p-3">
      <div
        className="rounded-xl border border-line bg-surface shadow-card transition-colors focus-within:border-primary focus-within:ring-3 focus-within:ring-ring"
        onDragOver={(e) => e.preventDefault()}
        onDrop={(e) => {
          e.preventDefault();
          add(e.dataTransfer.files);
        }}
      >
        <textarea
          value={body}
          onChange={(e) => setBody(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) {
              e.preventDefault();
              go(null);
            }
          }}
          onPaste={(e) => e.clipboardData.files.length && add(e.clipboardData.files)}
          maxLength={5000}
          rows={3}
          placeholder={`Reply to ${t.name || "them"}…`}
          aria-label="Reply"
          className="block max-h-56 min-h-20 w-full resize-y bg-transparent px-3.5 pt-3 pb-2 text-sm leading-relaxed text-text outline-none placeholder:text-muted"
        />
        {files.length > 0 && (
          <ul className="flex flex-wrap gap-2 px-3 pb-2" aria-label="Files to send">
            {files.map((f) => (
              <li key={f.key} className="flex max-w-56 items-center gap-2 rounded-lg border border-line bg-surface-2 py-1 pr-1 pl-1">
                {f.preview ? (
                  // eslint-disable-next-line @next/next/no-img-element -- local preview of a file about to be sent
                  <img src={f.preview} alt="" className="size-8 rounded-md object-cover" />
                ) : (
                  <span className="flex size-8 items-center justify-center rounded-md bg-surface-3 text-muted">
                    <Paperclip className="size-3.5" />
                  </span>
                )}
                <span className="min-w-0">
                  <span className="block truncate text-xs font-medium text-text">{f.file.name}</span>
                  <span className="block text-[11px] text-muted">{fileSize(f.file.size)}</span>
                </span>
                <button
                  type="button"
                  onClick={() => remove(f.key)}
                  className="rounded p-1 text-muted hover:bg-surface-3 hover:text-text"
                  aria-label={`Remove ${f.file.name}`}
                  disabled={send.isPending}
                >
                  <X className="size-3.5" />
                </button>
              </li>
            ))}
          </ul>
        )}
        <div className="flex flex-wrap items-center gap-2 border-t border-line px-2 py-2">
          <input ref={input} type="file" multiple accept={FILE_ACCEPT} className="hidden" onChange={(e) => add(e.target.files)} aria-label="Attach files" />
          <Button size="sm" variant="ghost" onClick={() => input.current?.click()} disabled={send.isPending || files.length >= MAX_FILES}>
            <Paperclip /> Attach
          </Button>
          <p className="hidden min-w-0 flex-1 truncate text-xs text-muted md:block">
            {after !== t.status ? (
              <>
                Moves to <span className="font-medium text-text-2">{STATUS_LABEL[after]}</span> ·{" "}
              </>
            ) : null}
            {t.source === "app" ? `${who} gets an alert in the app` : `${who} reads it on their private link`}
          </p>
          <div className="ml-auto flex items-center gap-2">
            <span className="hidden text-[11px] text-muted lg:inline-flex lg:items-center lg:gap-1">
              <Kbd>Ctrl</Kbd>
              <Kbd>Enter</Kbd>
            </span>
            {canResolve && (
              <Button size="sm" onClick={() => go("resolved")} disabled={!ready} loading={send.isPending && send.variables?.status === "resolved"}>
                <CheckCircle2 /> Send and resolve
              </Button>
            )}
            <Button size="sm" variant="primary" onClick={() => go(null)} disabled={!ready} loading={send.isPending && send.variables?.status === null}>
              <Send /> Send
            </Button>
          </div>
        </div>
      </div>
    </div>
  );
}

function ClosedBar({ t }: { t: SupportThread }) {
  const reopen = useTicketWrite(
    t,
    () => backend().supportSet(t.id, { status: "open" }),
    () => "Ticket reopened",
  );
  return (
    <div className="flex flex-wrap items-center gap-3 border-t border-line bg-surface-2/60 px-5 py-4">
      <span className="flex size-9 items-center justify-center rounded-full bg-surface-3 text-muted">
        <Lock className="size-4" />
      </span>
      <div className="min-w-0 flex-1">
        <p className="text-sm font-medium text-text">This ticket is closed</p>
        <p className="text-xs text-muted">
          Closed <Time iso={t.closedAt} />. Reopen it to reply.
        </p>
      </div>
      <Button size="sm" variant="primary" onClick={() => reopen.mutate()} loading={reopen.isPending}>
        <RotateCcw /> Reopen to reply
      </Button>
    </div>
  );
}

// --------------------------------------------------------- side panel
function Row({ icon: Icon, children, label }: { icon: LucideIcon; children: React.ReactNode; label: string }) {
  return (
    <div className="flex min-w-0 items-center gap-2.5 text-sm">
      <Icon className="size-4 shrink-0 text-muted" aria-label={label} />
      <div className="flex min-w-0 flex-1 items-center gap-1">{children}</div>
    </div>
  );
}

function Requester({ t }: { t: SupportThread }) {
  const wa = whatsappLink(
    t.phone,
    `Assalam o alaikum ${t.name.split(" ")[0] || ""}, this is Cricket Club Manager support about ticket #${t.number}.`.replace("  ", " "),
  );
  return (
    <Card>
      <CardHeader title="Requester" />
      <CardBody className="space-y-3">
        <div className="flex items-center gap-3">
          <Avatar name={t.name || t.email || "?"} size={40} />
          <div className="min-w-0">
            <p className="truncate text-sm font-semibold text-text">{t.name || "No name"}</p>
            <p className="text-xs text-muted">{t.source === "app" ? "Wrote from the app" : "Wrote from the website's Contact us form"}</p>
          </div>
        </div>
        <div className="space-y-2 border-t border-line pt-3">
          {t.email ? (
            <Row icon={Mail} label="E-mail">
              <a
                href={`mailto:${t.email}?subject=${encodeURIComponent(`Ticket #${t.number}: ${t.subject}`)}`}
                className="truncate text-text hover:text-primary hover:underline"
              >
                {t.email}
              </a>
              <CopyButton value={t.email} label="E-mail copied" title="Copy e-mail" />
            </Row>
          ) : null}
          {t.phone ? (
            <Row icon={Phone} label="Phone">
              <a href={`tel:${t.phone.replace(/\s+/g, "")}`} className="truncate text-text hover:text-primary hover:underline">
                {t.phone}
              </a>
              {wa && (
                <a
                  href={wa}
                  target="_blank"
                  rel="noreferrer"
                  className="ml-auto inline-flex items-center gap-1 rounded-md px-1.5 py-1 text-xs font-medium text-primary hover:bg-primary-soft"
                >
                  <MessageCircle className="size-3.5" /> WhatsApp
                </a>
              )}
            </Row>
          ) : null}
          {t.userId && (
            <Row icon={UserRound} label="Account">
              <Link href={`/users?user=${t.userId}`} className="inline-flex items-center gap-1 text-text hover:text-primary hover:underline">
                Open their account <ExternalLink className="size-3" />
              </Link>
            </Row>
          )}
          {!t.email && !t.phone && !t.userId && <p className="text-xs text-muted">No contact details.</p>}
        </div>
        {t.clubId && (
          <div className="border-t border-line pt-3">
            <p className="mb-2 text-xs text-muted">Club</p>
            <ClubCell club={{ id: t.clubId, name: t.clubName || "Club" }} sub="Open the club" />
          </div>
        )}
        {t.source === "website" && (
          <p className="rounded-lg bg-surface-2 px-3 py-2 text-xs text-muted">
            Website visitors have no account. They aren&apos;t alerted: they see your reply when they open their private link again.
          </p>
        )}
      </CardBody>
    </Card>
  );
}

function Details({ t }: { t: SupportThread }) {
  const prio = useTicketWrite(
    t,
    (p: TicketPriority) => backend().supportSet(t.id, { priority: p }),
    (_r, p) => `Priority: ${PRIORITY_LABEL[p]}`,
  );
  const said = t.messages.filter((m) => m.kind === "message");
  const files = t.messages.reduce((n, m) => n + m.files.length, 0);
  const items: { label: string; value: React.ReactNode; hidden?: boolean }[] = [
    { label: "Status", value: <StatusBadge status={t.status} /> },
    { label: "Topic", value: CATEGORY_LABEL[t.category] },
    { label: "Messages", value: `${said.length}${files ? ` · ${format.count(files, "file")}` : ""}` },
    { label: "Opened", value: <Time iso={t.createdAt} mode="dateTime" /> },
    { label: "Last message", value: <Time iso={t.lastMessageAt} /> },
    { label: "Resolved", value: <Time iso={t.resolvedAt} />, hidden: !t.resolvedAt },
    { label: "Closed", value: <Time iso={t.closedAt} />, hidden: !t.closedAt },
    { label: "Ticket id", value: <IdChip id={t.id} label="Ticket id" className="max-w-40" /> },
  ];
  return (
    <Card>
      <CardHeader title="Ticket" />
      <CardBody className="space-y-4">
        <label className="block">
          <span className="mb-1 block text-xs text-muted">Priority</span>
          <NativeSelect
            value={t.priority}
            onChange={(e) => prio.mutate(e.target.value as TicketPriority)}
            disabled={prio.isPending}
            aria-label="Priority"
            className="h-8"
          >
            {TICKET_PRIORITIES.map((p) => (
              <option key={p} value={p}>
                {PRIORITY_LABEL[p]}
              </option>
            ))}
          </NativeSelect>
        </label>
        <dl className="grid grid-cols-[auto_minmax(0,1fr)] items-center gap-x-4 gap-y-2.5 text-sm">
          {items
            .filter((i) => !i.hidden)
            .map((i) => (
              <React.Fragment key={i.label}>
                <dt className="text-xs text-muted">{i.label}</dt>
                <dd className="min-w-0 truncate text-right text-text-2">{i.value}</dd>
              </React.Fragment>
            ))}
        </dl>
        <p className="flex items-start gap-1.5 border-t border-line pt-3 text-[11px] leading-relaxed text-muted">
          <Clock className="mt-0.5 size-3 shrink-0" />
          Resolved tickets close by themselves after 7 days, and tickets waiting on the person after 14.
        </p>
      </CardBody>
    </Card>
  );
}
