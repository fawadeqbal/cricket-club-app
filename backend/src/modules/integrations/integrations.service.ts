import { createPrivateKey } from 'node:crypto';
import {
  Injectable,
  Logger,
  type OnApplicationBootstrap,
} from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { AppConfig } from '../../config/app-config.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  type SmtpSettings,
  MailService,
} from '../../infra/mail/mail.service.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  type FacebookApp,
  FacebookConfig,
} from '../facebook/facebook.config.js';
import {
  type FcmServiceAccount,
  NotificationsConfig,
  parseServiceAccount,
} from '../notifications/notifications.config.js';
import { AdminLogRepository } from '../platform/admin-log.repository.js';
import type {
  SaveEmailDto,
  SaveFacebookDto,
  SavePushDto,
  TestEmailDto,
} from './dto/integrations.dto.js';
import { type CheckResult, IntegrationChecks } from './integration-checks.js';
import {
  type IntegrationKind,
  IntegrationsRepository,
} from './integrations.repository.js';
import { SecretBox } from './secret-box.js';

/** Where a service's keys come from: this page, the server's .env, or nowhere. */
export type IntegrationSource = 'panel' | 'server' | 'none';

export interface IntegrationsView {
  email: {
    source: IntegrationSource;
    host: string;
    port: number;
    secure: boolean;
    user: string;
    from: string;
    passwordSet: boolean;
    updatedAt: string | null;
  };
  push: {
    source: IntegrationSource;
    projectId: string;
    clientEmail: string;
    updatedAt: string | null;
  };
  facebook: {
    source: IntegrationSource;
    appId: string;
    secretSet: boolean;
    /** Goes in the Meta app's Valid OAuth Redirect URIs. */
    redirectUrl: string;
    updatedAt: string | null;
  };
}

interface Saved<T> {
  value: T;
  updatedAt: Date;
}

interface SavedAll {
  email?: Saved<SmtpSettings>;
  push?: Saved<FcmServiceAccount>;
  facebook?: Saved<FacebookApp>;
}

const LABEL: Record<IntegrationKind, string> = {
  email: 'Email',
  push: 'Push notifications',
  facebook: 'Facebook',
};

/**
 * The Integrations page: the owner's keys for email, push notifications and
 * the Facebook app, sealed in integrations_private.settings. They win over
 * the server's .env settings: loaded at start, and again after every change
 * (this API runs as one process, so no other copy needs telling).
 */
@Injectable()
export class IntegrationsService implements OnApplicationBootstrap {
  private readonly logger = new Logger(IntegrationsService.name);
  private readonly box: SecretBox;
  private saved: SavedAll = {};
  /** Which services were handed the page's keys, so an empty page changes nothing. */
  private readonly applied: Record<IntegrationKind, boolean> = {
    email: false,
    push: false,
    facebook: false,
  };

  constructor(
    private readonly repo: IntegrationsRepository,
    private readonly config: AppConfig,
    private readonly mail: MailService,
    private readonly notifications: NotificationsConfig,
    private readonly facebook: FacebookConfig,
    private readonly checks: IntegrationChecks,
    private readonly log: AdminLogRepository,
    @InjectDb() private readonly db: Db,
  ) {
    this.box = new SecretBox(
      this.config.get('SETTINGS_KEY') ?? this.config.get('JWT_ACCESS_SECRET'),
    );
  }

  async onApplicationBootstrap(): Promise<void> {
    await this.reload();
  }

  /** Reads the saved keys and hands them to mail, push and Facebook. */
  async reload(): Promise<void> {
    const next: SavedAll = {};
    for (const row of await this.repo.all(this.db)) {
      let value: unknown;
      try {
        value = JSON.parse(this.box.open(row.value));
      } catch {
        this.logger.warn(
          `The saved ${LABEL[row.key as IntegrationKind] ?? row.key} keys can't be opened (SETTINGS_KEY or JWT_ACCESS_SECRET changed?): set them again on the Integrations page.`,
        );
        continue;
      }
      if (row.key === 'email')
        next.email = { value: value as SmtpSettings, updatedAt: row.updatedAt };
      else if (row.key === 'push')
        next.push = {
          value: value as FcmServiceAccount,
          updatedAt: row.updatedAt,
        };
      else if (row.key === 'facebook')
        next.facebook = {
          value: value as FacebookApp,
          updatedAt: row.updatedAt,
        };
    }
    this.saved = next;
    if (next.email || this.applied.email) {
      this.mail.useSmtp(next.email?.value ?? null);
      this.applied.email = !!next.email;
    }
    if (next.push || this.applied.push) {
      this.notifications.useFcmAccount(next.push?.value ?? null);
      this.applied.push = !!next.push;
    }
    if (next.facebook || this.applied.facebook) {
      this.facebook.useApp(next.facebook?.value ?? null);
      this.applied.facebook = !!next.facebook;
    }
  }

  view(): IntegrationsView {
    const { email, push, facebook } = this.saved;
    const at = (s?: Saved<unknown>) => s?.updatedAt.toISOString() ?? null;
    const envSmtp = this.envSmtp();
    const mail = email?.value ?? envSmtp;
    const envAccount = this.notifications.envFcmAccount;
    const account = push?.value ?? envAccount;
    const envApp = this.facebook.envApp;
    const app = facebook?.value ?? envApp;
    return {
      email: {
        source: email ? 'panel' : envSmtp ? 'server' : 'none',
        host: mail?.host ?? '',
        port: mail?.port ?? 587,
        secure: mail?.secure ?? false,
        user: mail?.user ?? '',
        from: mail?.from ?? '',
        passwordSet: !!mail?.password,
        updatedAt: at(email),
      },
      push: {
        source: push ? 'panel' : envAccount ? 'server' : 'none',
        projectId: account?.project_id ?? '',
        clientEmail: account?.client_email ?? '',
        updatedAt: at(push),
      },
      facebook: {
        source: facebook ? 'panel' : envApp.appSecret ? 'server' : 'none',
        appId: app.appId,
        secretSet: !!app.appSecret,
        redirectUrl: this.facebook.redirectUrl,
        updatedAt: at(facebook),
      },
    };
  }

