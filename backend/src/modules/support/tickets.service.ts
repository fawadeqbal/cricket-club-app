import { randomBytes } from 'node:crypto';
import { Injectable, Logger } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import {
  decodeCursor,
  encodeCursor,
  type Page,
  type PageQuery,
} from '../../common/http/pagination.js';
import { AppConfig } from '../../config/app-config.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx, Tx } from '../../database/database.types.js';
import { NotifyService } from '../../infra/notify/notify.service.js';
import type { AuthUser } from '../access/auth-user.js';
import type {
  AdminReplyDto,
  AdminSetDto,
  OpenTicketDto,
  ReplyDto,
  WebOpenDto,
  WebReplyDto,
} from './dto/tickets.dto.js';
import { siteIsBot } from './site-classify.js';
import {
  EMAIL,
  LIMITS,
  MAX_FILES_PER_MESSAGE,
  RATES,
  TICKET_PRIORITIES,
  WEB_TOKEN,
  canMove,
  categoryOf,
  clean,
  left,
  moveRefusal,
  tokenHash,
} from './support.rules.js';
import {
  TicketFilesService,
  type UploadedFile,
} from './ticket-files.service.js';
import {
  type AdminTicketRow,
  type MyTicketRow,
  type StoredFile,
  type TicketRow,
  TicketsRepository,
} from './tickets.repository.js';

/** One line of a conversation: words and files, or a change of state (`kind: 'event'`, body = the new status). */
export interface ThreadMessageView {
  id: string;
  fromAdmin: boolean;
  kind: string;
  body: string;
  files: unknown;
  at: Date;
  author: string;
}

/** A ticket with its whole conversation (legacy support_private.thread). */
export interface ThreadView {
  id: string;
  number: number;
  subject: string;
  category: string;
  status: string;
  priority: string;
  source: string;
  name: string;
  /** Left out of the website's view. */
  email?: string;
  phone?: string;
  clubId: string | null;
  clubName: string | null;
  /** Only the panel sees who opened it. */
  userId: string | null;
  /** The ticket's folder in support-files: t/<fileKey>/… */
  fileKey: string;
  createdAt: Date;
  updatedAt: Date;
  lastMessageAt: Date;
  resolvedAt: Date | null;
  closedAt: Date | null;
  messages: ThreadMessageView[];
}

export interface OpenedTicket {
  id: string;
  number: number;
  fileKey: string;
  messageId: string;
}

export interface WebOpenedTicket {
  /** The private link token: shown once, only its sha256 is kept. */
  token: string;
  number: number;
  fileKey: string;
  messageId: string;
}

export type AdminTicketView = Omit<AdminTicketRow, 'cursorAt'>;

function withoutCursor(row: AdminTicketRow): AdminTicketView {
  const view: Partial<AdminTicketRow> = { ...row };
  delete view.cursorAt;
  return view as AdminTicketView;
}

/** Who reads a thread: the person (app), the visitor (website link) or the panel. */
type Viewer = 'user' | 'web' | 'admin';
/** Work done after the transaction commits (notifications). */
type Notice = () => Promise<void>;

const ticketNotFound = () =>
  Errors.notFound('Ticket not found', 'TICKET_NOT_FOUND');
export const USER_CLOSED =
  'This ticket is closed. Open a new one if you still need help.';
export const ADMIN_CLOSED = 'Reopen the ticket to reply';
const nonEmpty = (s: string | null | undefined) => (s ? s : null);
const CURSOR_AT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * Support tickets: the app (signed in), the website's Contact us form (a
 * private link token) and the admin panel. Ports the support_* and
 * admin_support_* functions and support_private.* of
 * supabase/migrations/20270118000000_support_tickets.sql.
 */
