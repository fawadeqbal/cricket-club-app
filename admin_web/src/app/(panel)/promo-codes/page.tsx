import type { Metadata } from "next";

import { PromosPage } from "@/features/promos/promos-page";

export const metadata: Metadata = { title: "Promo codes" };

export default function Page() {
  return <PromosPage />;
}
