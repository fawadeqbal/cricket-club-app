"use client";

import { useQueryClient } from "@tanstack/react-query";
import { KeyRound, LogOut, Mail, ShieldAlert } from "lucide-react";
import * as React from "react";

import { AppLogo } from "@/components/common/logo";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Skeleton } from "@/components/ui/controls";
import { Field } from "@/components/ui/field";
import { Input } from "@/components/ui/input";
import { useSession, useSignOut } from "@/lib/auth";
import { hasSupabase, supabase } from "@/lib/supabase";

function AuthFrame({ children }: { children: React.ReactNode }) {
  return (
    <div className="relative flex min-h-dvh items-center justify-center overflow-hidden px-4 py-10">
      <div aria-hidden className="pointer-events-none absolute -top-40 left-1/2 h-96 w-[48rem] -translate-x-1/2 rounded-full bg-primary/15 blur-3xl" />
      <div className="relative w-full max-w-sm">
        <div className="mb-6 flex items-center justify-center gap-2.5">
          <AppLogo className="size-10" />
          <div className="leading-tight">
            <p className="font-semibold text-text">Cricket Club Manager</p>
            <p className="text-xs text-muted">Admin · staff only</p>
          </div>
        </div>
        {children}
      </div>
    </div>
  );
}

/** Shows the panel to platform admins; everyone else gets sign-in or "no access". */
export function PanelGate({ children }: { children: React.ReactNode }) {
  const q = useSession();
  const qc = useQueryClient();

  React.useEffect(() => {
    if (!hasSupabase) return;
    const { data } = supabase().auth.onAuthStateChange((e) => {
      if (e === "SIGNED_IN" || e === "SIGNED_OUT") void qc.invalidateQueries({ queryKey: ["session"] });
    });
    return () => data.subscription.unsubscribe();
  }, [qc]);

  if (q.isLoading)
    return (
      <div className="flex min-h-dvh items-center justify-center">
        <Skeleton className="h-10 w-48" />
      </div>
    );
  if (q.error)
    return (
      <AuthFrame>
        <Card className="p-6 text-sm text-bad">Couldn’t reach the server: {(q.error as Error).message}</Card>
      </AuthFrame>
    );
  if (q.data?.kind === "signedOut")
    return (
      <AuthFrame>
        <SignIn />
      </AuthFrame>
    );
  if (q.data?.kind === "notAdmin")
    return (
      <AuthFrame>
        <NoAccess email={q.data.email} />
      </AuthFrame>
    );
  return <>{children}</>;
}

function NoAccess({ email }: { email: string }) {
  const signOut = useSignOut();
  return (
    <Card className="p-6">
      <div className="mb-3 flex size-10 items-center justify-center rounded-full bg-warn-soft text-warn">
        <ShieldAlert className="size-5" />
      </div>
      <h1 className="text-lg font-semibold text-text">No admin access</h1>
      <p className="mt-1 text-sm text-muted">
        <span className="font-medium text-text-2">{email}</span> is signed in but isn’t an admin. Ask an owner to add you under Team → Admins.
      </p>
      <Button className="mt-5 w-full" onClick={() => void signOut()}>
        <LogOut /> Use a different account
      </Button>
    </Card>
  );
}

/** E-mail, then the 6-digit code Supabase sends (same sign-in as the app). */
function SignIn() {
  const [step, setStep] = React.useState<"email" | "code">("email");
  const [email, setEmail] = React.useState("");
  const [code, setCode] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);
  const qc = useQueryClient();

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const db = supabase();
    const r =
      step === "email"
        ? await db.auth.signInWithOtp({ email: email.trim(), options: { shouldCreateUser: false } })
        : await db.auth.verifyOtp({ email: email.trim(), token: code.replace(/\s/g, ""), type: "email" });
    setBusy(false);
    if (r.error)
      return setError(
        step === "email" && r.error.message.includes("Signups not allowed") ? "No account with this e-mail. Sign in once in the app first." : r.error.message,
      );
    if (step === "email") setStep("code");
    else await qc.invalidateQueries({ queryKey: ["session"] });
  };

  return (
    <Card className="p-6">
      <h1 className="text-lg font-semibold text-text">{step === "email" ? "Sign in" : "Check your e-mail"}</h1>
      <p className="mt-1 text-sm text-muted">{step === "email" ? "We’ll e-mail you a sign-in code." : `Enter the code we sent to ${email}.`}</p>
      <form onSubmit={submit} className="mt-5 space-y-4">
        {step === "email" ? (
          <Field label="E-mail">
            <Input leading={<Mail />} type="email" autoComplete="username" required value={email} onChange={(e) => setEmail(e.target.value)} autoFocus />
          </Field>
        ) : (
          <Field label="Code">
            <Input
              leading={<KeyRound />}
              inputMode="numeric"
              autoComplete="one-time-code"
              required
              value={code}
              onChange={(e) => setCode(e.target.value)}
              autoFocus
              placeholder="123456"
              className="font-mono tracking-widest"
            />
          </Field>
        )}
        {error && (
          <p role="alert" className="rounded-lg bg-bad-soft px-3 py-2 text-sm text-bad">
            {error}
          </p>
        )}
        <Button type="submit" variant="primary" size="lg" className="w-full" loading={busy}>
          {step === "email" ? "Send code" : "Sign in"}
        </Button>
        {step === "code" && (
          <Button
            variant="ghost"
            size="sm"
            className="w-full"
            onClick={() => {
              setStep("email");
              setCode("");
            }}
          >
            Use a different e-mail
          </Button>
        )}
      </form>
    </Card>
  );
}
