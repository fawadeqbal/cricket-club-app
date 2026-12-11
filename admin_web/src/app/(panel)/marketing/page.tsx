import type { Metadata } from "next";

import { MarketingPage } from "@/features/marketing/marketing-page";

export const metadata: Metadata = { title: "Marketing site" };

export default function Page() {
  return <MarketingPage />;
}
