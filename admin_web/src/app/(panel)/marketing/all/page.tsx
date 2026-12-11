import type { Metadata } from "next";

import { MarketingListRoute } from "@/features/marketing/list-page";

export const metadata: Metadata = { title: "Marketing site" };

export default function Page() {
  return <MarketingListRoute />;
}
