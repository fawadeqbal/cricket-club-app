"use client";

import { useQuery, useQueryClient } from "@tanstack/react-query";

import { backend } from "./data/api";
import type { AdminRole } from "./data/types";
import { hasSupabase, supabase } from "./supabase";

export interface Me {
  id: string;
  name: string;
  email: string;
  role: AdminRole;
  demo: boolean;
}

export type SessionState = { kind: "signedOut" } | { kind: "notAdmin"; email: string } | { kind: "admin"; me: Me };

/** Who is signed in and whether they are a platform admin. Sample data needs no sign-in. */
export const useSession = () =>
  useQuery({
    queryKey: ["session"],
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<SessionState> => {
      if (!hasSupabase) return { kind: "admin", me: { id: "demo", name: "Fawad Iqbal", email: "owner@cricketclub.app", role: "owner", demo: true } };
      const db = supabase();
      const { data } = await db.auth.getSession();
      const user = data.session?.user;
      if (!user) return { kind: "signedOut" };
      const { data: row } = await db.from("platform_admins").select("role").eq("user_id", user.id).maybeSingle();
      if (!row) return { kind: "notAdmin", email: user.email ?? "" };
      const team = await backend()
        .team()
        .catch(() => []);
      const name = team.find((t) => t.userId === user.id)?.name ?? (user.email ?? "").split("@")[0];
      return { kind: "admin", me: { id: user.id, name, email: user.email ?? "", role: row.role as AdminRole, demo: false } };
    },
  });

export function useMe() {
  const q = useSession();
  return { ...q, data: q.data?.kind === "admin" ? q.data.me : undefined };
}

/** What each role may do, mirroring the database rules (the database enforces them). */
const CAN = {
  owner: ["clubs", "cricket", "billing", "plans", "settings", "admins", "delete"],
  billing: ["billing"],
  support: ["clubs", "cricket"],
} as const;
export type Ability = (typeof CAN)["owner"][number];
export function useCan() {
  const { data: me } = useMe();
  return (a: Ability) => !!me && (CAN[me.role] as readonly string[]).includes(a);
}

export function useSignOut() {
  const qc = useQueryClient();
  return async () => {
    if (hasSupabase) await supabase().auth.signOut();
    qc.clear();
    window.location.reload();
  };
}
