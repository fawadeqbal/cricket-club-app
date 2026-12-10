import { Suspense } from "react";

import { AppShell } from "@/components/layout/app-shell";
import { PanelGate } from "@/features/auth/gate";

export default function PanelLayout({ children }: { children: React.ReactNode }) {
  return (
    <PanelGate>
      <AppShell>
        <Suspense>{children}</Suspense>
      </AppShell>
    </PanelGate>
  );
}
