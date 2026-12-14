import { vi } from 'vitest';
import type { AppConfig } from '../../config/app-config.js';
import type { Db } from '../../database/database.types.js';
import type { MailService } from '../../infra/mail/mail.service.js';
import type { AuthUser } from '../access/auth-user.js';
import type { FacebookConfig } from '../facebook/facebook.config.js';
import type { NotificationsConfig } from '../notifications/notifications.config.js';
import type { AdminLogRepository } from '../platform/admin-log.repository.js';
import type { IntegrationChecks } from './integration-checks.js';
import type { IntegrationsRepository } from './integrations.repository.js';
import { IntegrationsService } from './integrations.service.js';

const SERVER_ENV = {
  JWT_ACCESS_SECRET: 'a-server-secret-that-is-long-enough-0123456789',
  MAIL_DRIVER: 'smtp',
  SMTP_HOST: 'smtp.server.example.com',
  SMTP_PORT: 465,
  SMTP_SECURE: true,
  SMTP_USER: 'club@example.com',
  SMTP_PASS: 'env-pass',
  MAIL_FROM: 'Club <club@example.com>',
};

/** The service with the server's .env settings and nothing saved on the page. */
function make(env: Record<string, unknown>) {
  const mail = { useSmtp: vi.fn() };
  const notifications = {
    envFcmAccount: {
      project_id: 'env-project',
      client_email: 'push@env-project.iam.gserviceaccount.com',
      private_key: 'ENV PRIVATE KEY',
    },
    useFcmAccount: vi.fn(),
  };
  const facebook = {
    envApp: { appId: '42424242', appSecret: 'env-fb-secret' },
    redirectUrl: 'https://api.example.com/v1/facebook/oauth',
    useApp: vi.fn(),
  };
  const checks = { email: vi.fn().mockResolvedValue({ ok: true }) };
  const service = new IntegrationsService(
    { all: () => Promise.resolve([]) } as unknown as IntegrationsRepository,
    { get: (key: string) => env[key] } as unknown as AppConfig,
    mail as unknown as MailService,
    notifications as unknown as NotificationsConfig,
    facebook as unknown as FacebookConfig,
    checks as unknown as IntegrationChecks,
    {} as AdminLogRepository,
    {} as Db,
  );
  return { service, mail, notifications, facebook, checks };
}

describe('IntegrationsService with only the server .env', () => {
  it("shows the .env settings as the server's, without their secrets", async () => {
    const { service, mail, notifications, facebook } = make(SERVER_ENV);
    await service.reload();
    // An empty page hands nothing out: the .env settings stay in charge.
    expect(mail.useSmtp).not.toHaveBeenCalled();
    expect(notifications.useFcmAccount).not.toHaveBeenCalled();
    expect(facebook.useApp).not.toHaveBeenCalled();

    const view = service.view();
    expect(view).toEqual({
      email: {
        source: 'server',
        host: 'smtp.server.example.com',
        port: 465,
        secure: true,
        user: 'club@example.com',
        from: 'Club <club@example.com>',
        passwordSet: true,
        updatedAt: null,
      },
      push: {
        source: 'server',
        projectId: 'env-project',
        clientEmail: 'push@env-project.iam.gserviceaccount.com',
        updatedAt: null,
      },
      facebook: {
        source: 'server',
        appId: '42424242',
        secretSet: true,
        redirectUrl: 'https://api.example.com/v1/facebook/oauth',
        updatedAt: null,
      },
    });
    const text = JSON.stringify(view);
    for (const secret of ['env-pass', 'ENV PRIVATE KEY', 'env-fb-secret'])
      expect(text).not.toContain(secret);
  });

  it('counts SMTP_* only when MAIL_DRIVER is smtp', () => {
    const { service } = make({ ...SERVER_ENV, MAIL_DRIVER: 'log' });
    expect(service.view().email).toMatchObject({
      source: 'none',
      host: '',
      passwordSet: false,
    });
  });

  it("tests the server's SMTP settings when the page has none", async () => {
    const { service, checks } = make(SERVER_ENV);
    const user = { id: 'u1', email: 'owner@example.com' } as AuthUser;
    await expect(service.testEmail(user, {})).resolves.toEqual({ ok: true });
    expect(checks.email).toHaveBeenCalledWith(
      {
        host: 'smtp.server.example.com',
        port: 465,
        secure: true,
        user: 'club@example.com',
        password: 'env-pass',
        from: 'Club <club@example.com>',
      },
      'owner@example.com',
    );
  });
});
