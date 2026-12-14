import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { randomCode } from '../../common/utils/random.js';
import type { DbOrTx } from '../../database/database.types.js';
import { ClubsRepository } from './clubs.repository.js';

/** Letters and digits that can't be mistaken for each other (no I, L, O, 0, 1). */
export const REFERRAL_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/**
 * The first five letters or digits of the club's name in capitals, or CLUB
 * when that gives fewer than three (legacy new_referral_code: upper, then
 * keep [A-Z0-9]). Letters whose capital is more than one letter (ß) are
 * dropped, as Postgres' upper() leaves them alone.
 */
export function referralHead(name: string | null | undefined): string {
  const upper = Array.from(name ?? '', (ch) => {
    const u = ch.toUpperCase();
    return u.length === 1 ? u : ch;
  }).join('');
  const head = upper.replace(/[^A-Z0-9]/g, '').slice(0, 5);
  return head.length < 3 ? 'CLUB' : head;
}

/**
 * Every new club's invite (referral) code: the head of its name plus four
 * random characters, unique among clubs' codes and promo codes (legacy
 * clubs_referral_code trigger + new_referral_code).
 */
@Injectable()
export class ReferralCodeService {
  constructor(private readonly clubs: ClubsRepository) {}

  async generate(db: DbOrTx, name: string): Promise<string> {
    const head = referralHead(name);
    for (let attempt = 0; attempt < 1000; attempt++) {
      const code = head + randomCode(4, REFERRAL_ALPHABET);
      if (!(await this.clubs.referralCodeTaken(db, code))) return code;
    }
    throw Errors.unavailable(
      'Could not make an invite code. Try again.',
      'REFERRAL_CODE_UNAVAILABLE',
    );
  }
}
