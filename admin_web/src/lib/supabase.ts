"use client";

import { createClient, type SupabaseClient } from "@supabase/supabase-js";

const URL = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
const KEY = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "";

/** True when the build has a Supabase project; without one the panel runs on sample data. */
export const hasSupabase = !!(URL && KEY) && process.env.NEXT_PUBLIC_DEMO !== "1";

let client: SupabaseClient | null = null;
export function supabase(): SupabaseClient {
  if (!client)
    client = createClient(URL, KEY, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, storageKey: "cricket-admin-auth" } });
  return client;
}
