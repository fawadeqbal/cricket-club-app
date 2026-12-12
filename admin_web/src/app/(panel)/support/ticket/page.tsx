import type { Metadata } from "next";

import { TicketPage } from "@/features/support/ticket-page";

export const metadata: Metadata = { title: "Support ticket" };

export default function Page() {
  return <TicketPage />;
}
