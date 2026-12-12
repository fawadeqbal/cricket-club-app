"use client";

import { ShieldCheck } from "lucide-react";
import Link from "next/link";

import { ClubCell, IdChip, Time } from "@/components/common/bits";
import { DescriptionList, Section } from "@/components/common/page";
import { StatusBadge } from "@/components/common/status";
import { Badge } from "@/components/ui/badge";
import { Avatar } from "@/components/ui/controls";
import { Dialog, SheetContent } from "@/components/ui/dialog";
import { useCan } from "@/lib/auth";
import type { AppUser } from "@/lib/data/types";
import { format } from "@/lib/format";

import { DevicesCard } from "../members/devices-card";
import { roleTone } from "../members/members-page";
import { roleLabel } from "../members/member-sheet";

const PROVIDER: Record<string, string> = { email: "Email code", google: "Google", phone: "Phone code", facebook: "Facebook", apple: "Apple" };
export const providerLabel = (p: string[]) => p.map((x) => PROVIDER[x] ?? format.enum(x)).join(", ") || "—";

/** One account: who they are, how they sign in, their clubs (each linking to the club) and their devices. */
export function UserSheet({ user: u, onClose }: { user: AppUser | null; onClose: () => void }) {
  const can = useCan();
  return (
    <Dialog open={!!u} onOpenChange={(o) => !o && onClose()}>
      {u && (
        <SheetContent title={u.name || u.email || "User"} description={`Signed up ${format.date(u.createdAt)} · ${format.count(u.clubs.length, "club")}`}>
          <div className="space-y-6">
            <div className="flex items-center gap-3">
              <Avatar name={u.name || u.email || "?"} size={44} />
              <div className="min-w-0 flex-1">
                <p className="flex items-center gap-1.5 font-semibold text-text">
                  <span className="truncate">{u.name || "No name"}</span>
                  {u.isAdmin && (
                    <Link href="/admins">
                      <Badge tone="trust">
                        <ShieldCheck /> Panel admin
                      </Badge>
                    </Link>
                  )}
                </p>
                <p className="truncate text-sm text-muted">{[u.email, u.phone].filter(Boolean).join(" · ") || "No e-mail or phone"}</p>
              </div>
            </div>

            <DescriptionList
              items={[
                { label: "E-mail", value: u.email || "—" },
                { label: "Phone", value: u.phone || "—" },
                { label: "Signs in with", value: providerLabel(u.providers) },
                { label: "Signed in on", value: format.count(u.devices, "device") },
                { label: "Signed up", value: <Time iso={u.createdAt} mode="dateTime" /> },
                { label: "Last signed in", value: u.lastSignInAt ? <Time iso={u.lastSignInAt} mode="dateTime" /> : "Never" },
                { label: "User id", value: <IdChip id={u.id} label="User id" /> },
              ]}
            />

            <Section title={`Clubs (${u.clubs.length})`} description="Open a club to see its members, matches and plan.">
              {u.clubs.length ? (
                <ul className="divide-y divide-line rounded-lg border border-line">
                  {u.clubs.map((c) => (
                    <li key={c.memberId} className="flex items-center justify-between gap-3 px-3 py-2.5">
                      <ClubCell
                        club={{ id: c.clubId, name: c.clubName }}
                        sub={[c.city, c.createdIt ? "made it in the app" : `joined ${format.date(c.joinedOn)}`].filter(Boolean).join(" · ")}
                      />
                      <span className="flex shrink-0 items-center gap-1.5">
                        {c.clubStatus === "suspended" && <StatusBadge status="suspended" />}
                        {c.status === "inactive" && <StatusBadge status="inactive" />}
                        <Badge tone={roleTone(c.role)}>{roleLabel(c.role)}</Badge>
                      </span>
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="rounded-lg border border-dashed border-line px-3 py-4 text-sm text-muted">
                  Hasn&apos;t made or joined a club yet. They join one with its invite code, or make their own in the app.
                </p>
              )}
            </Section>

            {can("clubs") && <DevicesCard userId={u.id} name={u.name || u.email} />}
          </div>
        </SheetContent>
      )}
    </Dialog>
  );
}
