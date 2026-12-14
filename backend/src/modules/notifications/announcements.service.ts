import { Injectable } from '@nestjs/common';
import { OnEvent } from '@nestjs/event-emitter';
import { isUUID } from 'class-validator';
import { Errors } from '../../common/errors/app.exception.js';
import type { DomainEventMap } from '../../infra/events/domain-events.js';
import { NotifyService } from '../../infra/notify/notify.service.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  type AnnouncementRow,
  AlertsRepository,
  type Audience,
} from './alerts.repository.js';
import { sqlTrim } from './format.js';

type AnnouncementText = Pick<
  AnnouncementRow,
  'id' | 'title' | 'body' | 'kind' | 'action' | 'url' | 'promoCode'
>;

/** Where the alert opens (legacy notify_private.ann_link). */
export function annLink(a: Pick<AnnouncementRow, 'id' | 'action' | 'url'>) {
  switch (a.action) {
    case 'pro':
      return 'pro';
    case 'invite':
      return 'invite';
    case 'url':
      return `url:${a.url}`;
    default:
      return `news:${a.id}`;
  }
}

/** The text, with the promo code under it (legacy notify_private.ann_body). */
export function annBody(a: Pick<AnnouncementRow, 'body' | 'promoCode'>) {
  return a.promoCode
    ? `${a.body}\nCode: ${a.promoCode.toUpperCase()}`
    : a.body;
}

const kindOf = (a: Pick<AnnouncementRow, 'kind'>) =>
  a.kind === 'offer' ? 'offer' : 'announcement';
const dataOf = (a: Pick<AnnouncementRow, 'promoCode'>) =>
  a.promoCode ? { code: a.promoCode.toUpperCase() } : {};

export interface TestAnnouncementInput {
  title?: string;
  body?: string;
  kind?: string;
  action?: string;
  url?: string;
  promoCode?: string;
}

/**
 * Announcements from the admin panel reaching people's inboxes: who one
 * reaches (admin_announcement_reach), a test to yourself
 * (admin_test_announcement), and sending it when published (the
 * on_announcement trigger, now the platform.announcement.published listener).
 */
@Injectable()
export class AnnouncementsService {
  constructor(
    private readonly repo: AlertsRepository,
    private readonly notify: NotifyService,
  ) {}

  /**
   * The announcement being edited: a saved one, or `new` (not saved yet).
   * Unknown ids are not found.
   */
  private async editing(id: string): Promise<AnnouncementRow | null> {
    if (id === 'new') return null;
    const a = isUUID(id) ? await this.repo.announcement(id) : undefined;
    if (!a)
      throw Errors.notFound('Announcement not found', 'ANNOUNCEMENT_NOT_FOUND');
    return a;
  }

  /**
   * How many people an announcement would reach, before publishing it. The
   * audience and "owners only" come from the form when given, else from the
   * saved announcement.
   */
  async reach(
    announcementId: string,
    q: { audience?: Audience; ownersOnly?: boolean },
  ): Promise<number> {
    const saved = await this.editing(announcementId);
    const audience = q.audience ?? (saved?.audience as Audience | undefined);
    if (!audience)
      throw Errors.badRequest(
        'Choose who it is for first',
        'ANNOUNCEMENT_AUDIENCE_REQUIRED',
      );
    return this.repo.announcementReach(
      audience,
      q.ownersOnly ?? saved?.ownersOnly ?? false,
    );
  }

  /**
   * Sends it to the admin alone, marked as a test (not counted, not once
   * only), so they see it on their own phone first. Fields come from the form,
   * else from the saved announcement.
   */
  async sendTest(
    user: AuthUser,
    announcementId: string,
    input: TestAnnouncementInput,
  ): Promise<boolean> {
    const saved = await this.editing(announcementId);
    const pick = (v: string | undefined, fallback: string | undefined) =>
      v ?? fallback ?? '';
    const title = sqlTrim(pick(input.title, saved?.title));
    if (!title)
      throw Errors.rule('Write a title first', 'ANNOUNCEMENT_TITLE_REQUIRED');
    const kind = pick(input.kind, saved?.kind);
    const action = pick(input.action, saved?.action);
    const url = pick(input.url, saved?.url);
    const code = pick(input.promoCode, saved?.promoCode);
    const a: AnnouncementText = {
      id: saved?.id ?? '',
      title: title.slice(0, 80),
      body: sqlTrim(pick(input.body, saved?.body)).slice(0, 400),
      kind: kind === 'offer' ? 'offer' : 'news',
      action:
        action === 'pro' || action === 'invite'
          ? action
          : action === 'url' && /^https:\/\/[^\s]+$/.test(url)
            ? 'url'
            : '',
      url,
      promoCode: /^[A-Za-z0-9_-]{1,24}$/.test(code) ? code : '',
    };
    const id = await this.notify.send({
      userId: user.id,
      clubId: null,
      kind: kindOf(a),
      title: `[Test] ${a.title}`,
      body: annBody(a),
      // A test has no page of its own in the app: News opens the inbox.
      link: a.action === '' ? 'news:' : annLink(a),
      data: dataOf(a),
      key: null,
    });
    return id !== null;
  }

  /**
   * Published: everyone it's for hears once (key `ann:<id>`), and the panel
   * sees how many it reached (legacy on_announcement).
   */
  @OnEvent('platform.announcement.published')
  async onPublished(
    e: DomainEventMap['platform.announcement.published'],
  ): Promise<void> {
    const a = await this.repo.announcement(e.announcementId);
    if (!a || !a.published) return;
    const people = await this.repo.announcementPeople(
      a.audience as Audience,
      a.ownersOnly,
    );
    let n = 0;
    for (const userId of people) {
      const id = await this.notify.send({
        userId,
        clubId: null,
        kind: kindOf(a),
        title: a.title,
        body: annBody(a),
        link: annLink(a),
        data: dataOf(a),
        key: `ann:${a.id}`,
      });
      if (id) n++;
    }
    await this.repo.noteAnnouncementSent(a.id, n);
  }
}
