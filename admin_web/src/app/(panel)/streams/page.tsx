import type { Metadata } from "next";

import { StreamsPage } from "@/features/streams/streams-page";

export const metadata: Metadata = { title: "Streams and cameras" };

export default function Page() {
  return <StreamsPage />;
}
