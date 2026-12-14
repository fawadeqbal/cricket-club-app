import { Injectable } from '@nestjs/common';
import { NotifyService } from '../../infra/notify/notify.service.js';
import type { ClubRole } from '../access/permissions.js';
import { AlertsRepository } from './alerts.repository.js';
import { pkParts, pkTime } from './format.js';

const MANAGERS: readonly ClubRole[] = ['owner', 'admin', 'treasurer'];
const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

/**
 * The scheduled alerts (legacy notify_private.sweep, every 5 minutes):
 * matches a day away and an hour away; in the daytime in Pakistan, Pro and
 * trials ending. Each goes once (keys with the match time or end date), and
 * once-only keys older than 120 days are forgotten.
 */
@Injectable()
export class SweepService {
  constructor(
    private readonly repo: AlertsRepository,
    private readonly notify: NotifyService,
  ) {}

  /** Returns how many alerts were written. */
  async sweep(now = new Date()): Promise<number> {
    let n = 0;
    const t = now.getTime();

    for (const m of await this.repo.dueMatches(now)) {
      const vs = `${m.teamA} vs ${m.teamB}`;
      const at = pkTime(m.startsAt);
      const starts = m.startsAt.getTime();
      if (starts <= t + 65 * MINUTE) {
        n += await this.notify.toClub(m.clubId, {
          kind: 'match_reminder',
          title: `${vs} starts in 1 hour`,
          body: `${at}${m.venue !== '' ? ` at ${m.venue}` : ''}`,
          titleUr: `${vs} ایک گھنٹے میں شروع`,
          bodyUr: `${at}${m.venue !== '' ? ` · ${m.venue}` : ''}`,
          link: `match:${m.id}`,
          key: `rem1:${m.id}:${m.epoch}`,
        });
      } else if (starts >= t + 23 * HOUR) {
        n += await this.notify.toClub(m.clubId, {
          kind: 'match_reminder',
          title: `${vs} tomorrow at ${at}`,
          body: 'Are you playing? Tap to say yes or no.',
          titleUr: `${vs} کل ${at} بجے`,
          bodyUr: 'کیا آپ کھیل رہے ہیں؟ ہاں یا نہ کے لیے ٹیپ کریں۔',
          link: `match:${m.id}`,
          key: `rem24:${m.id}:${m.epoch}`,
        });
      }
    }

    const hourPk = pkParts(now).hour;
    if (hourPk >= 9 && hourPk <= 20) {
      for (const c of await this.repo.billingClubs(now)) {
        if (c.plan === 'pro' && c.planExpiresAt) {
          const ends = c.planExpiresAt.getTime();
          if (c.proLeft === 7 || c.proLeft === 1) {
            n += await this.notify.toClub(
              c.id,
              {
                kind: 'pro_ending',
                title:
                  c.proLeft === 1 ? 'Pro ends tomorrow' : 'Pro ends in 7 days',
                body: 'Renew now and keep every day you have left.',
                titleUr:
                  c.proLeft === 1
                    ? 'Pro کل ختم ہو رہا ہے'
                    : 'Pro سات دن میں ختم ہو رہا ہے',
                bodyUr: 'ابھی تجدید کریں، باقی دن ضائع نہیں ہوں گے۔',
                link: 'pro',
                key: `proend${c.proLeft}:${c.id}:${c.proDate}`,
              },
              { roles: MANAGERS },
            );
          } else if (ends < t && ends > t - 2 * DAY) {
            n += await this.notify.toClub(
              c.id,
              {
                kind: 'pro_expired',
                title: 'Pro has ended',
                body: 'Your data is safe. Renew to turn Pro features back on.',
                titleUr: 'Pro ختم ہو گیا',
                bodyUr:
                  'آپ کا ڈیٹا محفوظ ہے۔ Pro دوبارہ چلانے کے لیے تجدید کریں۔',
                link: 'pro',
                key: `proexp:${c.id}:${c.proDate}`,
              },
              { roles: MANAGERS },
            );
          }
        } else if (
          c.trialStartedAt &&
          c.trialEndsAt &&
          !(
            c.plan === 'pro' &&
            (!c.planExpiresAt || c.planExpiresAt.getTime() > t)
          )
        ) {
          if (c.trialLeft === 2) {
            n += await this.notify.toClub(
              c.id,
              {
                kind: 'trial_ending',
                title: 'Your Pro trial ends in 2 days',
                body: 'Keep live streaming, reports and stats.',
                titleUr: 'آپ کا Pro ٹرائل دو دن میں ختم',
                bodyUr: 'لائیو اسٹریمنگ، رپورٹس اور اعدادوشمار جاری رکھیں۔',
                link: 'pro',
                key: `trial2:${c.id}:${c.trialDate}`,
              },
              { roles: MANAGERS },
            );
          }
        }
      }
    }

    await this.repo.forgetSentKeys();
    return n;
  }
}
