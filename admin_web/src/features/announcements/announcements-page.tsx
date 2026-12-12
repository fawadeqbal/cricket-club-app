"use client";

import { useQuery } from "@tanstack/react-query";
import { BellRing, Megaphone, Plus, Send, Tag, Trash2 } from "lucide-react";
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

const AUDIENCE: Record<Announcement["audience"], string> = {
  all: "All clubs",
  free: "Free",
  trial: "On trial",
  pro: "Pro",
};

const ACTION: Record<Announcement["action"], string> = {
  "": "No button",
  pro: "Get Pro",
  invite: "Invite clubs",
  url: "Web page",
};

const columns: Column<Announcement>[] = [
  {
    id: "title",
    header: "Announcement",
    className: "min-w-64",
    cell: (a) => (
      <span>
        <span className="flex items-center gap-2 font-medium text-text">
          {a.title}
          {a.kind === "offer" && (
            <Badge tone="money">
              <Tag className="size-3" /> Offer
            </Badge>
          )}
        </span>
        <span className="line-clamp-1 text-xs text-muted">{a.body}</span>
      </span>
    ),
  },
  {
    id: "aud",
    header: "For",
    cell: (a) => (
      <span className="flex flex-wrap items-center gap-1">
        <Badge tone={a.audience === "pro" ? "money" : a.audience === "trial" ? "info" : "outline"}>{AUDIENCE[a.audience]}</Badge>
        {a.ownersOnly && <Badge tone="neutral">Owners</Badge>}
      </span>
    ),
  },
  { id: "state", header: "Status", cell: (a) => <StatusBadge status={a.published ? "published" : "draft"} /> },
  {
    id: "sent",
    header: "Reached",
    cell: (a) =>
      a.sentCount == null ? (
        <span className="text-muted">-</span>
      ) : (
        <span className="tabular-nums text-text-2">{a.sentCount.toLocaleString()} people</span>
      ),
  },
  { id: "at", header: "Written", cell: (a) => <Time iso={a.createdAt} className="text-text-2" /> },
];

