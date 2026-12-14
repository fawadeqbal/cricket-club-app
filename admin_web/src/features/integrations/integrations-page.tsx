"use client";

import { useQuery, useQueryClient } from "@tanstack/react-query";
import { BellRing, CheckCircle2, CircleAlert, FileJson, Mail, Send, Server, Share2, Trash2, XCircle } from "lucide-react";
import * as React from "react";

import { CopyButton, Time } from "@/components/common/bits";
import { useConfirm } from "@/components/common/confirm";
import { DescriptionList, ErrorState, PageHeader } from "@/components/common/page";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardBody, CardFooter, CardHeader } from "@/components/ui/card";
import { Skeleton, Switch } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input, Textarea } from "@/components/ui/input";
import { useAction } from "@/hooks/use-action";
import { useMe } from "@/lib/auth";
import { backend, keys } from "@/lib/data/api";
import type { IntegrationsBackend } from "@/lib/data/backend";
import type { CheckResult, IntegrationKind, Integrations, IntegrationSource } from "@/lib/data/types";

import { APP_ID, type EmailForm, emailForm, emailInput, emailProblems, keepsPassword, keepsSecret, MAIL_PRESETS, readKeyFile } from "./forms";

/** The owner's keys for email, push notifications and Facebook, kept (sealed) by the API. */
export function IntegrationsPage() {
  const { data: me } = useMe();
  const api = backend().integrations;
  return (
    <div className="space-y-5">
      <PageHeader
        title="Integrations"
        description="The keys the server uses to send email, send notifications to phones, and connect Facebook. They are stored encrypted on the server and never shown again."
      />
      {!api ? (
        <Card className="max-w-3xl">
          <CardBody className="text-sm text-text-2">
            The panel is on Supabase, which keeps these in its own dashboard. Once the panel runs on the new server, set them here.
          </CardBody>
        </Card>
      ) : !me ? (
        <Skeleton className="h-96 max-w-3xl rounded-xl" />
      ) : me.role !== "owner" ? (
        <Card className="max-w-3xl">
          <CardBody className="text-sm text-text-2">Only an owner can see and change these.</CardBody>
        </Card>
      ) : (
        <Loaded api={api} />
      )}
    </div>
  );
}

function Loaded({ api }: { api: IntegrationsBackend }) {
  const q = useQuery({ queryKey: keys.integrations, queryFn: () => api.get() });
  if (q.error) return <ErrorState error={q.error} onRetry={() => void q.refetch()} />;
  if (!q.data) return <Skeleton className="h-96 max-w-3xl rounded-xl" />;
  // Each card is keyed by what is saved: a save (or a change elsewhere) starts a fresh draft.
  return (
    <div className="grid max-w-3xl gap-5">
      <EmailCard key={JSON.stringify(q.data.email)} api={api} saved={q.data.email} />
      <PushCard key={JSON.stringify(q.data.push)} api={api} saved={q.data.push} />
      <FacebookCard key={JSON.stringify(q.data.facebook)} api={api} saved={q.data.facebook} />
    </div>
  );
}

// ───────────────────────────────────────────────────────────── shared bits

const SOURCE: Record<IntegrationSource, { tone: "ok" | "info" | "warn"; label: string; icon: React.ReactNode }> = {
  panel: { tone: "ok", label: "Set here", icon: <CheckCircle2 /> },
  server: { tone: "info", label: "From the server's settings", icon: <Server /> },
  none: { tone: "warn", label: "Not set up", icon: <CircleAlert /> },
};

function SourceBadge({ source }: { source: IntegrationSource }) {
  const s = SOURCE[source];
  return (
    <Badge tone={s.tone}>
      {s.icon} {s.label}
    </Badge>
  );
}

function Title({ icon, text, source }: { icon: React.ReactNode; text: string; source: IntegrationSource }) {
  return (
    <span className="flex flex-wrap items-center gap-2">
      <span className="flex items-center gap-2 [&_svg]:size-4 [&_svg]:text-muted">
        {icon} {text}
      </span>
      <SourceBadge source={source} />
    </span>
  );
}

function Changed({ at }: { at: string | null }) {
  return at ? (
    <>
      Saved <Time iso={at} />.{" "}
    </>
  ) : null;
}

