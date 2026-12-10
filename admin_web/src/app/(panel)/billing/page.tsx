import type { Metadata } from "next";

import { BillingPage } from "@/features/billing/billing-page";

export const metadata: Metadata = { title: "Billing history" };

export default function Page() {
  return <BillingPage />;
}
