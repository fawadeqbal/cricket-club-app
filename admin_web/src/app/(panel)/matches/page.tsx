import type { Metadata } from "next";

import { MatchesPage } from "@/features/matches/matches-page";

export const metadata: Metadata = { title: "Matches" };

export default function Page() {
  return <MatchesPage />;
}
