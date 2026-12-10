"use client";

import { Plus } from "lucide-react";
import { useSearchParams } from "next/navigation";
import * as React from "react";

import { IdChip, Time } from "@/components/common/bits";
import { DescriptionList, ErrorState, PageHeader } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { DataTable } from "@/components/data-table/data-table";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardFooter, CardHeader } from "@/components/ui/card";
import { Skeleton, Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/controls";
import { Textarea } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useUrlState } from "@/hooks/use-url-state";
import { useCan } from "@/lib/auth";
import { backend, clubAccess, keys, useClub } from "@/lib/data/api";
import { TOURNAMENT_FORMAT, type ClubDetail, type Match, type Member, type Payment } from "@/lib/data/types";
import { format } from "@/lib/format";
import { whatsappLink } from "@/lib/phone";

import { billingColumns } from "../billing/billing-page";
import { MatchScore, MatchSheet, MatchStatus } from "../matches/matches-page";
import { MemberSheet, roleLabel } from "../members/member-sheet";
import { roleTone } from "../members/members-page";
import { paymentColumns, PaymentSheet } from "../payments/payments-page";
import { TeamBadge } from "../teams/teams-page";
import { ClubActions } from "./club-actions";
import { AccessBadge } from "./clubs-page";

export function ClubPage() {
  const id = useSearchParams().get("id") ?? "";
  const q = useClub(id);
  if (!id) return <ErrorState error={{ message: "No club picked. Open one from Clubs." }} />;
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

function ClubView({ data }: { data: ClubDetail }) {
  const { club, members, matches, payments, tournaments, billing, teams } = data;
  const [t, setT] = useUrlState({ tab: "members" });
  const [member, setMember] = React.useState<Member | "new" | null>(null);
  const [match, setMatch] = React.useState<Match | "new" | null>(null);
  const [payment, setPayment] = React.useState<Payment | null>(null);
  const can = useCan();
  const wa = whatsappLink(club.ownerPhone);
  const access = clubAccess(club);
  React.useEffect(() => {
    document.title = `${club.name} · Cricket Admin`;
  }, [club.name]);

  return (
    <div>
      <PageHeader
        back={{ href: "/clubs", label: "Clubs" }}
        title={
          <span className="flex items-center gap-3">
            <span className="flex size-11 shrink-0 items-center justify-center rounded-xl bg-primary-soft text-base font-semibold text-primary">
              {format.initials(club.name)}
            </span>
            <span className="min-w-0">
              <span className="block">{club.name}</span>
              <span className="mt-0.5 flex flex-wrap items-center gap-1.5 text-xs font-normal text-muted">
                <IdChip id={club.id} label="Club id" />
                <span>
                  {club.city || "No city"} · joined <Time iso={club.createdAt} mode="date" /> · last active <Time iso={club.lastActivity} />
                </span>
              </span>
            </span>
          </span>
        }
        actions={<ClubActions club={club} />}
      >
        <div className="mt-3 flex flex-wrap items-center gap-1.5">
          <AccessBadge club={club} />
          {club.status === "suspended" && <StatusBadge status="SUSPENDED" />}
          {club.pendingPayments > 0 && (
            <button onClick={() => setT({ tab: "payments" })}>
              <Badge tone="warn">
                {club.pendingPayments} payment{club.pendingPayments > 1 ? "s" : ""} to check
              </Badge>
            </button>
          )}
          {club.inviteCode && <Badge tone="outline">Invite code {club.inviteCode}</Badge>}
        </div>
      </PageHeader>

      <div className="grid gap-5 xl:grid-cols-[1fr_340px]">
        <div className="min-w-0 space-y-5">
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
            <Mini label="Members" value={format.number(club.members)} sub="active" />
            <Mini label="Matches" value={format.number(club.matches)} sub={`${club.matchesThisMonth} this month`} />
            <Mini label="Money in" value={format.pkr(club.moneyIn)} sub="fees and funds" />
            <Mini label="Money out" value={format.pkr(club.moneyOut)} sub="expenses" />
          </div>
          <Tabs value={t.tab} onValueChange={(tab) => setT({ tab })}>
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
              <TabsTrigger value="teams" count={teams.length}>
                Teams
              </TabsTrigger>
              <TabsTrigger value="payments" count={payments.length}>
                Payments
              </TabsTrigger>
              <TabsTrigger value="billing" count={billing.length}>
                Billing
              </TabsTrigger>
              <TabsTrigger value="notes">Notes</TabsTrigger>
            </TabsList>
            <div className="pt-4">
              <TabsContent value="members" className="space-y-3">
                {can("clubs") && (
                  <div className="flex justify-end">
                    <Button size="sm" onClick={() => setMember("new")}>
                      <Plus /> Add member
                    </Button>
                  </div>
                )}
                <DataTable
                  rows={members}
                  getRowId={(m) => m.id}
                  onRowClick={setMember}
                  empty={{ title: "No members yet" }}
                  rowClassName={(m) => (m.status === "inactive" ? "opacity-70" : undefined)}
                  columns={[
                    {
                      id: "name",
                      header: "Member",
                      cell: (m) => (
                        <span>
                          <span className="block font-medium text-text">{m.name}</span>
                          <span className="text-xs text-muted">{m.phone || "No phone"}</span>
                        </span>
                      ),
                    },
                    { id: "role", header: "Role", cell: (m) => <Badge tone={roleTone(m.role)}>{roleLabel(m.role)}</Badge> },
                    {
                      id: "fee",
                      header: "Monthly fee",
                      align: "right",
                      className: "hidden sm:table-cell",
                      cell: (m) => <span className="tabular">{format.pkr(m.monthlyFee)}</span>,
                    },
                    {
                      id: "app",
                      header: "In the app",
                      className: "hidden md:table-cell",
                      cell: (m) =>
                        m.hasAccount ? (
                          <Badge tone="ok" dot>
                            Signed up
                          </Badge>
                        ) : (
                          <span className="text-xs text-muted">Not yet</span>
                        ),
                    },
                    { id: "status", header: "Status", cell: (m) => <StatusBadge status={m.status} /> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="matches" className="space-y-3">
                {can("cricket") && (
                  <div className="flex justify-end">
                    <Button size="sm" onClick={() => setMatch("new")}>
                      <Plus /> Add match
                    </Button>
                  </div>
                )}
                <DataTable
                  rows={matches}
                  getRowId={(m) => m.id}
                  onRowClick={setMatch}
                  empty={{ title: "No matches yet" }}
                  columns={[
                    { id: "m", header: "Match", className: "py-2", cell: (m) => <MatchScore m={m} /> },
                    { id: "s", header: "Status", cell: (m) => <MatchStatus m={m} /> },
                    {
                      id: "c",
                      header: "Competition",
                      className: "hidden md:table-cell",
                      cell: (m) => <span className="text-text-2">{m.tournament ?? "Friendly"}</span>,
                    },
                    { id: "t", header: "When", cell: (m) => <Time iso={m.startsAt} className="text-text-2" /> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="tournaments">
                <DataTable
                  rows={tournaments}
                  getRowId={(x) => x.id}
                  empty={{ title: "No tournaments yet" }}
                  columns={[
                    { id: "n", header: "Tournament", cell: (x) => <span className="font-medium text-text">{x.name}</span> },
                    { id: "f", header: "Format", cell: (x) => TOURNAMENT_FORMAT[x.format] ?? format.enum(x.format) },
                    { id: "teams", header: "Teams", align: "right", cell: (x) => <span className="tabular">{x.teams}</span> },
                    {
                      id: "p",
                      header: "Played",
                      align: "right",
                      cell: (x) => (
                        <span className="tabular">
                          {x.matchesPlayed} / {x.matchesTotal}
                        </span>
                      ),
                    },
                    { id: "d", header: "Starts", cell: (x) => <Time iso={x.startDate} mode="date" className="text-text-2" /> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="teams">
                <DataTable
                  rows={teams}
                  getRowId={(x) => x.id}
                  empty={{ title: "No teams yet" }}
                  columns={[
                    { id: "n", header: "Team", cell: (x) => <TeamBadge team={x} /> },
                    {
                      id: "o",
                      header: "Side",
                      cell: (x) => (x.isOwn ? <Badge tone="primary">Club’s own side</Badge> : <Badge tone="outline">Opponent</Badge>),
                    },
                    { id: "p", header: "Players", align: "right", cell: (x) => <span className="tabular">{x.players}</span> },
                  ]}
                />
              </TabsContent>
              <TabsContent value="payments">
                <DataTable
                  rows={payments}
                  getRowId={(p) => p.id}
                  onRowClick={setPayment}
                  empty={{ title: "No payments yet" }}
                  columns={paymentColumns.filter((c) => c.id !== "club")}
                />
              </TabsContent>
              <TabsContent value="billing">
                <DataTable rows={billing} getRowId={(b) => b.id} empty={{ title: "No billing yet" }} columns={billingColumns.filter((c) => c.id !== "club")} />
              </TabsContent>
              <TabsContent value="notes">
                <Notes key={club.notes} clubId={club.id} notes={club.notes} />
              </TabsContent>
            </div>
          </Tabs>
        </div>

        <aside className="space-y-5">
          <Card>
            <CardHeader title="Owner" />
            <CardBody>
              <DescriptionList
                columns={1}
                items={[
                  { label: "Name", value: club.ownerName || "—" },
                  {
                    label: "E-mail",
                    value: club.ownerEmail ? (
                      <a href={`mailto:${club.ownerEmail}`} className="hover:text-primary">
                        {club.ownerEmail}
                      </a>
                    ) : (
                      "Not signed up"
                    ),
                  },
                  {
                    label: "Phone",
                    value: club.ownerPhone ? (
                      wa ? (
                        <a href={wa} target="_blank" rel="noreferrer" className="hover:text-primary">
                          {club.ownerPhone}
                        </a>
                      ) : (
                        club.ownerPhone
                      )
                    ) : (
                      "—"
                    ),
                  },
                ]}
              />
            </CardBody>
          </Card>
          <Card>
            <CardHeader title="Plan" />
            <CardBody>
              <DescriptionList
                columns={2}
                items={[
                  { label: "Has now", value: <StatusBadge status={access} /> },
                  { label: "Plan", value: club.plan === "pro" ? "Pro" : "Free" },
                  { label: "Pro until", value: club.planExpiresAt ? format.date(club.planExpiresAt) : "—" },
                  { label: "Trial ends", value: club.trialEndsAt ? format.date(club.trialEndsAt) : "—" },
                  { label: "Tournaments", value: format.number(club.tournaments) },
                  { label: "Club balance", value: format.pkr(club.moneyIn - club.moneyOut) },
                ]}
              />
            </CardBody>
          </Card>
          {club.notes && (
            <Card>
              <CardHeader
                title="Notes"
                actions={
                  <button className="text-xs font-medium text-primary hover:underline" onClick={() => setT({ tab: "notes" })}>
                    Edit
                  </button>
                }
              />
              <CardBody>
                <p className="text-sm whitespace-pre-wrap text-text-2">{club.notes}</p>
              </CardBody>
            </Card>
          )}
        </aside>
      </div>
      <MemberSheet member={member} onClose={() => setMember(null)} clubId={club.id} />
      <MatchSheet match={match} onClose={() => setMatch(null)} clubId={club.id} />
      <PaymentSheet payment={payment} onClose={() => setPayment(null)} />
    </div>
  );
}

/** Keyed by the saved text, so a save (or someone else's edit) resets the draft. */
function Notes({ clubId, notes }: { clubId: string; notes: string }) {
  const [v, setV] = React.useState(notes);
  const save = useAction((x: string) => backend().setNotes(clubId, x), { success: "Notes saved", invalidate: [keys.club(clubId), keys.clubs] });
  return (
    <Card>
      <CardBody>
        <Textarea
          rows={6}
          value={v}
          onChange={(e) => setV(e.target.value)}
          placeholder="Only admins see this. Calls, promises, discounts…"
          aria-label="Notes"
        />
      </CardBody>
      <CardFooter>
        <Button disabled={v === notes} onClick={() => setV(notes)}>
          Undo
        </Button>
        <Button variant="primary" disabled={v === notes} loading={save.isPending} onClick={() => save.mutate(v)}>
          Save notes
        </Button>
      </CardFooter>
    </Card>
  );
}
