"use client";

import { keepPreviousData, useQuery } from "@tanstack/react-query";

import { apiUrl, backendKind } from "../config";
import { supabase } from "../supabase";
import { apiBackend } from "./api-backend";
import { type ApiClient, browserDevice, createApiClient } from "./api-client";
import type { Backend } from "./backend";
import { demoBackend } from "./demo-backend";
import { supabaseBackend } from "./supabase-backend";
import type { Club, ClubAccess, MarketingVisitsQuery } from "./types";

let client: ApiClient | null = null;
/** The NestJS API client (tokens kept in this browser). Only used when the panel runs on the API. */
export function apiClient(): ApiClient {
  client ??= createApiClient({
    baseUrl: apiUrl,
    storage: typeof window === "undefined" ? null : window.localStorage,
    device: browserDevice,
  });
  return client;
}

let current: Backend | null = null;
/** Supabase (the default), the NestJS API, or the in-memory sample data: see config.ts. */
export function backend(): Backend {
  if (!current) current = backendKind === "api" ? apiBackend(apiClient()) : backendKind === "supabase" ? supabaseBackend(supabase()) : demoBackend;
  return current;
}

export function clubAccess(c: Pick<Club, "plan" | "planExpiresAt" | "trialEndsAt">): ClubAccess {
  const t = new Date().toISOString();
  if (c.plan === "pro") return !c.planExpiresAt || c.planExpiresAt > t ? "PRO" : "EXPIRED";
  return c.trialEndsAt && c.trialEndsAt > t ? "TRIAL" : "FREE";
}

export const has = (q: string, ...fields: (string | null | undefined)[]) => !q || fields.some((f) => (f ?? "").toLowerCase().includes(q.trim().toLowerCase()));

/** Query keys: every write refreshes the lists it touches (see useAction's invalidate). */
export const keys = {
  dashboard: ["dashboard"] as const,
  clubs: ["clubs"] as const,
  club: (id: string) => ["club", id] as const,
  users: ["users"] as const,
  members: ["members"] as const,
  players: ["players"] as const,
  teams: ["teams"] as const,
  matches: ["matches"] as const,
  tournaments: ["tournaments"] as const,
  streams: ["streams"] as const,
  payments: ["payments"] as const,
  billing: ["billing"] as const,
  plans: ["plans"] as const,
  payInfo: ["payInfo"] as const,
  promos: ["promos"] as const,
  referrals: ["referrals"] as const,
  referralSettings: ["referralSettings"] as const,
  liveSwitches: ["liveSwitches"] as const,
  transactions: ["transactions"] as const,
  goals: ["goals"] as const,
  announcements: ["announcements"] as const,
  site: ["site"] as const,
  integrations: ["integrations"] as const,
  team: ["team"] as const,
  audit: ["audit"] as const,
  devices: ["devices"] as const,
  support: ["support"] as const,
  supportThread: (id: string) => ["support-thread", id] as const,
};

/** Everything a club change can show up in. */
export const clubWide = [keys.clubs, ["club"], keys.dashboard, keys.billing, keys.audit, keys.payments];

export const useDashboard = (days: number) =>
  useQuery({ queryKey: [...keys.dashboard, days], queryFn: () => backend().dashboard(days), refetchInterval: 60_000 });
/** admin → Marketing site. Refreshes every minute, like Vibe's. */
export const useSiteReport = (days: number) =>
  useQuery({ queryKey: ["site-report", days], queryFn: () => backend().siteReport(days), refetchInterval: 60_000 });
export const useSiteVisits = (q: MarketingVisitsQuery) =>
  useQuery({ queryKey: ["site-visits", q], queryFn: () => backend().siteVisits(q), placeholderData: keepPreviousData, refetchInterval: 60_000 });
export const useAllClubs = () => useQuery({ queryKey: keys.clubs, queryFn: () => backend().clubs() });

