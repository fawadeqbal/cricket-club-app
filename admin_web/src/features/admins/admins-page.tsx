"use client";

import { ShieldCheck, Trash2, UserPlus } from "lucide-react";
import * as React from "react";

import { Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { FormSheet } from "@/components/common/form-sheet";
import { PageHeader } from "@/components/common/page";
import { DataTable, type Column } from "@/components/data-table/data-table";
import { Badge, type Tone } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Avatar } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input, NativeSelect } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useCan, useMe } from "@/lib/auth";
import { backend, keys, useTeam } from "@/lib/data/api";
import type { Admin, AdminRole } from "@/lib/data/types";

export const ROLE: Record<AdminRole, { label: string; tone: Tone; can: string }> = {
  owner: { label: "Owner", tone: "primary", can: "Everything, including plans, prices, payment accounts, website settings, admins and deleting clubs." },
  billing: { label: "Billing", tone: "money", can: "Payments, giving Pro, trials and voiding wrong money entries." },
  support: {
    label: "Support",
    tone: "trust",
    can: "Clubs, members, players, teams, matches, tournaments, streams, announcements, notes and suspending clubs.",
  },
};

export function AdminsPage() {
  const q = useTeam();
  const { data: me } = useMe();
  const can = useCan();
  const confirm = useConfirm();
  const [adding, setAdding] = React.useState(false);
  const remove = useAction((id: string) => backend().removeAdmin(id), { success: "Removed", invalidate: [keys.team, keys.audit] });

  const columns: Column<Admin>[] = [
    {
      id: "who",
      header: "Admin",
      className: "min-w-56",
      cell: (a) => (
        <span className="flex items-center gap-2.5">
          <Avatar name={a.name || a.email} size={32} />
          <span className="min-w-0">
            <span className="block truncate font-medium text-text">
              {a.name}
              {a.userId === me?.id && <span className="ml-1.5 text-xs font-normal text-muted">(you)</span>}
            </span>
            <span className="block truncate text-xs text-muted">{a.email}</span>
          </span>
        </span>
      ),
    },
    { id: "role", header: "Role", cell: (a) => <Badge tone={ROLE[a.role].tone}>{ROLE[a.role].label}</Badge> },
    {
      id: "seen",
      header: "Last signed in",
      className: "hidden md:table-cell",
      cell: (a) => (a.lastSignInAt ? <Time iso={a.lastSignInAt} className="text-text-2" /> : <span className="text-xs text-muted">Never</span>),
    },
    { id: "added", header: "Added", className: "hidden lg:table-cell", cell: (a) => <Time iso={a.createdAt} mode="date" className="text-text-2" /> },
    {
      id: "x",
      header: "",
      align: "right",
      cell: (a) =>
        can("admins") &&
        a.userId !== me?.id && (
          <Button
            size="xs"
            variant="danger-ghost"
            onClick={() =>
              void confirm({
                title: `Remove ${a.name}?`,
                description: "They're signed out of the admin panel and can't open it again. Their app account stays.",
                tone: "danger",
                confirmLabel: "Remove",
                action: () => remove.mutateAsync(a.userId),
              })
            }
          >
            <Trash2 /> Remove
          </Button>
        ),
    },
  ];

  return (
    <div className="space-y-5">
      <PageHeader
        title="Admins"
        description="People who can open this panel, and what each role may do. The database checks every action against the role."
        actions={
          can("admins") && (
            <Button size="sm" variant="primary" onClick={() => setAdding(true)}>
              <UserPlus /> Add admin
            </Button>
          )
        }
      />
      <div className="grid gap-5 xl:grid-cols-[1fr_340px]">
        <DataTable
          columns={columns}
          rows={q.data ?? []}
          getRowId={(a) => a.userId}
          loading={q.isLoading}
          error={q.error}
          onRetry={() => void q.refetch()}
          empty={{ icon: ShieldCheck, title: "No admins" }}
        />
        <Card className="self-start">
          <CardHeader title="Roles" />
          <CardBody className="space-y-3">
            {(Object.keys(ROLE) as AdminRole[]).map((r) => (
              <div key={r}>
                <Badge tone={ROLE[r].tone}>{ROLE[r].label}</Badge>
                <p className="mt-1 text-xs text-text-2">{ROLE[r].can}</p>
              </div>
            ))}
          </CardBody>
        </Card>
      </div>
      {adding && <AddAdmin onClose={() => setAdding(false)} />}
    </div>
  );
}

/** Mounted only while open, so it starts empty each time. */
function AddAdmin({ onClose }: { onClose: () => void }) {
  const [email, setEmail] = React.useState("");
  const [role, setRole] = React.useState<AdminRole>("support");
  const add = useAction((v: { email: string; role: AdminRole }) => backend().addAdmin(v.email, v.role), {
    success: "Admin added",
    invalidate: [keys.team, keys.audit],
  });
  return (
    <FormSheet
      dialog
      open
      onOpenChange={(o) => !o && onClose()}
      title="Add an admin"
      description="They sign in here with their e-mail and a code. They must have signed in to the app once."
      submitLabel="Add admin"
      pending={add.isPending}
      onSubmit={() => add.mutateAsync({ email: email.trim(), role })}
    >
      <Field label="E-mail">
        <Input type="email" required value={email} onChange={(e) => setEmail(e.target.value)} autoFocus />
      </Field>
      <Field label="Role" hint={ROLE[role].can}>
        <NativeSelect value={role} onChange={(e) => setRole(e.target.value as AdminRole)}>
          {(Object.keys(ROLE) as AdminRole[]).map((r) => (
            <option key={r} value={r}>
              {ROLE[r].label}
            </option>
          ))}
        </NativeSelect>
      </Field>
    </FormSheet>
  );
}
