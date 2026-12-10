"use client";

import { Ban, CalendarPlus, Crown, MoreHorizontal, Pencil, Receipt, Send, Trash2, Undo2 } from "lucide-react";
import { useSearchParams } from "next/navigation";
import * as React from "react";
import { toast } from "sonner";

import { IdChip, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { DescriptionList, ErrorState, PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable } from "@/components/data-table/data-table";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Skeleton, Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/controls";
import { Textarea } from "@/components/ui/input";
import { Menu, MenuContent, MenuItem, MenuSeparator, MenuTrigger } from "@/components/ui/menu";
import { clubAccess, useClub } from "@/lib/data/api";
import type { Club } from "@/lib/data/types";
import { format } from "@/lib/format";

import { MatchScore } from "../matches/matches-page";
import { AccessBadge } from "./clubs-page";

export function ClubPage() {
  const id = useSearchParams().get("id") ?? "";
  const q = useClub(id);
  if (q.error) return <ErrorState error={q.error} onRetry={() => void q.refetch()} />;
  if (!q.data) return <Skeleton className="h-96" />;
  return <ClubView data={q.data} />;
}

function Mini({ label, value, sub }: { label: string; value: React.ReactNode; sub?: React.ReactNode }) {
  return (
    <div className="rounded-xl border border-line bg-surface p-3.5 shadow-card">
      <p className="text-xs text-muted">{label}</p>
      <p className="mt-1 text-lg font-semibold tracking-tight text-text tabular">{value}</p>
      {sub && <p className="text-xs text-muted">{sub}</p>}
    </div>
  );
}

function ClubView({ data }: { data: NonNullable<ReturnType<typeof useClub>["data"]> }) {
  const { club, members, matches, payments, tournaments } = data;
  const [notes, setNotes] = React.useState(club.notes);
  return (
    <div>
      <PageHeader
        back={{ href: "/clubs", label: "Clubs" }}
        title={
          <span className="flex items-center gap-3">
            <span className="flex size-11 items-center justify-center rounded-xl bg-primary-soft text-base font-semibold text-primary">{format.initials(club.name)}</span>
            <span className="min-w-0">
              <span className="block">{club.name}</span>
              <span className="mt-0.5 flex flex-wrap items-center gap-1.5 text-xs font-normal text-muted">
                <IdChip id={club.id} label="Club id" />
                <span>
                  {club.city} · joined <Time iso={club.createdAt} mode="date" /> · last active <Time iso={club.lastActivity} />
                </span>
              </span>
            </span>
          </span>
        }
        actions={<ClubActions club={club} />}
      >
        <div className="mt-3 flex flex-wrap gap-1.5">
          <AccessBadge club={club} />
          {club.status === "suspended" && <StatusBadge status="SUSPENDED" />}
          {club.pendingPayments > 0 && <Badge tone="warn">{club.pendingPayments} payment to check</Badge>}
          <Badge tone="outline">Invite code {club.inviteCode}</Badge>
        </div>
      </PageHeader>

      <div className="grid gap-5 xl:grid-cols-[1fr_340px]">
        <div className="min-w-0 space-y-5">
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
            <Mini label="Members" value={format.number(club.members)} />
            <Mini label="Matches" value={format.number(club.matches)} sub={`${club.matchesThisMonth} this month`} />
            <Mini label="Money in" value={format.pkr(club.moneyIn)} sub="fees and funds" />
            <Mini label="Money out" value={format.pkr(club.moneyOut)} sub="expenses" />
          </div>
          <Tabs defaultValue="members">
            <TabsList>
              <TabsTrigger value="members" count={members.length}>
                Members
              </TabsTrigger>
              <TabsTrigger value="matches" count={matches.length}>
                Matches
              </TabsTrigger>
              <TabsTrigger value="tournaments" count={tournaments.length}>
                Tournaments
              </TabsTrigger>
              <TabsTrigger value="payments" count={payments.length}>
                Payments
              </TabsTrigger>
              <TabsTrigger value="notes">Notes</TabsTrigger>
            </TabsList>
            <div className="pt-4">
              <TabsContent value="members">
                <DataTable
                  rows={members}
                  getRowId={(m) => m.id}
                  columns={[
                    { id: "name", header: "Member", cell: (m) => <span><span className="block font-medium text-text">{m.name}</span><span className="text-xs text-muted">{m.phone}</span></span> },
                    { id: "role", header: "Role", cell: (m) => <Badge tone={m.role === "owner" ? "primary" : m.role === "treasurer" ? "money" : "neutral"}>{format.enum(m.role.toUpperCase())}</Badge> },
                    { id: "fee", header: "Monthly fee", align: "right", className: "hidden sm:table-cell", cell: (m) => <span className="tabular">{format.pkr(m.monthlyFee)}</span> },
                    { id: "app", header: "In the app", className: "hidden md:table-cell", cell: (m) => (m.hasAccount ? <Badge tone="ok" dot>Signed up</Badge> : <span className="text-xs text-muted">Not yet</span>) },
                    { id: "status", header: "Status", cell: (m) => <StatusBadge status={m.status} /> },
                    { id: "x", header: "", align: "right", cell: () => <Button size="icon-xs" variant="ghost" aria-label="Edit"><Pencil /></Button> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="matches">
                <DataTable
                  rows={matches}
                  getRowId={(m) => m.id}
                  empty={{ title: "No matches yet" }}
                  columns={[
                    { id: "m", header: "Match", cell: (m) => <MatchScore m={m} /> },
                    { id: "s", header: "Status", cell: (m) => <StatusBadge status={m.status} /> },
                    { id: "t", header: "When", cell: (m) => <Time iso={m.startsAt} className="text-text-2" /> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="tournaments">
                <DataTable
                  rows={tournaments}
                  getRowId={(t) => t.id}
                  empty={{ title: "No tournaments yet" }}
                  columns={[
                    { id: "n", header: "Tournament", cell: (t) => <span className="font-medium text-text">{t.name}</span> },
                    { id: "f", header: "Format", cell: (t) => format.enum(t.format.toUpperCase()) },
                    { id: "p", header: "Played", align: "right", cell: (t) => <span className="tabular">{t.matchesPlayed} / {t.matchesTotal}</span> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="payments">
                <DataTable
                  rows={payments}
                  getRowId={(p) => p.id}
                  empty={{ title: "No payments yet" }}
                  columns={[
                    { id: "a", header: "Amount", cell: (p) => <span className="font-medium tabular">{format.pkr(p.amount)}</span> },
                    { id: "m", header: "Method", cell: (p) => p.method },
                    { id: "s", header: "Status", cell: (p) => <StatusBadge status={p.status} /> },
                    { id: "t", header: "Sent", cell: (p) => <Time iso={p.createdAt} className="text-text-2" /> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="notes">
                <Card>
                  <CardBody className="space-y-3">
                    <Textarea rows={5} value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="Only admins see this. Calls, promises, discounts…" />
                    <div className="flex justify-end">
                      <Button size="sm" variant="primary" onClick={() => toast.success("Notes saved")}>
                        Save notes
                      </Button>
                    </div>
                  </CardBody>
                </Card>
              </TabsContent>
            </div>
          </Tabs>
        </div>

        <aside className="space-y-5">
          <Card>
            <CardHeader title="Owner" />
            <CardBody>
              <DescriptionList columns={1} items={[{ label: "Name", value: club.ownerName }, { label: "E-mail", value: club.ownerEmail }, { label: "Phone", value: club.ownerPhone }]} />
            </CardBody>
          </Card>
          <Card>
            <CardHeader title="Plan" actions={<Button size="xs">Change</Button>} />
            <CardBody>
              <DescriptionList
                columns={2}
                items={[
                  { label: "Has", value: <StatusBadge status={clubAccess(club)} /> },
                  { label: "Plan", value: format.enum(club.plan.toUpperCase()) },
                  { label: "Pro until", value: club.planExpiresAt ? format.date(club.planExpiresAt) : "—" },
                  { label: "Trial ends", value: club.trialEndsAt ? format.date(club.trialEndsAt) : "—" },
                  { label: "Tournaments", value: club.tournaments },
                  { label: "Members", value: club.members },
                ]}
              />
            </CardBody>
          </Card>
        </aside>
      </div>
    </div>
  );
}

function ClubActions({ club }: { club: Club }) {
  const confirm = useConfirm();
  const suspended = club.status === "suspended";
  return (
    <>
      <Button size="sm">
        <Send /> Message owner
      </Button>
      <Button size="sm" variant="primary">
        <Crown /> Give Pro
      </Button>
      <Menu>
        <MenuTrigger asChild>
          <Button size="icon-sm" aria-label="More actions">
            <MoreHorizontal />
          </Button>
        </MenuTrigger>
        <MenuContent className="w-56">
          <MenuItem icon={<CalendarPlus />}>Extend trial</MenuItem>
          <MenuItem icon={<Receipt />}>Record a payment</MenuItem>
          <MenuItem icon={<Pencil />}>Edit club details</MenuItem>
          <MenuItem icon={<Undo2 />}>Move to Free</MenuItem>
          <MenuSeparator />
          <MenuItem tone="danger" icon={<Ban />} onSelect={() => void confirm({ title: suspended ? `Reactivate ${club.name}?` : `Suspend ${club.name}?`, description: "Members can't open the club while it's suspended. The owner sees your reason.", tone: "danger", confirmLabel: suspended ? "Reactivate" : "Suspend", reason: { required: !suspended, label: "Reason" } })}>
            {suspended ? "Reactivate" : "Suspend club"}
          </MenuItem>
          <MenuItem tone="danger" icon={<Trash2 />} onSelect={() => void confirm({ title: `Delete ${club.name}?`, description: "Deletes the club, its members, matches and money records. This can't be undone.", tone: "danger", confirmLabel: "Delete club", typeToConfirm: "DELETE" })}>
            Delete club
          </MenuItem>
        </MenuContent>
      </Menu>
    </>
  );
}
