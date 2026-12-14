import type { EmailSettingsInput, Integrations } from "@/lib/data/types";

/** The same checks as the API (backend/src/modules/integrations/dto), so mistakes show before saving. */
const HOST = /^[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,62}[A-Za-z0-9])?)*$/;
const SENDER = /^(?:[^<>]{1,100} <[^\s<>@]+@[^\s<>@]+\.[^\s<>@]+>|[^\s<>@]+@[^\s<>@]+\.[^\s<>@]+)$/;

/** Mail services people often use: the server and port; the sign-in and password are theirs. */
export const MAIL_PRESETS: { label: string; host: string; port: number; secure: boolean; user?: string; note: string }[] = [
  {
    label: "Gmail",
    host: "smtp.gmail.com",
    port: 587,
    secure: false,
    note: "Sign in with your Gmail address and an app password (Google account, Security, App passwords).",
  },
  { label: "Hostinger", host: "smtp.hostinger.com", port: 465, secure: true, note: "Sign in with the mailbox address and its password." },
  { label: "Brevo", host: "smtp-relay.brevo.com", port: 587, secure: false, note: "Use the SMTP login and key from Brevo (SMTP and API)." },
  { label: "Resend", host: "smtp.resend.com", port: 465, secure: true, user: "resend", note: "The password is a Resend API key." },
  { label: "Zoho", host: "smtp.zoho.com", port: 465, secure: true, note: "Sign in with the mailbox address and an app password." },
];

export interface EmailForm {
  host: string;
  port: string;
  secure: boolean;
  user: string;
  password: string;
  from: string;
}

export const emailForm = (e: Integrations["email"]): EmailForm => ({
  host: e.host,
  port: String(e.port || 587),
  secure: e.secure,
  user: e.user,
  password: "",
  from: e.from,
});

/** True when saving these keeps the password saved on this page (same server and sign-in). */
export function keepsPassword(saved: Integrations["email"], v: Pick<EmailForm, "host" | "user">): boolean {
  return saved.source === "panel" && saved.passwordSet && saved.host === v.host.trim() && saved.user === v.user.trim();
}

/** What's wrong with the form, by field (empty when it can be saved). */
export function emailProblems(saved: Integrations["email"], v: EmailForm): Partial<Record<keyof EmailForm, string>> {
  const out: Partial<Record<keyof EmailForm, string>> = {};
  const port = Number(v.port);
  if (!HOST.test(v.host.trim())) out.host = "Give the mail server name, like smtp.gmail.com";
  if (!Number.isInteger(port) || port < 1 || port > 65535) out.port = "A port number, usually 587 or 465";
  if (!SENDER.test(v.from.trim())) out.from = "An email address, or Name <address>";
  if (v.user.trim() && !v.password && !keepsPassword(saved, v)) out.password = "Give the password for this sign-in";
  return out;
}

/** The form as the API takes it: a left-out password keeps the saved one. */
export function emailInput(v: EmailForm): EmailSettingsInput {
  return {
    host: v.host.trim(),
    port: Number(v.port),
    secure: v.secure,
    user: v.user.trim(),
    ...(v.password ? { password: v.password } : {}),
    from: v.from.trim(),
  };
}

/** A Firebase service account key file, read in the browser to show what it is before saving. */
export function readKeyFile(text: string): { projectId: string; clientEmail: string } | { error: string } {
  const t = text.trim();
  if (!t) return { error: "Choose the key file, or paste its text" };
  let sa: unknown;
  try {
    sa = JSON.parse(t.startsWith("{") ? t : atob(t));
  } catch {
    return { error: "That isn't a JSON key file" };
  }
  const o = (sa ?? {}) as Record<string, unknown>;
  if (o.type !== undefined && o.type !== "service_account") return { error: "That's not a service account key" };
  if (typeof o.project_id !== "string" || typeof o.client_email !== "string" || typeof o.private_key !== "string" || !o.private_key)
    return { error: "It needs project_id, client_email and private_key: download a new key from Firebase" };
  return { projectId: o.project_id, clientEmail: o.client_email };
}

/** True when saving keeps the Facebook app secret saved on this page (same app). */
export function keepsSecret(saved: Integrations["facebook"], appId: string): boolean {
  return saved.source === "panel" && saved.secretSet && saved.appId === appId.trim();
}

export const APP_ID = /^\d{5,25}$/;
