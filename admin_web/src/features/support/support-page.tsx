"use client";

import { LifeBuoy, MessageSquare, Paperclip } from "lucide-react";
import { useRouter, useSearchParams } from "next/navigation";
import * as React from "react";

import { Time } from "@/components/common/bits";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { FilterBar, FilterSelect, ResetFilters, SearchInput } from "@/components/data-table/filters";
import { Avatar, Tabs, TabsList, TabsTrigger } from "@/components/ui/controls";
import { useUrlState } from "@/hooks/use-url-state";
import { useSupportTickets } from "@/lib/data/api";
import type { SupportTicket } from "@/lib/data/types";
import { CATEGORY_LABEL, filterTickets, needsReply, PRIORITY_LABEL, SUPPORT_TABS, tabCounts, TICKET_PRIORITIES } from "@/lib/support";
import { cn } from "@/lib/utils";

import { PriorityBadge, SourceBadge } from "./parts";

const columns: Column<SupportTicket>[] = [
  {
    id: "ticket",
    header: "Ticket",
    className: "min-w-80 max-w-[30rem]",
    cell: (t) => {
      const unread = t.adminUnread > 0;
      return (
        <span className="flex min-w-0 items-start gap-2.5 py-1.5">
          <span className={cn("mt-1.5 size-2 shrink-0 rounded-full", unread ? "bg-info" : "bg-transparent")} aria-label={unread ? "Unread" : undefined} />
          <span className="min-w-0">
            <span className="flex items-baseline gap-2">
              <span className="shrink-0 font-mono text-xs text-muted tabular">#{t.number}</span>
              <span className={cn("truncate text-sm text-text", unread ? "font-semibold" : "font-medium")}>{t.subject}</span>
            </span>
            <span className={cn("mt-0.5 line-clamp-1 text-xs", unread ? "text-text-2" : "text-muted")}>
              {t.lastFrom === "admin" && <span className="font-medium text-muted">You: </span>}
              {t.preview || (t.files ? "Sent a file" : "")}
            </span>
          </span>
        </span>
      );
    },
  },
  {
    id: "from",
    header: "From",
    className: "min-w-56",
    cell: (t) => (
      <span className="flex min-w-0 items-center gap-2.5">
        <Avatar name={t.name || t.email || "?"} size={30} />
        <span className="min-w-0">
          <span className="flex items-center gap-1.5">
            <span className="truncate text-sm font-medium text-text">{t.name || "No name"}</span>
            <SourceBadge source={t.source} className="h-5 px-1 text-[11px]" />
          </span>
          <span className="block truncate text-xs text-muted">{t.clubName || t.email || t.phone || "—"}</span>
        </span>
      </span>
    ),
  },
  {
    id: "category",
    header: "Topic",
    className: "hidden xl:table-cell",
    cell: (t) => <span className="text-xs whitespace-nowrap text-text-2">{CATEGORY_LABEL[t.category]}</span>,
  },
  { id: "priority", header: "Priority", cell: (t) => <PriorityBadge priority={t.priority} /> },
  { id: "status", header: "Status", cell: (t) => <StatusBadge status={t.status} /> },
  {
    id: "activity",
    header: "Last activity",
    align: "right",
    cell: (t) => (
      <span className="block text-right">
        <Time iso={t.lastMessageAt} className={cn("text-xs", t.adminUnread ? "font-medium text-text" : "text-text-2")} />
        <span className="mt-0.5 flex items-center justify-end gap-2 text-[11px] text-muted tabular">
          <span className="inline-flex items-center gap-0.5" title="Messages">
            <MessageSquare className="size-3" /> {t.messages}
          </span>
          {t.files > 0 && (
            <span className="inline-flex items-center gap-0.5" title="Files">
              <Paperclip className="size-3" /> {t.files}
            </span>
          )}
        </span>
      </span>
    ),
  },
];

const DEFAULTS = { tab: "reply", q: "", source: "", priority: "" };

/** Help and support: questions from the app and the website's Contact us form, answered here. */
export function SupportPage() {
  const router = useRouter();
  // The admins' phone alerts link to /support/?id=<ticket>: open that ticket.
  const openId = useSearchParams().get("id");
  React.useEffect(() => {
    if (openId) router.replace(`/support/ticket?id=${encodeURIComponent(openId)}`);
  }, [openId, router]);

  const [f, setF, reset] = useUrlState(DEFAULTS);
  const all = useSupportTickets();
  const rows = React.useMemo(() => filterTickets(all.data ?? [], f), [all.data, f]);
  const counts = React.useMemo(() => tabCounts(all.data ?? []), [all.data]);
  const toAnswer = (all.data ?? []).filter(needsReply).length;
  const filtered = !!(f.q || f.source || f.priority);

  return (
    <div>
      <PageHeader
        title="Support"
        description={
          <>
            Questions from the app (More → Help and support) and the website&apos;s Contact us form. Your answer reaches app users as an alert; website visitors
            read it on their private link.
            {toAnswer > 0 && <span className="ml-1 font-medium text-text">{toAnswer} waiting for an answer.</span>}
          </>
        }
      />
      <Tabs value={f.tab} onValueChange={(tab) => setF({ tab })}>
        <TabsList className="mb-4">
          {SUPPORT_TABS.map((t) => (
            <TabsTrigger key={t.value} value={t.value} count={all.data ? counts[t.value] : undefined}>
              {t.label}
            </TabsTrigger>
          ))}
        </TabsList>
      </Tabs>
      <DataTable
        columns={columns}
        rows={rows}
        getRowId={(t) => t.id}
        loading={all.isLoading}
        error={all.error}
        onRetry={() => void all.refetch()}
        onRowClick={(t) => router.push(`/support/ticket?id=${t.id}`)}
        rowClassName={(t) => (t.adminUnread > 0 ? "bg-info-soft/40" : t.status === "closed" ? "[&_td]:opacity-75" : undefined)}
        empty={{
          icon: LifeBuoy,
          title: filtered ? "No tickets match" : f.tab === "reply" ? "All caught up" : "No tickets here",
          description: filtered
            ? "Try another search or clear the filters."
            : f.tab === "reply"
              ? "New questions from the app and the website show up here."
              : undefined,
        }}
        toolbar={
          <FilterBar>
            <SearchInput value={f.q} onChange={(q) => setF({ q })} placeholder="#, subject, name, e-mail or club" className="sm:w-72" />
            <FilterSelect
              label="From"
              value={f.source}
              onChange={(source) => setF({ source })}
              options={[
                { value: "app", label: "App" },
                { value: "website", label: "Website" },
              ]}
            />
            <FilterSelect
              label="Priority"
              value={f.priority}
              onChange={(priority) => setF({ priority })}
              options={TICKET_PRIORITIES.map((p) => ({ value: p, label: PRIORITY_LABEL[p], count: (all.data ?? []).filter((t) => t.priority === p).length }))}
            />
            <ResetFilters show={filtered} onReset={() => (f.tab === DEFAULTS.tab ? reset() : setF({ q: "", source: "", priority: "" }))} />
          </FilterBar>
        }
      />
    </div>
  );
}
