import { Suspense } from "react";

import { AppShell } from "@/components/layout/app-shell";

export default function PanelLayout({ children }: { children: React.ReactNode }) {
  return (
    <AppShell>
      <Suspense>{children}</Suspense>
    </AppShell>
  );
}
