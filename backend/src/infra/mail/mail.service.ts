import { Injectable, Logger } from '@nestjs/common';
import nodemailer, { type Transporter } from 'nodemailer';
import { AppConfig } from '../../config/app-config.js';

export interface MailMessage {
  to: string;
  subject: string;
  text: string;
  html?: string;
}

/**
 * Sends email. MAIL_DRIVER=smtp sends for real; `log` writes it to the log
 * (development); `memory` keeps it in `sent` (tests read sign-in codes there).
 */
@Injectable()
export class MailService {
  private readonly logger = new Logger(MailService.name);
  private transporter?: Transporter;
  /** Messages kept by the memory driver, newest last. */
  readonly sent: MailMessage[] = [];

  constructor(private readonly config: AppConfig) {}

  async send(message: MailMessage): Promise<void> {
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
    this.transporter ??= nodemailer.createTransport({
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

  /** Last message sent to `to` by the memory driver. */
  lastTo(to: string): MailMessage | undefined {
    return [...this.sent].reverse().find((m) => m.to === to);
  }
}
