import { describe, expect, it } from "vitest";

import type { Integrations } from "@/lib/data/types";

import { emailForm, emailInput, emailProblems, keepsPassword, keepsSecret, readKeyFile } from "./forms";

const none: Integrations["email"] = { source: "none", host: "", port: 587, secure: false, user: "", from: "", passwordSet: false, updatedAt: null };
const saved: Integrations["email"] = {
  source: "panel",
  host: "smtp.gmail.com",
  port: 587,
  secure: false,
  user: "club@gmail.com",
  from: "Club <club@gmail.com>",
  passwordSet: true,
  updatedAt: "2026-12-14T16:00:00Z",
};

describe("integrations forms", () => {
  it("asks for what the API would refuse", () => {
    expect(emailProblems(none, { ...emailForm(none), host: "smtp gmail", port: "0", from: "Club", user: "a@b.co" })).toEqual({
      host: "Give the mail server name, like smtp.gmail.com",
      port: "A port number, usually 587 or 465",
      from: "An email address, or Name <address>",
      password: "Give the password for this sign-in",
    });
    expect(emailProblems(none, { host: "smtp.gmail.com", port: "587", secure: false, user: "a@b.co", password: "p", from: "a@b.co" })).toEqual({});
    // A server without sign-in needs no password.
    expect(emailProblems(none, { host: "mail.local", port: "25", secure: false, user: "", password: "", from: "Club <a@b.co>" })).toEqual({});
  });

  it("keeps the saved password for the same server and sign-in only", () => {
    const v = emailForm(saved);
    expect(v.password).toBe("");
    expect(keepsPassword(saved, v)).toBe(true);
    expect(emailProblems(saved, v)).toEqual({});
    expect(emailInput(v)).toEqual({ host: "smtp.gmail.com", port: 587, secure: false, user: "club@gmail.com", from: "Club <club@gmail.com>" });
    expect(keepsPassword(saved, { ...v, user: "other@gmail.com" })).toBe(false);
    expect(emailProblems(saved, { ...v, host: "smtp.zoho.com" }).password).toBeDefined();
    expect(keepsPassword({ ...saved, source: "server" }, v)).toBe(false);
    expect(emailInput({ ...v, password: "new", host: " smtp.gmail.com " })).toMatchObject({ host: "smtp.gmail.com", password: "new" });
  });

  it("reads a Firebase key file, or says what's wrong with it", () => {
    const key = JSON.stringify({
      type: "service_account",
      project_id: "club-app",
      client_email: "push@club-app.iam.gserviceaccount.com",
      private_key: "-----BEGIN PRIVATE KEY-----\n...",
    });
    expect(readKeyFile(key)).toEqual({ projectId: "club-app", clientEmail: "push@club-app.iam.gserviceaccount.com" });
    expect(readKeyFile(btoa(key))).toEqual({ projectId: "club-app", clientEmail: "push@club-app.iam.gserviceaccount.com" });
    expect(readKeyFile("")).toEqual({ error: "Choose the key file, or paste its text" });
    expect(readKeyFile("{not json")).toEqual({ error: "That isn't a JSON key file" });
    expect(readKeyFile(JSON.stringify({ type: "authorized_user" }))).toEqual({ error: "That's not a service account key" });
    expect(readKeyFile(JSON.stringify({ project_id: "x" }))).toMatchObject({ error: expect.stringContaining("private_key") });
  });

  it("keeps the Facebook secret for the same app only", () => {
    const fb: Integrations["facebook"] = { source: "panel", appId: "123456", secretSet: true, redirectUrl: "", updatedAt: null };
    expect(keepsSecret(fb, "123456")).toBe(true);
    expect(keepsSecret(fb, "654321")).toBe(false);
    expect(keepsSecret({ ...fb, source: "server" }, "123456")).toBe(false);
  });
});
