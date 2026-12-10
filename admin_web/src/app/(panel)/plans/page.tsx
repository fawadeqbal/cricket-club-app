import type { Metadata } from "next";

import { PlansPage } from "@/features/plans/plans-page";

export const metadata: Metadata = { title: "Plans and prices" };

export default function Page() {
  return <PlansPage />;
}
