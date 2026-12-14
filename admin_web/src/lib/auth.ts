"use client";

import { useQuery, useQueryClient } from "@tanstack/react-query";

import { backendKind } from "./config";
import { apiClient, backend } from "./data/api";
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

/** On the NestJS API: GET /me says who it is and their platform role; /admin/me their name on the team. */
async function apiSession(): Promise<SessionState> {
  const api = apiClient();
  if (!api.signedIn()) return { kind: "signedOut" };
  try {
    const me = await api.get<{ id: string; email: string; platformRole: AdminRole | null }>("/me");
    if (!me.platformRole) return { kind: "notAdmin", email: me.email ?? "" };
    const admin = await api.get<{ name: string; role: AdminRole }>("/admin/me").catch(() => null);
    const name = admin?.name || (me.email ?? "").split("@")[0];
    return { kind: "admin", me: { id: me.id, name, email: me.email ?? "", role: admin?.role ?? me.platformRole, demo: false } };
  } catch (e) {
    // The refresh token was refused (signed out on another device, or blocked).
    if ((e as { status?: number }).status === 401) return { kind: "signedOut" };
    throw e;
  }
}

/** Who is signed in and whether they are a platform admin. Sample data needs no sign-in. */
export const useSession = () =>
  useQuery({
    queryKey: ["session"],
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<SessionState> => {
      if (backendKind === "api") return apiSession();
      if (!hasSupabase) return { kind: "admin", me: { id: "u1", name: "Fawad Iqbal", email: "owner@cricketclub.app", role: "owner", demo: true } };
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
    if (backendKind === "api") await apiClient().signOut();
    else if (hasSupabase) await supabase().auth.signOut();
    qc.clear();
    window.location.reload();
  };
}

/** Sign-in with an e-mailed six-digit code, on whichever backend the panel uses. Messages are shown as they are. */
export const signIn = {
  needed: backendKind !== "demo",
  async sendCode(email: string): Promise<string | null> {
    if (backendKind === "api") {
      try {
        await apiClient().requestCode(email);
        return null;
      } catch (e) {
        return (e as Error).message;
      }
    }
    const r = await supabase().auth.signInWithOtp({ email: email.trim(), options: { shouldCreateUser: false } });
    if (!r.error) return null;
    return r.error.message.includes("Signups not allowed") ? "No account with this e-mail. Sign in once in the app first." : r.error.message;
  },
  async verifyCode(email: string, code: string): Promise<string | null> {
    if (backendKind === "api") {
      try {
        await apiClient().verifyCode(email, code);
        return null;
      } catch (e) {
        return (e as Error).message;
      }
    }
    const r = await supabase().auth.verifyOtp({ email: email.trim(), token: code.replace(/\s/g, ""), type: "email" });
    return r.error ? r.error.message : null;
  },
  /** Calls back when this browser signs in or out (also from another tab, on Supabase). */
  onChange(f: () => void): () => void {
    if (backendKind === "api") return apiClient().onChange(f);
    if (!hasSupabase) return () => undefined;
    const { data } = supabase().auth.onAuthStateChange((e) => {
      if (e === "SIGNED_IN" || e === "SIGNED_OUT") f();
    });
    return () => data.subscription.unsubscribe();
  },
};
