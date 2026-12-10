import type { Metadata } from "next";

import { ClubMoneyPage } from "@/features/money/club-money-page";

export const metadata: Metadata = { title: "Club fees and funds" };

export default function Page() {
  return <ClubMoneyPage />;
}
