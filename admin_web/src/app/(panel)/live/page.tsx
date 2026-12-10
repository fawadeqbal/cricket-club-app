import type { Metadata } from "next";

import { LivePage } from "@/features/live/live-page";

export const metadata: Metadata = { title: "Live now" };

export default function Page() {
  return <LivePage />;
}
