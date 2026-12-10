"use client";

import { useQuery } from "@tanstack/react-query";
import { Globe, LogOut, Smartphone } from "lucide-react";

import { Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Skeleton } from "@/components/ui/controls";
import { useAction } from "@/hooks/use-action";
import { backend, keys } from "@/lib/data/api";
import type { SignInEvent, UserSession } from "@/lib/data/types";
import { format } from "@/lib/format";

const EVENT: Record<string, string> = {
  signed_in: "Signed in",
  signed_out: "Signed out",
  signed_out_remote: "Signed out from another device",
  not_me: "Said a sign-in wasn't them",
  code_sent: "Asked for a sign-in code",
  wrong_code: "Typed a wrong code",
};

const METHOD: Record<string, string> = { email: "email code", google: "Google", phone: "phone code" };

const eventText = (e: SignInEvent) =>
  [
    e.kind === "signed_out_remote" && e.byDevice === "admin" ? "Signed out by an admin" : (EVENT[e.kind] ?? format.enum(e.kind)),
    e.deviceName,
    e.times > 1 ? `${e.times} times` : "",
  ]
    .filter(Boolean)
    .join(" · ");

function Device({ s, onSignOut, busy }: { s: UserSession; onSignOut: () => void; busy: boolean }) {
  const Icon = s.platform === "web" ? Globe : Smartphone;
  return (
    <li className="flex items-center gap-3 px-3 py-2.5">
      <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-surface-2 text-text-2">
        <Icon className="size-4" />
      </span>
      <span className="min-w-0 flex-1">
        <span className="flex items-center gap-1.5 text-sm font-medium text-text">
          <span className="truncate">{s.deviceName || format.enum(s.platform) || "Unknown device"}</span>
          {s.isNewDevice && !s.reviewed && <Badge tone="warn">New</Badge>}
        </span>
        <span className="block truncate text-xs text-muted">
          {[s.place || s.ip, s.lastSeenAt && `active ${format.relative(s.lastSeenAt)}`, METHOD[s.method] ?? s.method].filter(Boolean).join(" · ")}
        </span>
      </span>
      <Button type="button" size="xs" onClick={onSignOut} disabled={busy}>
        Sign out
      </Button>
    </li>
  );
}

/**
 * The devices a member with an account is signed in on, with a sign-out per
 * device or for all of them, and their recent sign-ins. Hidden when the
 * database doesn't have the sign-in security functions yet.
 */
export function DevicesCard({ userId, name }: { userId: string; name: string }) {
  const key = [...keys.devices, userId];
  const q = useQuery({ queryKey: key, queryFn: () => backend().userDevices(userId) });
  const confirm = useConfirm();
  const out = useAction((sessionId: string | undefined) => backend().signOutDevices(userId, name, sessionId), {
    success: (n) => (n ? `Signed out of ${format.count(n, "device")}` : "Already signed out"),
    invalidate: [key, keys.audit],
  });

  if (q.isLoading)
    return (
      <div className="space-y-2 border-t border-line pt-4">
        <Skeleton className="h-4 w-32" />
        <Skeleton className="h-12 w-full" />
      </div>
    );
  if (q.error) return <p className="border-t border-line pt-4 text-sm text-muted">Couldn&apos;t load their devices.</p>;
  if (!q.data) return null;

  const { sessions, history } = q.data;
  const signOut = (s?: UserSession) =>
    confirm({
      title: s ? `Sign ${name} out of ${s.deviceName || "this device"}?` : `Sign ${name} out of every device?`,
      description: "They stay a member. To use the app again on that device they sign in again with a new code.",
      tone: "danger",
      confirmLabel: s ? "Sign out" : "Sign out everywhere",
      action: () => out.mutateAsync(s?.id),
    });

  return (
    <section className="space-y-4 border-t border-line pt-4" aria-label="Devices">
      <div className="space-y-2">
        <div className="flex items-center justify-between gap-3">
          <h3 className="text-sm font-semibold text-text">
            Signed-in devices <span className="font-normal text-muted tabular">{sessions.length}</span>
          </h3>
          {sessions.length > 1 && (
            <Button type="button" size="xs" variant="danger-ghost" onClick={() => signOut()} disabled={out.isPending}>
              <LogOut /> Sign out all
            </Button>
          )}
        </div>
        {sessions.length ? (
          <ul className="divide-y divide-line rounded-lg border border-line">
            {sessions.map((s) => (
              <Device key={s.id} s={s} onSignOut={() => signOut(s)} busy={out.isPending} />
            ))}
          </ul>
        ) : (
          <p className="text-sm text-muted">Not signed in on any device.</p>
        )}
      </div>
      {history.length > 0 && (
        <div className="space-y-2">
          <h3 className="text-sm font-semibold text-text">Recent sign-ins</h3>
          <ul className="space-y-1.5">
            {history.slice(0, 8).map((e, i) => (
              <li key={i} className="flex items-baseline justify-between gap-3 text-sm">
                <span className="min-w-0 truncate text-text-2">
                  {eventText(e)}
                  {e.place && <span className="text-muted"> · {e.place}</span>}
                </span>
                <Time iso={e.at} className="shrink-0 text-xs text-muted" />
              </li>
            ))}
          </ul>
        </div>
      )}
    </section>
  );
}