@Injectable()
export class TicketsService {
  private readonly logger = new Logger(TicketsService.name);

  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: TicketsRepository,
    private readonly files: TicketFilesService,
    private readonly notify: NotifyService,
    private readonly config: AppConfig,
  ) {}

  // ------------------------------------------------------------- the app

  /** support_open: a new ticket from the app, with its first message. */
  async open(user: AuthUser, dto: OpenTicketDto): Promise<OpenedTicket> {
    const subject = clean(dto.subject, LIMITS.subject);
    const body = clean(dto.body, LIMITS.body);
    if (!subject || !body)
      throw Errors.badRequest(
        'Write a subject and a message',
        'SUBJECT_AND_MESSAGE_REQUIRED',
      );
    const { t, messageId } = await this.db.transaction(async (tx) => {
      if (
        (await this.repo.countRecentByUser(tx, user.id)) >=
        RATES.appTicketsPerHour
      )
        throw Errors.tooMany(
          'Too many tickets. Try again in a while.',
          'TOO_MANY_TICKETS',
        );
      const who = await this.repo.identity(tx, user.id);
      if (!who) throw Errors.unauthorized();
      const clubId =
        dto.clubId && (await this.repo.isInClub(tx, dto.clubId, user.id))
          ? dto.clubId
          : null;
      const t = await this.repo.create(tx, {
        userId: user.id,
        clubId,
        source: 'app',
        name: who.name,
        email: who.email,
        phone: who.phone,
        subject,
        category: categoryOf(dto.category),
      });
      const messageId = await this.post(tx, t, user.id, false, 'message', body);
      return { t, messageId };
    });
    await this.tellAdmins(
      t,
      `New ticket #${t.number}: ${t.subject}`,
      `${t.name}: ${body}`,
      `support:${messageId}`,
    );
    return {
      id: t.id,
      number: t.number ?? 0,
      fileKey: t.fileKey,
      messageId,
    };
  }

  /** support_my_tickets: the person's tickets, latest activity first. */
  mine(user: AuthUser): Promise<MyTicketRow[]> {
    return this.repo.mine(user.id);
  }

  /** support_ticket: one of the person's tickets; reading it clears its unread count. */
  async view(user: AuthUser, id: string): Promise<ThreadView> {
    const t = await this.repo.find(this.db, { id, userId: user.id });
    if (!t) throw ticketNotFound();
    await this.repo.markRead(this.db, t.id, 'user');
    return this.thread(t.id, 'user');
  }

  /** support_reply */
  async reply(user: AuthUser, id: string, dto: ReplyDto): Promise<ThreadView> {
    const notices = await this.db.transaction(async (tx) =>
      this.userReply(
        tx,
        await this.repo.find(tx, { id, userId: user.id }, true),
        user.id,
        dto.body,
        dto.files,
      ),
    );
    await this.deliver(notices);
    return this.thread(id, 'user');
  }

  /** support_attach */
  async attach(
    user: AuthUser,
    id: string,
    messageId: string,
    files: unknown,
  ): Promise<ThreadView> {
    await this.db.transaction(async (tx) => {
      const t = await this.repo.find(tx, { id, userId: user.id });
      if (!t) throw ticketNotFound();
      await this.attachTo(tx, t, messageId, files);
    });
    return this.thread(id, 'user');
  }

  /** support_close: the person says they're done. */
  async close(user: AuthUser, id: string): Promise<ThreadView> {
    await this.db.transaction(async (tx) => {
      const t = await this.repo.find(tx, { id, userId: user.id }, true);
      if (!t) throw ticketNotFound();
      if (t.status !== 'closed')
        await this.move(tx, t, 'closed', false, user.id);
    });
    return this.thread(id, 'user');
  }

  /** A file into the person's own ticket (the legacy upload policy: owner, ticket not closed). */
  async upload(
    user: AuthUser,
    id: string,
    file: UploadedFile | undefined,
  ): Promise<StoredFile> {
    const t = await this.repo.find(this.db, { id, userId: user.id });
    if (!t) throw ticketNotFound();
    return this.files.upload(t, file, USER_CLOSED);
  }

  /** A file of one of the person's own tickets. */
  readFile(user: AuthUser, path: string) {
    return this.files.read(path, (t) => t.userId === user.id);
  }

  // --------------------------------------------------------- the website

  /**
   * support_web_open: the Contact us form. Answers the private link token
   * (shown once) with the ticket number and its file folder.
   */
  async webOpen(
    dto: WebOpenDto,
    from: { ip: string | null; userAgent: string },
  ): Promise<WebOpenedTicket> {
    // `website` is a field people never see; only robots fill it in.
    if ((dto.website ?? '') !== '' || siteIsBot(from.userAgent))
      throw Errors.forbidden('Not allowed', 'NOT_ALLOWED');
    const name = clean(dto.name, LIMITS.name);
    const email = clean(dto.email, LIMITS.email).toLowerCase();
    const phone = clean(dto.phone, LIMITS.phone);
    const subject = clean(dto.subject, LIMITS.subject);
    const body = clean(dto.body, LIMITS.body);
    if (!name || !subject || !body)
      throw Errors.badRequest(
        'Write your name, a subject and a message',
        'NAME_SUBJECT_MESSAGE_REQUIRED',
      );
    if (!EMAIL.test(email))
      throw Errors.badRequest('Check your email address', 'INVALID_EMAIL');
    const origin = from.ip ? tokenHash(`ip:${from.ip}`) : null;
    const token = randomBytes(32).toString('hex');
    const { t, messageId } = await this.db.transaction(async (tx) => {
      const n = await this.repo.countRecentWeb(tx, origin, email);
      if (
        (origin && n.byOrigin >= RATES.webPerOriginPerHour) ||
        n.byEmail >= RATES.webPerEmailPerHour ||
        n.lastMinute >= RATES.webPerMinute
      )
        throw Errors.tooMany(
          'Too many messages. Try again in a while.',
          'TOO_MANY_MESSAGES',
        );
      const t = await this.repo.create(tx, {
        source: 'website',
        name,
        email,
        phone,
        subject,
        category: categoryOf(dto.category),
        webTokenHash: tokenHash(token),
        originHash: origin,
      });
      const messageId = await this.post(tx, t, null, false, 'message', body);
      return { t, messageId };
    });
    await this.tellAdmins(
      t,
      `New ticket #${t.number} (website): ${t.subject}`,
      `${name}: ${body}`,
      `support:${messageId}`,
    );
    return { token, number: t.number ?? 0, fileKey: t.fileKey, messageId };
  }

  /** support_web_ticket: the ticket behind a link; reading it clears its unread count. */
  async webView(token: string): Promise<ThreadView> {
    const t = await this.byToken(this.db, token);
    if (!t) throw ticketNotFound();
    await this.repo.markRead(this.db, t.id, 'user');
    return this.thread(t.id, 'web');
  }

  /** support_web_reply */
  async webReply(dto: WebReplyDto): Promise<ThreadView> {
    let id = '';
    const notices = await this.db.transaction(async (tx) => {
      const t = await this.byToken(tx, dto.token, true);
      id = t?.id ?? '';
      return this.userReply(tx, t, null, dto.body, dto.files);
    });
    await this.deliver(notices);
    return this.thread(id, 'web');
  }

  /** support_web_attach */
  async webAttach(
    token: string,
    messageId: string,
    files: unknown,
  ): Promise<ThreadView> {
    const t = await this.db.transaction(async (tx) => {
      const t = await this.byToken(tx, token);
      if (!t) throw ticketNotFound();
      await this.attachTo(tx, t, messageId, files);
      return t;
    });
    return this.thread(t.id, 'web');
  }

  /** support_web_close */
  async webClose(token: string): Promise<ThreadView> {
    const t = await this.db.transaction(async (tx) => {
      const t = await this.byToken(tx, token, true);
      if (!t) throw ticketNotFound();
      if (t.status !== 'closed') await this.move(tx, t, 'closed', false, null);
      return t;
    });
    return this.thread(t.id, 'web');
  }

  /** A file into a website ticket's folder, with its link token. */
  async webUpload(
    token: string,
    file: UploadedFile | undefined,
  ): Promise<StoredFile> {
    const t = await this.byToken(this.db, token);
    if (!t) throw ticketNotFound();
    return this.files.upload(t, file, USER_CLOSED);
  }

  /** A file of the website ticket behind the link token. */
  webReadFile(token: string, path: string) {
    const hash = WEB_TOKEN.test(token) ? tokenHash(token) : null;
    return this.files.read(
      path,
      (t) => !!hash && t.userId === null && t.webTokenHash === hash,
    );
  }

  // ----------------------------------------------------- the admin panel

  /** admin_support_tickets: every ticket, latest activity first, a page at a time. */
  async adminList(q: PageQuery): Promise<Page<AdminTicketView>> {
    const after = decodeCursor<{ at?: unknown; id?: unknown }>(q.cursor);
    if (
      q.cursor &&
      (typeof after?.at !== 'string' ||
        !CURSOR_AT.test(after.at) ||
        typeof after.id !== 'string' ||
        !UUID.test(after.id))
    )
      throw Errors.badRequest('Invalid cursor', 'INVALID_CURSOR');
    const rows = await this.repo.adminPage(
      q.limit + 1,
      q.cursor
        ? { at: after!.at as string, id: after!.id as string }
        : undefined,
    );
    const page = rows.slice(0, q.limit);
    const last = page[page.length - 1];
    return {
      items: page.map(withoutCursor),
      nextCursor:
        rows.length > q.limit && last
          ? encodeCursor({ at: last.cursorAt, id: last.id })
          : null,
    };
  }

  /** Tickets to answer, for the panel's sidebar badge (its direct support_tickets count). */
  async adminSummary(): Promise<{ toAnswer: number }> {
    return { toAnswer: await this.repo.countToAnswer() };
  }

  /** admin_support_thread: the whole ticket; opening it marks it read for support. */
  async adminView(id: string): Promise<ThreadView> {
    await this.repo.markRead(this.db, id, 'admin');
    return this.thread(id, 'admin');
  }

  /**
   * admin_support_reply: support answers. Open and in-progress tickets move to
   * waiting on the person unless another state is given; the person is told.
   */
  async adminReply(
    admin: AuthUser,
    id: string,
    dto: AdminReplyDto,
  ): Promise<ThreadView> {
    const body = clean(dto.body, LIMITS.body);
    const notices = await this.db.transaction(async (tx) => {
      const t = await this.repo.find(tx, { id }, true);
      if (!t) throw ticketNotFound();
      if (t.status === 'closed')
        throw Errors.rule(ADMIN_CLOSED, 'TICKET_CLOSED');
      const files = await this.files.check(t, dto.files);
      if (!body && !files.length) throw this.needWords();
      const mid = await this.post(
        tx,
        t,
        admin.id,
        true,
        'message',
        body,
        files,
      );
      const next =
        dto.status ||
        (t.status === 'open' || t.status === 'in_progress'
          ? 'waiting_on_user'
          : null);
      if (next && next !== t.status)
        await this.move(tx, t, next, true, admin.id);
      await this.repo.logAdminAction(tx, {
        actor: admin.id,
        action: 'support_reply',
        ticket: t,
        summary: left(body || '(file)', LIMITS.logSummary),
      });
      return [
        () => this.tellUser(t, next === 'resolved', body, `support:${mid}`),
      ];
    });
    await this.deliver(notices);
    return this.thread(id, 'admin');
  }

  /** admin_support_set: a ticket's state and priority, each in the audit log. */
  async adminSet(
    admin: AuthUser,
    id: string,
    dto: AdminSetDto,
  ): Promise<ThreadView> {
    const notices = await this.db.transaction(async (tx) => {
      const t = await this.repo.find(tx, { id }, true);
      if (!t) throw ticketNotFound();
      const notices: Notice[] = [];
      const { priority, status } = dto;
      if (priority != null && priority !== t.priority) {
        if (!(TICKET_PRIORITIES as readonly string[]).includes(priority))
          throw Errors.badRequest('Unknown priority', 'UNKNOWN_PRIORITY');
        await this.repo.setPriority(tx, t.id, priority);
        await this.repo.logAdminAction(tx, {
          actor: admin.id,
          action: 'support_priority',
          ticket: t,
          summary: priority,
        });
      }
      if (status != null && status !== t.status) {
        await this.move(tx, t, status, true, admin.id);
        if (status === 'resolved')
          notices.push(() =>
            this.tellUser(
              t,
              true,
              '',
              `support:resolved:${t.id}:${new Date().toISOString()}`,
            ),
          );
        await this.repo.logAdminAction(tx, {
          actor: admin.id,
          action: 'support_status',
          ticket: t,
          summary: status,
        });
      }
      return notices;
    });
    await this.deliver(notices);
    return this.thread(id, 'admin');
  }

  /** A file from support into a ticket's folder (any ticket that isn't closed). */
  async adminUpload(
    id: string,
    file: UploadedFile | undefined,
  ): Promise<StoredFile> {
    const t = await this.repo.find(this.db, { id });
    if (!t) throw ticketNotFound();
    return this.files.upload(t, file, ADMIN_CLOSED);
  }

  /** Any ticket's file, for support. */
  adminReadFile(path: string) {
    return this.files.read(path, () => true);
  }

  // ------------------------------------------------------------ tidying up

  /**
   * support_private.sweep (cron support-sweep): tickets resolved for 7 days,
   * or waiting on the person for 14, are closed. Returns how many.
   */
  async sweep(): Promise<number> {
    let closed = 0;
    for (const id of await this.repo.dueForSweep()) {
      const moved = await this.db.transaction(async (tx) => {
        const t = await this.repo.lockIfDue(tx, id);
        if (!t) return false;
        await this.move(tx, t, 'closed', true, null);
        return true;
      });
      if (moved) closed++;
    }
    return closed;
  }

  // -------------------------------------------------------------- helpers

  /** The whole conversation, as the app, the website and the panel show it. */
  async thread(id: string, as: Viewer): Promise<ThreadView> {
    const rows = await this.repo.thread(this.db, id);
    if (!rows) throw ticketNotFound();
    const { ticket: t, messages } = rows;
    const admin = as === 'admin';
    const view: ThreadView = {
      id: t.id,
      number: t.number ?? 0,
      subject: t.subject,
      category: t.category,
      status: t.status,
      priority: t.priority,
      source: t.source,
      name: t.name,
      email: t.email,
      phone: t.phone,
      clubId: t.clubId,
      clubName: t.clubName,
      userId: admin ? t.userId : null,
      fileKey: t.fileKey,
      createdAt: t.createdAt,
      updatedAt: t.updatedAt,
      lastMessageAt: t.lastMessageAt,
      resolvedAt: t.resolvedAt,
      closedAt: t.closedAt,
      messages: messages.map((m) => ({
        id: m.id,
        fromAdmin: m.fromAdmin,
        kind: m.kind,
        body: m.body,
        files: m.files,
        at: m.at,
        author: !m.fromAdmin
          ? t.name || 'Customer'
          : !admin
            ? 'Club Manager support'
            : (nonEmpty(m.authorName) ??
              nonEmpty(m.authorEmail?.split('@')[0]) ??
              'Support'),
      })),
    };
    if (as === 'web') {
      delete view.email;
      delete view.phone;
    }
    return view;
  }

  /** The website ticket behind a link token (legacy support_private.web_ticket). */
  private byToken(
    db: DbOrTx,
    token: string,
    lock = false,
  ): Promise<TicketRow | null> {
    if (!WEB_TOKEN.test(token)) return Promise.resolve(null);
    return this.repo.find(db, { webTokenHash: tokenHash(token) }, lock);
  }

  private needWords() {
    return Errors.badRequest(
      'Write a message or add a file',
      'MESSAGE_REQUIRED',
    );
  }

  /**
   * A person's reply (legacy support_private.user_reply): reopens a ticket that
   * was waiting on them or resolved, and tells support.
   */
  private async userReply(
    tx: Tx,
    t: TicketRow | null,
    authorId: string | null,
    rawBody: unknown,
    rawFiles: unknown,
  ): Promise<Notice[]> {
    const body = clean(rawBody, LIMITS.body);
    if (!t) throw ticketNotFound();
    if (t.status === 'closed') throw Errors.rule(USER_CLOSED, 'TICKET_CLOSED');
    const files = await this.files.check(t, rawFiles);
    if (!body && !files.length) throw this.needWords();
    if (
      (await this.repo.countRecentUserMessages(tx, t.id)) >=
      RATES.userMessagesPerHour
    )
      throw Errors.tooMany(
        'Too many messages. Try again in a while.',
        'TOO_MANY_MESSAGES',
      );
    const mid = await this.post(tx, t, authorId, false, 'message', body, files);
    if (t.status === 'waiting_on_user' || t.status === 'resolved')
      await this.move(tx, t, 'open', false, authorId);
    return [
      () =>
        this.tellAdmins(
          t,
          `Ticket #${t.number}: ${t.subject}`,
          `${t.name || 'Customer'}: ${body || 'sent a file'}`,
          `support:${mid}`,
        ),
    ];
  }

  /**
   * Files added to the person's own message right after sending it (legacy
   * support_private.attach): the first message of a new ticket can only get
   * its files once the ticket exists.
   */
  private async attachTo(
    tx: Tx,
    t: TicketRow,
    messageId: string,
    rawFiles: unknown,
  ): Promise<void> {
    const m = await this.repo.findOwnRecentMessage(tx, t.id, messageId);
    if (!m) throw Errors.notFound('Message not found', 'MESSAGE_NOT_FOUND');
    const files = await this.files.check(t, rawFiles);
    const existing = Array.isArray(m.files) ? (m.files as unknown[]) : [];
    if (existing.length + files.length > MAX_FILES_PER_MESSAGE)
      throw Errors.badRequest('Up to 5 files in one message', 'TOO_MANY_FILES');
    await this.repo.setMessageFiles(tx, m.id, [...existing, ...files]);
  }

  /** Moves a ticket along its life, noting the change in the conversation (legacy move). */
  private async move(
    tx: Tx,
    t: TicketRow,
    to: string,
    admin: boolean,
    by: string | null,
  ): Promise<void> {
    if (to === t.status) return;
    if (!canMove(t.status, to, admin))
      throw Errors.rule(moveRefusal(t.status, to), 'INVALID_STATUS_CHANGE');
    await this.repo.setStatus(tx, t.id, to);
    await this.post(tx, t, by, admin, 'event', to);
  }

  /** Adds a message and keeps the ticket's counters right (legacy post). */
  private async post(
    tx: Tx,
    t: TicketRow,
    authorId: string | null,
    admin: boolean,
    kind: 'message' | 'event',
    body: string,
    files: StoredFile[] = [],
  ): Promise<string> {
    const id = await this.repo.insertMessage(tx, {
      ticketId: t.id,
      authorId,
      fromAdmin: admin,
      kind,
      body,
      files,
    });
    if (kind === 'message') await this.repo.noteMessage(tx, t.id, admin);
    else await this.repo.touch(tx, t.id);
    return id;
  }

  private async deliver(notices: Notice[]): Promise<void> {
    for (const n of notices) await n();
  }

  private link(ticketId: string): string {
    const site = this.config.get('APP_PUBLIC_URL').replace(/\/+$/, '');
    return `url:${site}/admin/support/?id=${ticketId}`;
  }

  /** Tells support (owner and support admins) on their phones (legacy tell_admins). */
  private async tellAdmins(
    t: TicketRow,
    title: string,
    body: string,
    key: string,
  ): Promise<void> {
    try {
      await this.notify.toPlatformAdmins(
        {
          kind: 'support_ticket',
          title,
          body: left(body, LIMITS.notice),
          link: this.link(t.id),
          data: { ticket: t.id },
          key,
        },
        ['owner', 'support'],
      );
    } catch (err) {
      this.logger.warn({ err, ticketId: t.id }, 'support alert failed');
    }
  }

  /** Tells the person who opened an app ticket (legacy tell_user). */
  private async tellUser(
    t: TicketRow,
    resolved: boolean,
    body: string,
    key: string,
  ): Promise<void> {
    if (!t.userId) return;
    try {
      await this.notify.send(
        resolved
          ? {
              userId: t.userId,
              clubId: t.clubId,
              kind: 'support_resolved',
              title: `Ticket #${t.number} is resolved`,
              body: 'Reply if you still need help.',
              titleUr: `ٹکٹ #${t.number} حل ہو گیا`,
              bodyUr: 'اگر مزید مدد چاہیے تو جواب دیں۔',
              link: `support:${t.id}`,
              data: { ticket: t.id },
              key,
            }
          : {
              userId: t.userId,
              clubId: t.clubId,
              kind: 'support_reply',
              title: `Reply on ticket #${t.number}`,
              body: left(body || 'A file was shared with you.', LIMITS.notice),
              titleUr: `ٹکٹ #${t.number} پر جواب`,
              bodyUr: left(
                body || 'آپ کو ایک فائل بھیجی گئی ہے۔',
                LIMITS.notice,
              ),
              link: `support:${t.id}`,
              data: { ticket: t.id },
              key,
            },
      );
    } catch (err) {
      this.logger.warn({ err, ticketId: t.id }, 'support alert failed');
    }
  }
}
