# integrations

The admin panel's **Integrations** page: the platform owner sets the keys of the outside services
here instead of in the server's `.env`. New with the API: Supabase kept them in its dashboard
(Authentication → SMTP settings) and in its Edge Functions' secrets (`push-send`, `fb-oauth`).

| Service            | What the owner gives                                      | Used by                                                                   |
| ------------------ | --------------------------------------------------------- | ------------------------------------------------------------------------- |
| Email              | SMTP server, port, TLS, sign-in name and password, sender | `MailService` (sign-in codes and every other email)                       |
| Push notifications | the Firebase service account key file (JSON)              | `NotificationsConfig.fcmAccount` → `FcmClient` (phones)                   |
| Facebook           | the Meta app's id and secret                              | `FacebookConfig.appId/appSecret` → Facebook Login (`fb-oauth.service.ts`) |

Web push needs nothing here: its key pair is made and kept in the database (`vapid-keys.service.ts`).

| File                         | What                                                                                     |
| ---------------------------- | ---------------------------------------------------------------------------------------- |
| `integrations.controller.ts` | `/v1/admin/integrations`: see, save, remove and test                                     |
| `integrations.service.ts`    | the rules; loads the saved keys at start and after every change, and hands them out      |
| `integration-checks.ts`      | the test buttons' outside calls (one email, a Google sign-in, a Facebook app token)      |
| `integrations.repository.ts` | SQL: `integrations_private.settings`, one sealed row per service                         |
| `secret-box.ts`              | AES-256-GCM sealing, key from `SETTINGS_KEY` (default: derived from `JWT_ACCESS_SECRET`) |
| `dto/integrations.dto.ts`    | what each form accepts                                                                   |

## Endpoints

All of them: platform `IntegrationsManage` (the owner only).

| Method and path                             | What                                                                                        |
| ------------------------------------------- | ------------------------------------------------------------------------------------------- |
| `GET /v1/admin/integrations`                | each service: where its keys come from (`panel`, `server`, `none`) and the non-secret parts |
| `PUT /v1/admin/integrations/email`          | `{host, port, secure, user, password?, from}`                                               |
| `PUT /v1/admin/integrations/push`           | `{serviceAccount}`: the key file's text (or that text in base64)                            |
| `PUT /v1/admin/integrations/facebook`       | `{appId, appSecret?}`                                                                       |
| `DELETE /v1/admin/integrations/:kind`       | forget the page's keys for `email`, `push` or `facebook`: the server's `.env` applies again |
| `POST /v1/admin/integrations/email/test`    | `{to?}`: one test email (default: to the signed-in owner)                                   |
| `POST /v1/admin/integrations/push/test`     | signs in to Google with the key (sends nothing to phones)                                   |
| `POST /v1/admin/integrations/facebook/test` | asks Facebook for the app's token                                                           |

The tests answer `200 {ok, error?}`; `error` is the outside service's reason, with the secret taken out.

## Rules

- Secrets never leave the API: the view says only `passwordSet` / `secretSet`, the audit log
  (`integrations.save`, `integrations.clear`) only what changed without the secret.
- A left-out password (or app secret) keeps the saved one, for the same account (host and user)
  or the same app id only; another account needs its own.
- The page wins over `.env` (`MAIL_DRIVER`, `SMTP_*`, `FCM_SERVICE_ACCOUNT`, `FB_APP_ID`,
  `FB_APP_SECRET`); removing a service's keys goes back to `.env`. Changes apply at once, no restart
  (the API runs as one process).
- Changing `JWT_ACCESS_SECRET` or `SETTINGS_KEY` makes the saved keys unreadable: the API starts
  without them (a warning in the log) and the owner enters them again. A database backup alone
  doesn't give the keys away.
