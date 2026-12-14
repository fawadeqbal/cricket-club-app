"use client";

import { createClient, type SupabaseClient } from "@supabase/supabase-js";

import { backendKind } from "./config";

const URL = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
const KEY = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "";

/** True when the panel talks to Supabase (see config.ts); otherwise the new API or sample data. */
export const hasSupabase = backendKind === "supabase" && !!(URL && KEY);

let client: SupabaseClient | null = null;
export function supabase(): SupabaseClient {
  if (!client)
    client = createClient(URL, KEY, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, storageKey: "cricket-admin-auth" } });
  return client;
}
