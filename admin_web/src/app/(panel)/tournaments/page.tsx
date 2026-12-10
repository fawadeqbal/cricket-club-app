import type { Metadata } from "next";

import { TournamentsPage } from "@/features/tournaments/tournaments-page";

export const metadata: Metadata = { title: "Tournaments" };

export default function Page() {
  return <TournamentsPage />;
}