export function AnnouncementsPage() {
  const q = useAnnouncements();
  const [edit, setEdit] = React.useState<Announcement | "new" | null>(null);
  const can = useCan();
  return (
    <div>
      <PageHeader
        title="Announcements and offers"
        description="News and offers for the app. Publishing sends a push alert to everyone it is for, once each, and puts it in their inbox."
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

const blank: AnnouncementInput = {
  title: "",
  body: "",
  kind: "news",
  audience: "all",
  ownersOnly: false,
  action: "",
  url: "",
  promoCode: "",
  published: false,
};

function AnnouncementForm({ a, onClose }: { a: Announcement | "new"; onClose: () => void }) {
  const existing = a !== "new" ? a : null;
  const [v, setV] = React.useState<AnnouncementInput>(() =>
    existing
      ? {
          id: existing.id,
          title: existing.title,
          body: existing.body,
          kind: existing.kind,
          audience: existing.audience,
          ownersOnly: existing.ownersOnly,
          action: existing.action,
          url: existing.url,
          promoCode: existing.promoCode,
          published: existing.published,
        }
      : blank,
  );
  const confirm = useConfirm();
  const can = useCan();
  const inv = [keys.announcements, keys.audit];
  const save = useAction((x: AnnouncementInput) => backend().saveAnnouncement(x), {
    success: () => (v.published && !existing?.published ? "Published and sent" : "Saved"),
    invalidate: inv,
  });
  const del = useAction((id: string) => backend().deleteAnnouncement(id), { success: "Deleted", invalidate: inv });
  const test = useAction((x: AnnouncementInput) => backend().testAnnouncement(x), {
    success: "Sent to you only. Check your phone and the app's inbox.",
  });
  const reach = useQuery({
    queryKey: ["announcementReach", v.audience, v.ownersOnly],
    queryFn: () => backend().announcementReach(v.audience, v.ownersOnly),
    staleTime: 60_000,
  });
  const set = (p: Partial<AnnouncementInput>) => setV((cur) => ({ ...cur, ...p }));
  const sent = existing?.sentCount != null;
  const sending = v.published && !existing?.published;
  const urlBad = v.action === "url" && !/^https:\/\/\S+$/.test(v.url.trim());
  const people = reach.data == null ? "…" : reach.data.toLocaleString();

  return (
    <FormSheet
      open
      onOpenChange={(o) => !o && onClose()}
      title={existing ? "Edit announcement" : "New announcement"}
      description={sent ? `Reached ${existing!.sentCount!.toLocaleString()} people when it was published.` : undefined}
      submitLabel={sending ? `Publish and send to ${people}` : v.published ? "Save" : "Save draft"}
      pending={save.isPending}
      readOnly={!can("clubs")}
      onSubmit={async () => {
        if (urlBad) return false;
        if (sending) {
          const ok = await confirm({
            title: `Send this to ${people} people?`,
            description: "Each person gets a push alert once. Unpublishing later takes it out of the app but can't unsend alerts.",
            confirmLabel: "Publish and send",
            action: () => save.mutateAsync(v),
          });
          return ok ? undefined : false;
        }
        return save.mutateAsync(v);
      }}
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
      <Field label="Type">
        <Segmented
          value={v.kind}
          onChange={(kind) => set({ kind, action: kind === "offer" && v.action === "" ? "pro" : v.action })}
          options={[
            { value: "news", label: "News" },
            { value: "offer", label: "Offer" },
          ]}
        />
      </Field>
      <Field label="Title" hint={`${v.title.length} / 80`}>
        <Input
          required
          maxLength={80}
          value={v.title}
          placeholder={v.kind === "offer" ? "Eid offer: 20% off Pro" : "New: wagon wheel in scorecards"}
          onChange={(e) => set({ title: e.target.value })}
        />
      </Field>
      <Field label="Message" hint={`${v.body.length} / 400`}>
        <Textarea required rows={4} maxLength={400} value={v.body} onChange={(e) => set({ body: e.target.value })} />
      </Field>
      {v.kind === "offer" && (
        <Field label="Promo code" optional hint="Shown under the message. Make the code in Promo codes first.">
          <Input
            maxLength={24}
            pattern="[A-Za-z0-9_\-]*"
            value={v.promoCode}
            placeholder="EID20"
            className="font-mono uppercase"
            onChange={(e) => set({ promoCode: e.target.value.replace(/[^A-Za-z0-9_-]/g, "").toUpperCase() })}
          />
        </Field>
      )}
      <Field label="Button">
        <Segmented
          value={v.action}
          onChange={(action) => set({ action })}
          options={(Object.keys(ACTION) as Announcement["action"][]).map((value) => ({ value, label: ACTION[value] }))}
        />
      </Field>
      {v.action === "url" && (
        <Field label="Web page" error={urlBad && v.url ? "Use a full https:// link" : undefined}>
          <Input type="url" required value={v.url} placeholder="https://cricket.fawadiqbal.dev/" onChange={(e) => set({ url: e.target.value })} />
        </Field>
      )}
      <Field label="Send to" hint={`Reaches ${people} people with the app.`}>
        <Segmented
          value={v.audience}
          onChange={(audience) => set({ audience })}
          options={(Object.keys(AUDIENCE) as Announcement["audience"][]).map((value) => ({ value, label: AUDIENCE[value] }))}
        />
      </Field>
      <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
        <span>
          <span className="block text-sm font-medium text-text">Only owners, admins and treasurers</span>
          <span className="block text-xs text-muted">The people who pay. Off sends it to every member with the app.</span>
        </span>
        <Switch checked={v.ownersOnly} onCheckedChange={(ownersOnly) => set({ ownersOnly })} />
      </label>
      <label className="flex items-center justify-between gap-3 rounded-lg border border-line px-3 py-2.5">
        <span>
          <span className="block text-sm font-medium text-text">Published</span>
          <span className="block text-xs text-muted">
            {existing?.published ? "Live in the app. Off takes it down." : "On sends the push alert when you save. Off keeps a draft."}
          </span>
        </span>
        <Switch checked={v.published} onCheckedChange={(published) => set({ published })} />
      </label>

      <PhonePreview v={v} />
      {can("clubs") && (
        <div className="flex items-center justify-between gap-3 rounded-lg border border-dashed border-line px-3 py-2.5">
          <span className="text-xs text-muted">See it on your own phone first. Only you get it, marked [Test].</span>
          <Button
            size="sm"
            variant="secondary"
            disabled={!v.title.trim() || urlBad || test.isPending}
            onClick={() => test.mutate(v)}
          >
            <Send /> Send test to me
          </Button>
        </div>
      )}
    </FormSheet>
  );
}

/** The alert as it lands on an Android phone: app row, title, text, code and button. */
function PhonePreview({ v }: { v: AnnouncementInput }) {
  const button = v.kind === "offer" ? (v.action === "pro" ? "Get Pro" : v.action === "invite" ? "Invite clubs" : null) : null;
  return (
    <div className="rounded-xl border border-line bg-surface-2 p-3">
      <p className="mb-2 flex items-center gap-1.5 text-xs text-muted">
        <BellRing className="size-3.5" /> On the phone
      </p>
      <div className="rounded-[22px] bg-[#1f2523] p-2.5 shadow-card">
        <div className="rounded-2xl bg-[#2c3431] p-3 text-[#e8eeeb]">
          <div className="flex items-center gap-2 text-[11px] text-[#a9b6b0]">
            <span className="grid size-5 place-items-center rounded-full bg-[#0f5c46] text-[10px] font-bold text-white">C</span>
            <span>Cricket Club</span>
            <span>·</span>
            <span>now</span>
          </div>
          <p className="mt-1.5 text-sm font-semibold leading-snug text-white">{v.title || "Title"}</p>
          <p className="mt-0.5 whitespace-pre-line text-[13px] leading-snug text-[#c9d3ce]">
            {v.body || "Your message shows here."}
            {v.kind === "offer" && v.promoCode ? `\nCode: ${v.promoCode}` : ""}
          </p>
          {button && (
            <div className="mt-2.5 border-t border-white/10 pt-2">
              <span className="text-[13px] font-semibold text-[#7fd6b0]">{button}</span>
            </div>
          )}
        </div>
      </div>
      <p className="mt-2 text-xs text-muted">
        Tapping it opens{" "}
        {v.action === "pro" ? "Pro plans" : v.action === "invite" ? "Invite clubs" : v.action === "url" ? "the web page" : "the inbox"} in the app.
      </p>
    </div>
  );
}
