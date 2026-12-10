"use client";

import { Megaphone, Plus, Trash2 } from "lucide-react";
import * as React from "react";

import { Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { FormSheet } from "@/components/common/form-sheet";
import { PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Segmented, Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input, Textarea } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useCan } from "@/lib/auth";
import type { AnnouncementInput } from "@/lib/data/backend";
import { backend, keys, useAnnouncements } from "@/lib/data/api";
import type { Announcement } from "@/lib/data/types";

const AUDIENCE: Record<Announcement["audience"], string> = { all: "All clubs", free: "Free clubs", pro: "Pro clubs" };

const columns: Column<Announcement>[] = [
  {
    id: "title",
    header: "Announcement",
    className: "min-w-64",
    cell: (a) => (
      <span>
        <span className="block font-medium text-text">{a.title}</span>
        <span className="line-clamp-1 text-xs text-muted">{a.body}</span>
      </span>
    ),
  },
  { id: "aud", header: "For", cell: (a) => <Badge tone={a.audience === "pro" ? "money" : "outline"}>{AUDIENCE[a.audience]}</Badge> },
  { id: "state", header: "Status", cell: (a) => <StatusBadge status={a.published ? "published" : "draft"} /> },
  { id: "at", header: "Written", cell: (a) => <Time iso={a.createdAt} className="text-text-2" /> },
];

export function AnnouncementsPage() {
  const q = useAnnouncements();
  const [edit, setEdit] = React.useState<Announcement | "new" | null>(null);
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Announcements"
        description="News shown on the app's home screen. Save as a draft, publish when ready, unpublish to take it down."
        actions={
          can("clubs") && (
            <Button size="sm" variant="primary" onClick={() => setEdit("new")}>
              <Plus /> New announcement
            </Button>
          )
        }
      />
      <DataTable
        columns={columns}
        rows={q.data ?? []}
        getRowId={(a) => a.id}
        loading={q.isLoading}
        error={q.error}
        onRetry={() => void q.refetch()}
        onRowClick={setEdit}
        empty={{ icon: Megaphone, title: "No announcements yet" }}
      />
      <AnnouncementSheet a={edit} onClose={() => setEdit(null)} />
    </div>
  );
}

function AnnouncementSheet({ a, onClose }: { a: Announcement | "new" | null; onClose: () => void }) {
  if (!a) return null;
  return <AnnouncementForm key={a === "new" ? "new" : a.id} a={a} onClose={onClose} />;
}

function AnnouncementForm({ a, onClose }: { a: Announcement | "new"; onClose: () => void }) {
  const existing = a !== "new" ? a : null;
  const [v, setV] = React.useState<AnnouncementInput>(() =>
    existing
      ? { id: existing.id, title: existing.title, body: existing.body, audience: existing.audience, published: existing.published }
      : { title: "", body: "", audience: "all", published: false },
  );
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.announcements, keys.audit];
  const save = useAction((x: AnnouncementInput) => backend().saveAnnouncement(x), { success: "Saved", invalidate: inv });
  const del = useAction((id: string) => backend().deleteAnnouncement(id), { success: "Deleted", invalidate: inv });
  const set = (p: Partial<AnnouncementInput>) => setV((cur) => ({ ...cur, ...p }));
  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? "Edit announcement" : "New announcement"}
      submitLabel={v.published ? "Save and publish" : "Save draft"}
      pending={save.isPending}
      readOnly={!can("clubs")}
      onSubmit={() => save.mutateAsync(v)}
      danger={
        existing && (
          <Button
            variant="danger-ghost"
            onClick={async () => {
              if (await confirm({ title: "Delete this announcement?", tone: "danger", confirmLabel: "Delete", action: () => del.mutateAsync(existing.id) }))
                onClose();
            }}
          >
            <Trash2 /> Delete
          </Button>
        )
      }
    >
      <Field label="Title">
        <Input required maxLength={80} value={v.title} onChange={(e) => set({ title: e.target.value })} />
      </Field>
      <Field label="Message" hint={`${v.body.length} / 400`}>
        <Textarea required rows={5} maxLength={400} value={v.body} onChange={(e) => set({ body: e.target.value })} />
      </Field>
      <Field label="Show to">
        <Segmented
          value={v.audience}
          onChange={(audience) => set({ audience })}
          options={Object.entries(AUDIENCE).map(([value, label]) => ({ value: value as Announcement["audience"], label }))}
        />
      </Field>
      <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
        <span>
          <span className="block text-sm font-medium text-text">Published</span>
          <span className="block text-xs text-muted">Off keeps it as a draft only admins see.</span>
        </span>
        <Switch checked={v.published} onCheckedChange={(published) => set({ published })} />
      </label>
      <div className="rounded-xl border border-line bg-surface-2 p-3">
        <p className="mb-2 text-xs text-muted">In the app</p>
        <div className="rounded-lg border border-primary/30 bg-primary-soft p-3">
          <p className="text-sm font-semibold text-text">{v.title || "Title"}</p>
          <p className="mt-0.5 text-sm text-text-2">{v.body || "Your message shows here."}</p>
        </div>
      </div>
    </FormSheet>
  );
}
