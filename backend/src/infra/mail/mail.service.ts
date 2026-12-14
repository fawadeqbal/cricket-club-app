import { Injectable, Logger } from '@nestjs/common';
import nodemailer, { type Transporter } from 'nodemailer';
import type SMTPTransport from 'nodemailer/lib/smtp-transport/index.js';
import { AppConfig } from '../../config/app-config.js';

export interface MailMessage {
  to: string;
  subject: string;
  text: string;
  html?: string;
}

/** An SMTP server, as the owner sets it in the admin panel's Integrations page. */
export interface SmtpSettings {
  host: string;
  port: number;
  /** TLS from the start (port 465); otherwise STARTTLS when the server offers it. */
  secure: boolean;
  /** Empty: the server takes mail without signing in. */
  user: string;
  password: string;
  /** The sender, `address` or `Name <address>`. */
  from: string;
}

const smtpOptions = (s: SmtpSettings): SMTPTransport.Options => ({
  host: s.host,
  port: s.port,
  secure: s.secure,
  auth: s.user ? { user: s.user, pass: s.password } : undefined,
  connectionTimeout: 15_000,
  greetingTimeout: 15_000,
  socketTimeout: 30_000,
});

/**
 * Sends email. The SMTP server set in the admin panel (useSmtp) wins;
 * without one, MAIL_DRIVER decides: smtp sends with the SMTP_* settings,
 * `log` writes it to the log (development), `memory` keeps it in `sent`
 * (tests read sign-in codes there).
 */
@Injectable()
export class MailService {
  private readonly logger = new Logger(MailService.name);
  private transporter?: Transporter;
  private panel: { settings: SmtpSettings; transporter?: Transporter } | null =
    null;
  /** Messages kept by the memory driver, newest last. */
  readonly sent: MailMessage[] = [];
  /** Makes SMTP transports (tests replace it). */
  createTransport: (options: SMTPTransport.Options) => Transporter = (
    options,
  ) => nodemailer.createTransport(options);

  constructor(private readonly config: AppConfig) {}

  /** The admin panel's SMTP server (null: back to MAIL_DRIVER and SMTP_*). */
  useSmtp(settings: SmtpSettings | null): void {
    this.panel?.transporter?.close();
    this.panel = settings ? { settings } : null;
  }

  async send(message: MailMessage): Promise<void> {
    if (this.panel) {
      this.panel.transporter ??= this.createTransport(
        smtpOptions(this.panel.settings),
      );
      await this.panel.transporter.sendMail({
        from: this.panel.settings.from,
        ...message,
      });
      return;
    }
    const driver = this.config.get('MAIL_DRIVER');
    if (driver === 'memory') {
      this.sent.push(message);
      return;
    }
    if (driver === 'log') {
      this.logger.log(
        { to: message.to, subject: message.subject },
        `Email (not sent, MAIL_DRIVER=log): ${message.text}`,
      );
      return;
    }
    this.transporter ??= this.createTransport({
      host: this.config.get('SMTP_HOST'),
      port: this.config.get('SMTP_PORT'),
      secure: this.config.get('SMTP_SECURE'),
      auth: this.config.get('SMTP_USER')
        ? {
            user: this.config.get('SMTP_USER'),
            pass: this.config.get('SMTP_PASS'),
          }
        : undefined,
    });
    await this.transporter.sendMail({
      from: this.config.get('MAIL_FROM'),
      ...message,
    });
  }

  /** Sends one message through these settings (the Integrations page's test). */
  async sendWith(settings: SmtpSettings, message: MailMessage): Promise<void> {
    const transporter = this.createTransport(smtpOptions(settings));
    try {
      await transporter.sendMail({ from: settings.from, ...message });
    } finally {
      transporter.close();
    }
  }

  /** Last message sent to `to` by the memory driver. */
  lastTo(to: string): MailMessage | undefined {
    return [...this.sent].reverse().find((m) => m.to === to);
  }
}
