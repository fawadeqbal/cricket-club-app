import type { Metadata } from "next";

import { PlayersPage } from "@/features/players/players-page";

export const metadata: Metadata = { title: "Players" };

export default function Page() {
  return <PlayersPage />;
}
