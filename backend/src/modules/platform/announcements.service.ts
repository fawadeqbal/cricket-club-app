import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import {
  type AnnouncementChange,
  type AnnouncementRow,
  AnnouncementsRepository,
} from './announcements.repository.js';
import type {
  AnnouncementAction,
  AnnouncementAudience,
  AnnouncementKind,
  CreateAnnouncementDto,
  UpdateAnnouncementDto,
} from './dto/announcements.dto.js';

/** An announcement as the panel lists it. */
export interface AnnouncementView {
  id: string;
  title: string;
  body: string;
  kind: AnnouncementKind;
  audience: AnnouncementAudience;
  ownersOnly: boolean;
  action: AnnouncementAction;
  url: string;
  promoCode: string;
  published: boolean;
  createdAt: Date;
  /** People it reached when published; null until then. */
  sentCount: number | null;
  sentAt: Date | null;
}

const view = (r: AnnouncementRow): AnnouncementView => ({
  id: r.id,
  title: r.title,
  body: r.body,
  kind: r.kind as AnnouncementKind,
  audience: r.audience as AnnouncementAudience,
  ownersOnly: r.ownersOnly,
  action: r.action as AnnouncementAction,
  url: r.url,
  promoCode: r.promoCode,
  published: r.published,
  createdAt: r.createdAt,
  sentCount: r.sentCount,
  sentAt: r.sentAt,
});

/** legacy check announcements_action_check: a button only opens https pages. */
const WEB_PAGE = /^https:\/\/[^\s]+$/;

const notFound = () =>
  Errors.notFound('Announcement not found', 'ANNOUNCEMENT_NOT_FOUND');

/**
 * News and offers for clubs. Ports the announcements table rules (admins with
 * the owner or support role write them; every admin reads them) and the
 * publish trigger: when one becomes published, `platform.announcement.published`
 * tells the notifications area to send it (legacy notify_private.on_announcement).
 */
@Injectable()
export class AnnouncementsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: AnnouncementsRepository,
    private readonly events: DomainEvents,
  ) {}

  async list(): Promise<AnnouncementView[]> {
    return (await this.repo.list(this.db)).map(view);
  }

  async create(dto: CreateAnnouncementDto): Promise<AnnouncementView> {
    const action = dto.action ?? '';
    const row = await this.repo.insert(this.db, {
      title: dto.title,
      body: dto.body,
      kind: dto.kind ?? 'news',
      audience: dto.audience ?? 'all',
      ownersOnly: dto.ownersOnly ?? false,
      action,
      url: this.urlFor(action, dto.url ?? ''),
      promoCode: dto.promoCode ?? '',
      published: dto.published ?? false,
    });
    if (row.published) this.published(row.id);
    return view(row);
  }

  async update(
    id: string,
    dto: UpdateAnnouncementDto,
  ): Promise<AnnouncementView> {
    const { row, before } = await this.db.transaction(async (tx) => {
      const current = await this.repo.lock(tx, id);
      if (!current) throw notFound();
      const action = dto.action ?? (current.action as AnnouncementAction);
      const set: AnnouncementChange = {
        title: dto.title,
        body: dto.body,
        kind: dto.kind,
        audience: dto.audience,
        ownersOnly: dto.ownersOnly,
        action: dto.action,
        url: this.urlFor(action, dto.url ?? current.url),
        promoCode: dto.promoCode,
        published: dto.published,
      };
      for (const k of Object.keys(set) as (keyof AnnouncementChange)[])
        if (set[k] === undefined) delete set[k];
      return { row: await this.repo.update(tx, id, set), before: current };
    });
    // Publishing again after unpublishing fires again; the notifications
    // area sends each person an announcement once (legacy key 'ann:<id>').
    if (row.published && !before.published) this.published(row.id);
    return view(row);
  }

  async remove(id: string): Promise<void> {
    if (!(await this.repo.delete(this.db, id))) throw notFound();
  }

  /** The web page only goes with a "web page" button (as the panel saved it). */
  private urlFor(action: string, url: string): string {
    if (action !== 'url') return '';
    if (!WEB_PAGE.test(url))
      throw Errors.badRequest('Use a full https:// link', 'INVALID_URL');
    return url;
  }

  private published(announcementId: string): void {
    this.events.emit('platform.announcement.published', { announcementId });
  }
}
