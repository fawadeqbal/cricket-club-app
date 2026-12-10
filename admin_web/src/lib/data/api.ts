"use client";

import { useQuery } from "@tanstack/react-query";

import { demoAudit, demoClubs, demoDashboard, demoMatches, demoMembers, demoPayments, demoPlans, demoTournaments } from "./demo";
import type { Club, ClubAccess, Match, Payment } from "./types";

/** A little latency so loading states are real in the demo. */
const later = <T,>(v: T, ms = 220) => new Promise<T>((r) => setTimeout(() => r(structuredClone(v)), ms));
const has = (q: string, ...fields: string[]) => !q || fields.some((f) => f.toLowerCase().includes(q.toLowerCase()));

export function clubAccess(c: Pick<Club, "plan" | "planExpiresAt" | "trialEndsAt">): ClubAccess {
  const t = new Date().toISOString();
  if (c.plan === "pro") return !c.planExpiresAt || c.planExpiresAt > t ? "PRO" : "EXPIRED";
  return c.trialEndsAt && c.trialEndsAt > t ? "TRIAL" : "FREE";
}

export const keys = {
  dashboard: (days: number) => ["dashboard", days] as const,
  clubs: (f: object) => ["clubs", f] as const,
  club: (id: string) => ["club", id] as const,
  payments: (f: object) => ["payments", f] as const,
  matches: (f: object) => ["matches", f] as const,
  tournaments: (f: object) => ["tournaments", f] as const,
  members: (f: object) => ["members", f] as const,
  plans: ["plans"] as const,
  audit: ["audit"] as const,
};

export const useDashboard = (days: number) => useQuery({ queryKey: keys.dashboard(days), queryFn: () => later(demoDashboard(days)) });

export function useClubs(f: { q: string; access: string[]; city: string; status: string }) {
  return useQuery({
    queryKey: keys.clubs(f),
    queryFn: () =>
      later(
        demoClubs
          .filter((c) => has(f.q, c.name, c.ownerName, c.ownerEmail, c.inviteCode, c.city))
          .filter((c) => !f.access.length || f.access.includes(clubAccess(c)))
          .filter((c) => !f.city || c.city === f.city)
          .filter((c) => !f.status || c.status === f.status)
          .sort((a, b) => b.lastActivity.localeCompare(a.lastActivity)),
      ),
  });
}

export const useClub = (id: string) =>
  useQuery({
    queryKey: keys.club(id),
    queryFn: async () => {
      const club = demoClubs.find((c) => c.id === id);
      if (!club) throw Object.assign(new Error("No club with this id"), { status: 404 });
      return later({
        club,
        members: demoMembers.filter((m) => m.clubId === id),
        matches: demoMatches.filter((m) => m.clubId === id),
        payments: demoPayments.filter((p) => p.clubId === id),
        tournaments: demoTournaments.filter((t) => t.clubId === id),
      });
    },
  });

export function usePayments(f: { status: string; q: string }) {
  return useQuery({
    queryKey: keys.payments(f),
    queryFn: () => later(demoPayments.filter((p) => (!f.status || p.status === f.status) && has(f.q, p.clubName, p.payerName, p.payerNumber)) as Payment[]),
  });
}

export function useMatches(f: { status: string; q: string; streaming: string }) {
  return useQuery({
    queryKey: keys.matches(f),
    queryFn: () =>
      later(
        demoMatches.filter((m) => (!f.status || m.status === f.status) && (!f.streaming || String(m.streaming) === f.streaming) && has(f.q, m.teamA, m.teamB, m.clubName, m.venue, m.tournament ?? "")) as Match[],
      ),
  });
}

export const useTournaments = (f: { q: string }) => useQuery({ queryKey: keys.tournaments(f), queryFn: () => later(demoTournaments.filter((t) => has(f.q, t.name, t.clubName))) });
export const useMembers = (f: { q: string; role: string }) =>
  useQuery({ queryKey: keys.members(f), queryFn: () => later(demoMembers.filter((m) => (!f.role || m.role === f.role) && has(f.q, m.name, m.phone, m.clubName))) });
export const usePlans = () => useQuery({ queryKey: keys.plans, queryFn: () => later(demoPlans) });
export const useAudit = () => useQuery({ queryKey: keys.audit, queryFn: () => later(demoAudit) });