/** A save, test and remove for one service, refreshing the page and the audit log. */
function useIntegration(kind: IntegrationKind, label: string) {
  const qc = useQueryClient();
  const confirm = useConfirm();
  const api = backend().integrations!;
  const put = (r: Integrations) => qc.setQueryData(keys.integrations, r);
  const test = useAction((to?: string) => api.test(kind, to));
  const remove = async () => {
    await confirm({
      title: `Remove the ${label.toLowerCase()} settings saved here?`,
      description: "The server's own settings (its .env file) apply again. If it has none, this stops working until you set it again.",
      confirmLabel: "Remove",
      tone: "danger",
      action: async () => {
        put(await api.remove(kind));
        await qc.invalidateQueries({ queryKey: keys.audit });
      },
    });
  };
  return { put, test, remove };
}

function TestResult({ result, okText }: { result: CheckResult | undefined; okText: string }) {
  if (!result) return null;
  return result.ok ? (
    <p className="flex items-start gap-1.5 text-sm text-ok">
      <CheckCircle2 className="mt-0.5 size-4 shrink-0" /> {okText}
    </p>
  ) : (
    <p className="flex items-start gap-1.5 text-sm text-bad">
      <XCircle className="mt-0.5 size-4 shrink-0" /> <span className="break-words">Didn&apos;t work: {result.error ?? "no reason given"}</span>
    </p>
  );
}

// ──────────────────────────────────────────────────────────────────── email

function EmailCard({ api, saved }: { api: IntegrationsBackend; saved: Integrations["email"] }) {
  const { data: me } = useMe();
  const [v, setV] = React.useState<EmailForm>(() => emailForm(saved));
  const [note, setNote] = React.useState("");
  const { put, test, remove } = useIntegration("email", "Email");
  const save = useAction((x: EmailForm) => api.saveEmail(emailInput(x)), {
    success: "Email settings saved",
    invalidate: [keys.audit],
    onSuccess: (r) => put(r),
  });
  const set = (p: Partial<EmailForm>) => setV((cur) => ({ ...cur, ...p }));
  const problems = emailProblems(saved, v);
  const dirty = JSON.stringify(v) !== JSON.stringify(emailForm(saved));
  const bad = Object.keys(problems).length > 0;
  const keeps = keepsPassword(saved, v);

  return (
    <Card>
      <CardHeader
        title={<Title icon={<Mail />} text="Email" source={saved.source} />}
        description={
          <>
            <Changed at={saved.updatedAt} />
            Sign-in codes and every other email go out through this mail server.
            {saved.source === "server" && " It uses the server's settings now; saving here replaces them."}
          </>
        }
      />
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (!bad) save.mutate(v);
        }}
      >
        <CardBody className="space-y-4">
          <div className="flex flex-wrap items-center gap-1.5 text-xs text-muted">
            Fill in for:
            {MAIL_PRESETS.map((p) => (
              <Button
                key={p.label}
                type="button"
                size="xs"
                onClick={() => {
                  set({ host: p.host, port: String(p.port), secure: p.secure, ...(p.user ? { user: p.user } : {}) });
                  setNote(p.note);
                }}
              >
                {p.label}
              </Button>
            ))}
          </div>
          {note && <p className="rounded-lg bg-info-soft px-3 py-2 text-xs text-info">{note}</p>}
          <div className="grid items-start gap-4 sm:grid-cols-[1fr_7rem]">
            <Field label="Mail server" error={v.host && problems.host ? problems.host : undefined}>
              <Input value={v.host} onChange={(e) => set({ host: e.target.value })} placeholder="smtp.gmail.com" autoComplete="off" spellCheck={false} />
            </Field>
            <Field label="Port" error={problems.port}>
              <Input value={v.port} onChange={(e) => set({ port: e.target.value.replace(/\D/g, "") })} inputMode="numeric" placeholder="587" />
            </Field>
          </div>
          <label className="flex items-center gap-2.5 text-sm text-text-2">
            <Switch checked={v.secure} onCheckedChange={(secure) => set({ secure })} />
            Encrypted from the start (port 465). Off for port 587, which switches to encryption itself.
          </label>
          <div className="grid items-start gap-4 sm:grid-cols-2">
            <Field label="Sign-in" optional hint="Usually the email address. Leave empty if the server needs no sign-in.">
              <Input value={v.user} onChange={(e) => set({ user: e.target.value })} autoComplete="off" spellCheck={false} placeholder="you@gmail.com" />
            </Field>
            <Field label="Password" error={problems.password} hint={keeps ? "Saved. Leave empty to keep it." : undefined}>
              <Input
                type="password"
                value={v.password}
                onChange={(e) => set({ password: e.target.value })}
                autoComplete="new-password"
                placeholder={keeps ? "••••••••" : ""}
                disabled={!v.user.trim()}
              />
            </Field>
          </div>
          <Field label="Sender" hint="An address your mail service lets you send from." error={v.from && problems.from ? problems.from : undefined}>
            <Input value={v.from} onChange={(e) => set({ from: e.target.value })} placeholder="Cricket Club Manager <you@gmail.com>" spellCheck={false} />
          </Field>
          <TestResult result={test.data} okText={`Sent. Look for it in ${test.variables ?? me?.email ?? "your inbox"} (and the spam folder).`} />
        </CardBody>
        <Footer
          canRemove={saved.source === "panel"}
          onRemove={remove}
          test={{
            label: "Send a test email",
            icon: <Send />,
            disabled: dirty || saved.source === "none",
            pending: test.isPending,
            run: () => test.mutate(undefined),
          }}
          onUndo={() => setV(emailForm(saved))}
          dirty={dirty}
          bad={bad}
          saving={save.isPending}
        />
      </form>
    </Card>
  );
}

