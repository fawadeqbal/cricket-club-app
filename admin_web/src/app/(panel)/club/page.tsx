import type { Metadata } from "next";

import { ClubPage } from "@/features/clubs/club-page";

export const metadata: Metadata = { title: "Club" };

export default function Page() {
  return <ClubPage />;
}
