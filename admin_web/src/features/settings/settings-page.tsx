"use client";

import { CheckCircle2, Database, LogOut, Monitor, Moon, Sun } from "lucide-react";

import { DescriptionList, PageHeader } from "@/components/common/page";
import { useTheme } from "@/components/theme";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Segmented } from "@/components/ui/controls";
import { useMe, useSignOut } from "@/lib/auth";
import { apiUrl, backendKind, canSwitchBackend, switchBackend } from "@/lib/config";

import { ROLE } from "../admins/admins-page";

/** You, the look, and where the data comes from. */
export function SettingsPage() {
  const { data: me } = useMe();
  const signOut = useSignOut();
  const { mode, setMode } = useTheme();
  const project = (process.env.NEXT_PUBLIC_SUPABASE_URL ?? "").replace(/^https:\/\//, "").replace(/\.supabase\.co\/?$/, "");
  return (
    <div className="space-y-5">
      <PageHeader title="Settings" description="Your account, how the panel looks, and the database it works on." />
      <div className="grid max-w-4xl gap-5 lg:grid-cols-2">
        <Card>
          <CardHeader
            title="Your account"
            actions={
              <Button size="xs" onClick={() => void signOut()}>
                <LogOut /> Sign out
              </Button>
            }
          />
          <CardBody>
            {me && (
              <DescriptionList
                columns={1}
                items={[
                  { label: "Name", value: me.name },
                  { label: "E-mail", value: me.email },
                  { label: "Role", value: <Badge tone={ROLE[me.role].tone}>{ROLE[me.role].label}</Badge> },
                  { label: "You can", value: <span className="whitespace-normal text-text-2">{ROLE[me.role].can}</span> },
                ]}
              />
            )}
          </CardBody>
        </Card>
        <Card>
          <CardHeader title="Look" />
          <CardBody>
            <Segmented
              value={mode}
              onChange={setMode}
              options={[
                {
                  value: "light",
                  label: (
                    <span className="flex items-center gap-1.5">
                      <Sun className="size-3.5" /> Light
                    </span>
                  ),
                },
                {
                  value: "dark",
                  label: (
                    <span className="flex items-center gap-1.5">
                      <Moon className="size-3.5" /> Dark
                    </span>
                  ),
                },
                {
                  value: "system",
                  label: (
                    <span className="flex items-center gap-1.5">
                      <Monitor className="size-3.5" /> System
                    </span>
                  ),
                },
              ]}
            />
            <p className="mt-3 text-xs text-muted">Saved in this browser.</p>
          </CardBody>
        </Card>
        <Card className="lg:col-span-2">
          <CardHeader title="Database" />
          <CardBody className="flex items-start gap-3">
            <span
              className={
                backendKind !== "demo"
                  ? "flex size-9 shrink-0 items-center justify-center rounded-lg bg-ok-soft text-ok"
                  : "flex size-9 shrink-0 items-center justify-center rounded-lg bg-money-soft text-money"
              }
            >
              {backendKind !== "demo" ? <CheckCircle2 className="size-4" /> : <Database className="size-4" />}
            </span>
            <div className="text-sm">
              {backendKind === "api" ? (
                <>
                  <p className="font-medium text-text">Connected to the new API</p>
                  <p className="mt-0.5 text-text-2">
                    <span className="font-mono text-xs">{apiUrl}</span>. Every change here is live in the app straight away, checked by the API&apos;s role
                    rules, and written to the Audit log.
                  </p>
                  {canSwitchBackend && (
                    <Button className="mt-3" size="sm" onClick={() => switchBackend("supabase")}>
                      Go back to Supabase in this browser
                    </Button>
                  )}
                </>
              ) : backendKind === "supabase" ? (
                <>
                  <p className="font-medium text-text">Connected to Supabase</p>
                  <p className="mt-0.5 text-text-2">
                    Project <span className="font-mono text-xs">{project}</span>. Every change here is live in the app straight away, checked by the database
                    rules, and written to the Audit log.
                  </p>
                  {canSwitchBackend && (
                    <Button className="mt-3" size="sm" onClick={() => switchBackend("api")}>
                      Try the new API in this browser
                    </Button>
                  )}
                </>
              ) : (
                <>
                  <p className="font-medium text-text">Sample data</p>
                  <p className="mt-0.5 text-text-2">
                    This build has no Supabase project, so it shows made-up clubs. Changes last until the page is reloaded. Build with NEXT_PUBLIC_SUPABASE_URL
                    and NEXT_PUBLIC_SUPABASE_ANON_KEY to use real data.
                  </p>
                </>
              )}
            </div>
          </CardBody>
        </Card>
      </div>
    </div>
  );
}