// ───────────────────────────────────────────────────────────────────── push

function PushCard({ api, saved }: { api: IntegrationsBackend; saved: Integrations["push"] }) {
  const [text, setText] = React.useState("");
  const [fileName, setFileName] = React.useState("");
  const [paste, setPaste] = React.useState(false);
  const fileRef = React.useRef<HTMLInputElement>(null);
  const { put, test, remove } = useIntegration("push", "Push notification");
  const save = useAction((x: string) => api.savePush(x), {
    success: "Push notification key saved",
    invalidate: [keys.audit],
    onSuccess: (r) => put(r),
  });
  const read = text ? readKeyFile(text) : null;

  return (
    <Card>
      <CardHeader
        title={<Title icon={<BellRing />} text="Push notifications" source={saved.source} />}
        description={
          <>
            <Changed at={saved.updatedAt} />
            Sends notifications to phones through Firebase. Notifications in web browsers need nothing here.
          </>
        }
      />
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (read && "projectId" in read) save.mutate(text);
        }}
      >
        <CardBody className="space-y-4">
          {saved.source !== "none" && (
            <DescriptionList
              columns={2}
              items={[
                { label: "Firebase project", value: <span className="font-mono text-xs">{saved.projectId}</span> },
                { label: "Service account", value: <span className="font-mono text-xs break-all">{saved.clientEmail}</span> },
              ]}
            />
          )}
          <div className="space-y-2">
            <p className="text-sm text-text-2">
              {saved.source === "none" ? "Add" : "Replace it with"} the service account key: in the Firebase console, open Project settings, then Service
              accounts, then Generate new private key. A .json file downloads.
            </p>
            <div className="flex flex-wrap items-center gap-2">
              <input
                ref={fileRef}
                type="file"
                accept=".json,application/json"
                className="hidden"
                onChange={async (e) => {
                  const f = e.target.files?.[0];
                  e.target.value = "";
                  if (!f) return;
                  setFileName(f.name);
                  setPaste(false);
                  setText(await f.text());
                }}
              />
              <Button type="button" size="sm" onClick={() => fileRef.current?.click()}>
                <FileJson /> Choose the key file
              </Button>
              <Button
                type="button"
                size="sm"
                variant="ghost"
                onClick={() => {
                  setPaste((p) => !p);
                  setFileName("");
                  setText("");
                }}
              >
                {paste ? "Choose a file instead" : "Paste its text instead"}
              </Button>
            </div>
            {paste && (
              <Textarea
                rows={5}
                value={text}
                onChange={(e) => setText(e.target.value)}
                placeholder='{ "type": "service_account", "project_id": "…", … }'
                className="font-mono text-xs"
                spellCheck={false}
                aria-label="The key file's text"
              />
            )}
            {read &&
              ("projectId" in read ? (
                <p className="text-sm text-text-2">
                  {fileName && <span className="font-mono text-xs">{fileName}: </span>}
                  project <span className="font-mono text-xs">{read.projectId}</span>, account{" "}
                  <span className="font-mono text-xs break-all">{read.clientEmail}</span>
                </p>
              ) : (
                <p className="text-sm text-bad">{read.error}</p>
              ))}
          </div>
          <TestResult result={test.data} okText="Google accepted the key. Phones will get notifications." />
        </CardBody>
        <Footer
          canRemove={saved.source === "panel"}
          onRemove={remove}
          test={{
            label: "Check the key",
            icon: <CheckCircle2 />,
            disabled: !!text || saved.source === "none",
            pending: test.isPending,
            run: () => test.mutate(undefined),
          }}
          onUndo={() => {
            setText("");
            setFileName("");
          }}
          dirty={!!text}
          bad={!read || !("projectId" in read)}
          saving={save.isPending}
        />
      </form>
    </Card>
  );
}