  async saveEmail(
    user: AuthUser,
    dto: SaveEmailDto,
  ): Promise<IntegrationsView> {
    // A left-out password keeps the saved one, for the same account only.
    const kept = this.saved.email?.value;
    const password =
      dto.password ||
      (kept && kept.host === dto.host && kept.user === dto.user
        ? kept.password
        : '');
    if (dto.user && !password)
      throw Errors.rule('Give the email password.', 'PASSWORD_REQUIRED');
    const value: SmtpSettings = {
      host: dto.host,
      port: dto.port,
      secure: dto.secure,
      user: dto.user,
      password: dto.user ? password : '',
      from: dto.from,
    };
    return this.store(
      user,
      'email',
      value,
      `${dto.host}:${dto.port}${dto.user ? `, signing in as ${dto.user}` : ''}, sender ${dto.from}`,
    );
  }

  async savePush(user: AuthUser, dto: SavePushDto): Promise<IntegrationsView> {
    let account: FcmServiceAccount;
    try {
      account = parseServiceAccount(dto.serviceAccount);
    } catch (err) {
      throw Errors.badRequest(
        `That isn't a Firebase service account key (${(err as Error).message}). Download one in Firebase: Project settings, Service accounts, Generate new private key.`,
        'BAD_SERVICE_ACCOUNT',
      );
    }
    try {
      createPrivateKey(account.private_key);
    } catch {
      throw Errors.badRequest(
        "The private key in that file can't be read: download a new key from Firebase.",
        'BAD_SERVICE_ACCOUNT',
      );
    }
    return this.store(
      user,
      'push',
      account,
      `Firebase project ${account.project_id} (${account.client_email})`,
    );
  }

  async saveFacebook(
    user: AuthUser,
    dto: SaveFacebookDto,
  ): Promise<IntegrationsView> {
    // A left-out secret keeps the saved one, for the same app only.
    const kept = this.saved.facebook?.value;
    const appSecret =
      dto.appSecret || (kept?.appId === dto.appId ? kept.appSecret : '');
    if (!appSecret)
      throw Errors.rule('Give the app secret.', 'SECRET_REQUIRED');
    return this.store(
      user,
      'facebook',
      { appId: dto.appId, appSecret },
      `Meta app ${dto.appId}`,
    );
  }

  /** Forgets the page's keys for one service: the server's .env settings apply again. */
  async clear(
    user: AuthUser,
    kind: IntegrationKind,
  ): Promise<IntegrationsView> {
    const removed = await this.db.transaction(async (tx) => {
      if (!(await this.repo.remove(tx, kind))) return false;
      await this.log.insert(tx, {
        actor: user.id,
        action: 'integrations.clear',
        targetType: 'integration',
        targetId: kind,
        targetName: LABEL[kind],
        summary: "Back to the server's settings",
      });
      return true;
    });
    if (removed) await this.reload();
    return this.view();
  }

  async testEmail(user: AuthUser, dto: TestEmailDto): Promise<CheckResult> {
    const settings = this.saved.email?.value ?? this.envSmtp();
    if (!settings)
      throw Errors.rule(
        "Email isn't set up yet: save the settings first.",
        'NOT_SET_UP',
      );
    const to = dto.to ?? user.email;
    if (!to)
      throw Errors.rule('Give an address to send the test to.', 'NO_ADDRESS');
    return this.checks.email(settings, to);
  }

  async testPush(): Promise<CheckResult> {
    const account = this.notifications.fcmAccount;
    if (!account)
      throw Errors.rule(
        "Push notifications aren't set up yet: save the key first.",
        'NOT_SET_UP',
      );
    return this.checks.push(account);
  }

  async testFacebook(): Promise<CheckResult> {
    const app = {
      appId: this.facebook.appId,
      appSecret: this.facebook.appSecret,
    };
    if (!app.appSecret)
      throw Errors.rule(
        "Facebook isn't set up yet: save the app secret first.",
        'NOT_SET_UP',
      );
    return this.checks.facebook(app);
  }

  private async store(
    user: AuthUser,
    kind: IntegrationKind,
    value: SmtpSettings | FcmServiceAccount | FacebookApp,
    summary: string,
  ): Promise<IntegrationsView> {
    const sealed = this.box.seal(JSON.stringify(value));
    await this.db.transaction(async (tx) => {
      await this.repo.put(tx, kind, sealed, user.id);
      await this.log.insert(tx, {
        actor: user.id,
        action: 'integrations.save',
        targetType: 'integration',
        targetId: kind,
        targetName: LABEL[kind],
        summary,
      });
    });
    await this.reload();
    return this.view();
  }

  /** The SMTP_* settings, when MAIL_DRIVER=smtp uses them. */
  private envSmtp(): SmtpSettings | null {
    const host = this.config.get('SMTP_HOST');
    if (this.config.get('MAIL_DRIVER') !== 'smtp' || !host) return null;
    return {
      host,
      port: this.config.get('SMTP_PORT'),
      secure: this.config.get('SMTP_SECURE'),
      user: this.config.get('SMTP_USER') ?? '',
      password: this.config.get('SMTP_PASS') ?? '',
      from: this.config.get('MAIL_FROM'),
    };
  }
}
