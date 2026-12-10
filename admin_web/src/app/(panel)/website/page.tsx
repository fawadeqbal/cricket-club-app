import type { Metadata } from "next";

import { WebsitePage } from "@/features/website/website-page";

export const metadata: Metadata = { title: "Website and download" };

export default function Page() {
  return <WebsitePage />;
}
