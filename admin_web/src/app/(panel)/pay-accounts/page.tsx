import type { Metadata } from "next";

import { PayAccountsPage } from "@/features/money/pay-accounts-page";

export const metadata: Metadata = { title: "Payment accounts" };

export default function Page() {
  return <PayAccountsPage />;
}