// ───────────────────────────────────────────────────────────────── facebook

function FacebookCard({ api, saved }: { api: IntegrationsBackend; saved: Integrations["facebook"] }) {
  const [appId, setAppId] = React.useState(saved.appId);
  const [secret, setSecret] = React.useState("");
  const { put, test, remove } = useIntegration("facebook", "Facebook");
  const save = useAction((x: { appId: string; appSecret?: string }) => api.saveFacebook(x), {
    success: "Facebook app saved",
    invalidate: [keys.audit],
    onSuccess: (r) => put(r),
  });
  const keeps = keepsSecret(saved, appId);
  const badId = !APP_ID.test(appId.trim());
  const needSecret = !secret.trim() && !keeps;
  const dirty = appId !== saved.appId || !!secret;

  return (
    <Card>
      <CardHeader
        title={<Title icon={<Share2 />} text="Facebook" source={saved.source} />}
        description={
          <>
            <Changed at={saved.updatedAt} />
            Lets clubs connect their Facebook pages and go live on them.
          </>
        }
      />
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (!badId && !needSecret) save.mutate({ appId: appId.trim(), ...(secret.trim() ? { appSecret: secret.trim() } : {}) });
        }}
      >
        <CardBody className="space-y-4">
          <p className="text-sm text-text-2">From Meta for Developers: open your app, then App settings, then Basic.</p>
          <div className="grid items-start gap-4 sm:grid-cols-2">
            <Field label="App ID" error={badId ? "The App ID is a number" : undefined}>
              <Input value={appId} onChange={(e) => setAppId(e.target.value.trim())} inputMode="numeric" className="font-mono text-xs" />
            </Field>
            <Field
              label="App secret"
              hint={keeps ? "Saved. Leave empty to keep it." : undefined}
              error={dirty && needSecret ? "Give the app secret" : undefined}
            >
              <Input
                type="password"
                value={secret}
                onChange={(e) => setSecret(e.target.value)}
                autoComplete="new-password"
                placeholder={keeps ? "••••••••" : ""}
              />
            </Field>
          </div>
          <div className="rounded-lg border border-line px-3 py-2.5 text-sm">
            <p className="text-text-2">
              In the same app, add this address under Facebook Login, Settings, <span className="font-medium text-text">Valid OAuth Redirect URIs</span>:
            </p>
            <p className="mt-1.5 flex items-center gap-2">
              <span className="font-mono text-xs break-all">{saved.redirectUrl}</span>
              <CopyButton value={saved.redirectUrl} label="Address copied" title="Copy the address" />
            </p>
          </div>
          <TestResult result={test.data} okText="Facebook accepted the app. Clubs can connect their pages." />
        </CardBody>
        <Footer
          canRemove={saved.source === "panel"}
          onRemove={remove}
          test={{
            label: "Check the app",
            icon: <CheckCircle2 />,
            disabled: dirty || saved.source === "none",
            pending: test.isPending,
            run: () => test.mutate(undefined),
          }}
          onUndo={() => {
            setAppId(saved.appId);
            setSecret("");
          }}
          dirty={dirty}
          bad={badId || needSecret}
          saving={save.isPending}
        />
      </form>
    </Card>
  );
}

// ─────────────────────────────────────────────────────────────────── footer

function Footer({
  canRemove,
  onRemove,
  test,
  onUndo,
  dirty,
  bad,
  saving,
}: {
  canRemove: boolean;
  onRemove: () => void;
  test: { label: string; icon: React.ReactNode; disabled: boolean; pending: boolean; run: () => void };
  onUndo: () => void;
  dirty: boolean;
  bad: boolean;
  saving: boolean;
}) {
  return (
    <CardFooter className="flex-wrap">
      {canRemove && (
        <Button type="button" variant="danger-ghost" size="sm" onClick={onRemove} className="mr-auto">
          <Trash2 /> Remove
        </Button>
      )}
      <Button type="button" size="sm" disabled={test.disabled} loading={test.pending} onClick={test.run}>
        {test.icon} {test.label}
      </Button>
      <Button type="button" size="sm" disabled={!dirty} onClick={onUndo}>
        Undo
      </Button>
      <Button type="submit" size="sm" variant="primary" disabled={!dirty || bad} loading={saving}>
        Save
      </Button>
    </CardFooter>
  );
}
