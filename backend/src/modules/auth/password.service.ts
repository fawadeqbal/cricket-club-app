import { Injectable } from '@nestjs/common';
import argon2 from 'argon2';
import bcrypt from 'bcryptjs';

/**
 * Password hashes: argon2id for new ones; bcrypt hashes imported from
 * Supabase still verify, and are upgraded on the next successful sign-in.
 */
@Injectable()
export class PasswordService {
  private dummy?: Promise<string>;

  hash(password: string): Promise<string> {
    return argon2.hash(password, { type: argon2.argon2id });
  }

  /** Checks a password against a hash. With no hash it still spends the time, so unknown emails don't answer faster. */
  async verify(
    password: string,
    hash: string | null | undefined,
  ): Promise<boolean> {
    if (!hash) {
      this.dummy ??= this.hash('not-a-real-password');
      await argon2.verify(await this.dummy, password).catch(() => false);
      return false;
    }
    if (hash.startsWith('$2')) return bcrypt.compare(password, hash);
    return argon2.verify(hash, password).catch(() => false);
  }

  needsRehash(hash: string): boolean {
    return hash.startsWith('$2') || argon2.needsRehash(hash);
  }
}
