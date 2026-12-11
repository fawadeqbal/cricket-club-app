import type { Metadata } from "next";

import { MarketingVisitsPage } from "@/features/marketing/visits-page";

export const metadata: Metadata = { title: "All visits · Marketing site" };

export default function Page() {
  return <MarketingVisitsPage />;
}