export function useClubs(f: { q: string; access: string[]; city: string; status: string }) {
  const q = useAllClubs();
  const data = q.data
    ?.filter((c) => has(f.q, c.name, c.ownerName, c.ownerEmail, c.inviteCode, c.city))
    .filter((c) => !f.access.length || f.access.includes(clubAccess(c)))
    .filter((c) => !f.city || c.city === f.city)
    .filter((c) => !f.status || c.status === f.status)
    .sort((a, b) => b.lastActivity.localeCompare(a.lastActivity));
  return { ...q, data };
}

export const useClub = (id: string) => useQuery({ queryKey: keys.club(id), queryFn: () => backend().club(id), enabled: !!id });
export const useUsers = () => useQuery({ queryKey: keys.users, queryFn: () => backend().users() });
export const useMembers = () => useQuery({ queryKey: keys.members, queryFn: () => backend().members() });
export const usePlayers = () => useQuery({ queryKey: keys.players, queryFn: () => backend().players() });
export const useTeams = () => useQuery({ queryKey: keys.teams, queryFn: () => backend().teams() });
export const useMatches = () => useQuery({ queryKey: keys.matches, queryFn: () => backend().matches(), refetchInterval: 30_000 });
export const useTournaments = () => useQuery({ queryKey: keys.tournaments, queryFn: () => backend().tournaments() });
export const useStreams = () => useQuery({ queryKey: keys.streams, queryFn: () => backend().streams(), refetchInterval: 15_000 });
export const usePayments = () => useQuery({ queryKey: keys.payments, queryFn: () => backend().payments(), refetchInterval: 60_000 });
export const useBilling = () => useQuery({ queryKey: keys.billing, queryFn: () => backend().billing() });
export const usePlans = () => useQuery({ queryKey: keys.plans, queryFn: () => backend().plans() });
export const usePromoCodes = () => useQuery({ queryKey: keys.promos, queryFn: () => backend().promoCodes() });
export const useReferrals = () => useQuery({ queryKey: keys.referrals, queryFn: () => backend().referrals() });
export const useLiveSwitches = () => useQuery({ queryKey: keys.liveSwitches, queryFn: () => backend().liveSwitches() });
export const useReferralSettings = () => useQuery({ queryKey: keys.referralSettings, queryFn: () => backend().referralSettings() });
export const usePayInfo = () => useQuery({ queryKey: keys.payInfo, queryFn: () => backend().payInfo() });
export const useTransactions = () => useQuery({ queryKey: keys.transactions, queryFn: () => backend().transactions() });
export const useGoals = () => useQuery({ queryKey: keys.goals, queryFn: () => backend().fundGoals() });
export const useAnnouncements = () => useQuery({ queryKey: keys.announcements, queryFn: () => backend().announcements() });
export const useSite = () => useQuery({ queryKey: keys.site, queryFn: () => backend().siteSettings() });
export const useTeam = () => useQuery({ queryKey: keys.team, queryFn: () => backend().team() });
/** Help and support. The list refreshes every minute, an open ticket every 15 seconds. */
export const useSupportTickets = () => useQuery({ queryKey: keys.support, queryFn: () => backend().supportTickets(), refetchInterval: 60_000 });
export const useSupportThread = (id: string) =>
  useQuery({ queryKey: keys.supportThread(id), queryFn: () => backend().supportThread(id), enabled: !!id, refetchInterval: 15_000 });
/** A short-lived link to a ticket's file (signed for an hour; asked again after 30 minutes). */
export const useSupportFileUrl = (path: string) =>
  useQuery({ queryKey: ["support-file", path], queryFn: () => backend().supportFileUrl(path), staleTime: 30 * 60_000, enabled: !!path });
export const useAudit = () => useQuery({ queryKey: keys.audit, queryFn: () => backend().auditLog() });

/** Club picker options for forms. */
export function useClubOptions() {
  const q = useAllClubs();
  return (q.data ?? []).map((c) => ({ value: c.id, label: c.name, hint: c.city })).sort((a, b) => a.label.localeCompare(b.label));
}
