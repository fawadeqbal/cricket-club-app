import { Injectable, Logger } from '@nestjs/common';
import { OnEvent } from '@nestjs/event-emitter';
import { Cron } from '@nestjs/schedule';
import type { DomainEventMap } from '../../infra/events/domain-events.js';
import { JobRunner } from '../../infra/jobs/job-runner.service.js';
import { NotifyService } from '../../infra/notify/notify.service.js';
import type { ClubRole } from '../access/permissions.js';
import { FbConnect } from './fb-connect.service.js';
import { FbLives } from './fb-lives.service.js';
import { FbPhoneRepository } from './fb-phone.repository.js';
import { FbPhone } from './fb-phone.service.js';
import { FbRepository } from './fb.repository.js';
import { DAY, HOUR, messageOf } from './fb-text.js';

const LOGIN_WHO: readonly ClubRole[] = ['owner', 'admin'];
/** Asia/Karachi is UTC+5 all year (no summer time). */
const KARACHI = 5 * HOUR;

/** The calendar day in Pakistan, as a day number (`(t at time zone 'Asia/Karachi')::date`). */
const karachiDay = (t: Date): number =>
  Math.floor((t.getTime() + KARACHI) / DAY);
/** `t::date` in the database's time zone (UTC). */
const utcDate = (t: Date): string => t.toISOString().slice(0, 10);

/**
 * The facebook area's background work: the crons that replace pg_cron
 * (end-stale-lives, fb-login-watch) and what it does when other areas'
 * records change (the trigger t_forget_fb_page, a stopped camera, a deleted
 * account).
 */
@Injectable()
export class FbJobs {
  private readonly logger = new Logger(FbJobs.name);

  constructor(
    private readonly jobs: JobRunner,
    private readonly repo: FbRepository,
    private readonly phones: FbPhoneRepository,
    private readonly lives: FbLives,
    private readonly phone: FbPhone,
    private readonly connect: FbConnect,
    private readonly notify: NotifyService,
  ) {}

  @Cron('0 * * * * *', { name: 'end-stale-lives' })
  endStaleLives(): Promise<boolean> {
    return this.jobs.exclusive('end-stale-lives', () => this.sweepLives());
  }

  @Cron('0 0 5 * * *', { name: 'fb-login-watch', timeZone: 'UTC' })
  fbLoginWatch(): Promise<boolean> {
    return this.jobs.exclusive('fb-login-watch', () => this.loginWatch());
  }

  /**
   * fb_private.sweep_lives (every minute): ends the Facebook lives of up to
   * 5 cameras that are done (a live made in the last 12 hours), and up to 5
   * phone lives nothing was sent to for a while.
   */
  async sweepLives(): Promise<number> {
    let cameras = 0;
    for (const c of await this.repo.camerasWithOpenLives()) {
      if (cameras >= 5) break;
      if (await this.lives.usable(c)) continue;
      await this.lives.endLive(c.id);
      cameras++;
    }
    let phones = 0;
    for (const liveId of await this.phones.stale(5)) {
      await this.phone.endPhoneLive(
        liveId,
        'Nothing was sent to it for a while',
      );
      phones++;
    }
    return cameras + phones;
  }

  /**
   * fb_private.login_watch (daily, 05:00 UTC): a profile's Facebook login
   * lasts about 60 days. Owners and admins hear 7 days and 1 day before it
   * runs out, and once when it has (each once per login).
   */
  async loginWatch(now: Date = new Date()): Promise<number> {
    let n = 0;
    try {
      for (const p of await this.repo.profilePages()) {
        const ends =
          p.expiresAt ?? new Date(p.connectedAt.getTime() + 60 * DAY);
        const leftDays = karachiDay(ends) - karachiDay(now);
        if (
          ends.getTime() < now.getTime() &&
          ends.getTime() > now.getTime() - 3 * DAY
        ) {
          n += await this.notify.toClub(
            p.clubId,
            {
              kind: 'fb_login',
              title: 'Facebook login ran out',
              body: "Live streams can't go to your Facebook profile until you connect Facebook again in Live settings.",
              titleUr: 'فیس بک لاگ ان ختم ہو گیا',
              bodyUr:
                'لائیو سیٹنگز میں فیس بک دوبارہ جوڑیں، ورنہ لائیو آپ کی فیس بک پروفائل پر نہیں جائے گا۔',
              link: '',
              key: `fbend:${p.clubId}:${p.pageId}:${utcDate(ends)}`,
            },
            { roles: LOGIN_WHO },
          );
        } else if (leftDays === 7 || leftDays === 1) {
          n += await this.notify.toClub(
            p.clubId,
            {
              kind: 'fb_login',
              title: `Facebook login runs out ${leftDays === 1 ? 'tomorrow' : 'in 7 days'}`,
              body: 'Connect Facebook again in Live settings so your live streams keep going to your profile.',
              titleUr: `فیس بک لاگ ان ${leftDays === 1 ? 'کل' : '7 دن میں'} ختم ہو گا`,
              bodyUr:
                'لائیو سیٹنگز میں فیس بک دوبارہ جوڑیں تاکہ لائیو آپ کی پروفائل پر جاتا رہے۔',
              link: '',
              key: `fbsoon${leftDays}:${p.clubId}:${p.pageId}:${utcDate(ends)}`,
            },
            { roles: LOGIN_WHO },
          );
        }
      }
    } catch (err) {
      this.logger.warn({ err: messageOf(err) }, 'facebook login watch');
    }
    return n;
  }

  /** Trigger t_forget_fb_page: a deleted destination's page token goes too. */
  @OnEvent('live.destination.deleted')
  async onDestinationDeleted(
    e: DomainEventMap['live.destination.deleted'],
  ): Promise<void> {
    await this.connect.forgetPage(e.clubId, e.fbPageId);
  }

  /** A stopped camera's Facebook lives end now, not at the next sweep. */
  @OnEvent('live.camera.stopped')
  async onCameraStopped(
    e: DomainEventMap['live.camera.stopped'],
  ): Promise<void> {
    await this.lives.endIfUnusable(e.cameraId);
  }

  /** Places the scorer took off during the live: their videos end now. */
  @OnEvent('live.camera.places.removed')
  async onPlacesRemoved(
    e: DomainEventMap['live.camera.places.removed'],
  ): Promise<void> {
    await this.lives.endPlaces(e.cameraId, e.removed, e.mainRemoved);
  }

  /** delete_my_account's Facebook part (pending logins, choices, their profile's token). */
  @OnEvent('auth.user.deleted')
  async onUserDeleted(e: DomainEventMap['auth.user.deleted']): Promise<void> {
    await this.connect.forgetUser(e.userId);
  }
}
