import { Injectable } from '@nestjs/common';
import { and, desc, eq, gt, isNull, lt } from 'drizzle-orm';
import { Errors } from '../../common/errors/app.exception.js';
import { hmacSha256, safeEqual } from '../../common/utils/crypto.js';
import { sixDigitCode } from '../../common/utils/random.js';
import { AppConfig } from '../../config/app-config.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { oneTimeCodes } from '../../database/schema/index.js';

/** Six-digit sign-in codes: one live code per email, limited tries, a resend wait. */
@Injectable()
export class OtpService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly config: AppConfig,
  ) {}

  /** Makes a new code for the email (older ones stop working) and returns it for sending. */
  async issue(email: string, ip: string | null): Promise<string> {
    const wait = this.config.get('OTP_RESEND_SECONDS');
    const [latest] = await this.db
      .select({ createdAt: oneTimeCodes.createdAt })
      .from(oneTimeCodes)
      .where(eq(oneTimeCodes.email, email))
      .orderBy(desc(oneTimeCodes.createdAt))
      .limit(1);
    if (latest && Date.now() - latest.createdAt.getTime() < wait * 1000) {
      const left = Math.ceil(
        wait - (Date.now() - latest.createdAt.getTime()) / 1000,
      );
      throw Errors.tooMany(
        `For security purposes, you can only request a new code after ${left} seconds.`,
        'OTP_COOLDOWN',
        {
          retryAfterSeconds: left,
        },
      );
    }
    const code = sixDigitCode();
    await this.db.transaction(async (tx) => {
      await tx
        .update(oneTimeCodes)
        .set({ consumedAt: new Date() })
        .where(
          and(eq(oneTimeCodes.email, email), isNull(oneTimeCodes.consumedAt)),
        );
      await tx.insert(oneTimeCodes).values({
        email,
        codeHash: this.hash(email, code),
        expiresAt: new Date(
          Date.now() + this.config.get('OTP_TTL_SECONDS') * 1000,
        ),
        ip,
      });
    });
    return code;
  }

  /** True once for the right code; wrong guesses count against the code. */
  async verify(email: string, code: string): Promise<boolean> {
    const given = this.hash(email, code);
    return this.db.transaction(async (tx) => {
      const [row] = await tx
        .select()
        .from(oneTimeCodes)
        .where(
          and(
            eq(oneTimeCodes.email, email),
            isNull(oneTimeCodes.consumedAt),
            gt(oneTimeCodes.expiresAt, new Date()),
          ),
        )
        .orderBy(desc(oneTimeCodes.createdAt))
        .limit(1)
        .for('update');
      if (!row || row.attempts >= this.config.get('OTP_MAX_ATTEMPTS'))
        return false;
      if (safeEqual(row.codeHash, given)) {
        await tx
          .update(oneTimeCodes)
          .set({ consumedAt: new Date() })
          .where(eq(oneTimeCodes.id, row.id));
        return true;
      }
      await tx
        .update(oneTimeCodes)
        .set({ attempts: row.attempts + 1 })
        .where(eq(oneTimeCodes.id, row.id));
      return false;
    });
  }

  /** Drops codes older than a day. */
  async cleanUp(): Promise<void> {
    await this.db
      .delete(oneTimeCodes)
      .where(lt(oneTimeCodes.createdAt, new Date(Date.now() - 86_400_000)));
  }

  private hash(email: string, code: string): string {
    return hmacSha256(
      this.config.get('JWT_ACCESS_SECRET'),
      `otp:${email}:${code}`,
    );
  }
}
