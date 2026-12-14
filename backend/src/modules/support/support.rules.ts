import { sha256 } from '../../common/utils/crypto.js';

/** What a ticket can be about (support_tickets.category). Anything else becomes 'general'. */
export const TICKET_CATEGORIES = [
  'general',
  'account',
  'billing',
  'scoring',
  'live',
  'bug',
  'other',
] as const;

/**
 * A ticket's life (supabase/migrations/20270118000000_support_tickets.sql):
 *
 *   open ──► in_progress ──► waiting_on_user ──► resolved ──► closed
 *     ▲                              │               │
 *     └──────── the person replies ──┴───────────────┘
 */
export const TICKET_STATUSES = [
  'open',
  'in_progress',
  'waiting_on_user',
  'resolved',
  'closed',
] as const;
export type TicketStatus = (typeof TICKET_STATUSES)[number];

export const TICKET_PRIORITIES = ['low', 'normal', 'high', 'urgent'] as const;

/** At most this many files in one message (legacy support_private.files / attach). */
export const MAX_FILES_PER_MESSAGE = 5;
/** Longest message body, subject and the other fields, as support_private.clean cut them. */
export const LIMITS = {
  body: 5000,
  subject: 140,
  name: 80,
  email: 160,
  phone: 30,
  fileName: 120,
  /** Previews in the person's list and the panel's list. */
  myPreview: 140,
  adminPreview: 160,
  /** Notification bodies. */
  notice: 140,
  /** admin_actions.summary of a reply. */
  logSummary: 200,
} as const;

/** Rate rules, as the SQL functions had them. */
export const RATES = {
  /** support_open: tickets one person opens in an hour. */
  appTicketsPerHour: 5,
  /** user_reply: messages (and their own state changes) the person writes on one ticket in an hour. */
  userMessagesPerHour: 30,
  /** support_web_open: tickets from one IP address in an hour. */
  webPerOriginPerHour: 5,
  /** support_web_open: tickets from one email address in an hour. */
  webPerEmailPerHour: 3,
  /** support_web_open: website tickets from everyone in a minute. */
  webPerMinute: 30,
} as const;

/**
 * Where a ticket may move from each state (legacy support_private.move). Only
 * an admin reopens a closed ticket; the person opens a new one instead.
 */
export function canMove(from: string, to: string, admin: boolean): boolean {
  switch (from) {
    case 'open':
      return ['in_progress', 'waiting_on_user', 'resolved', 'closed'].includes(
        to,
      );
    case 'in_progress':
      return ['open', 'waiting_on_user', 'resolved', 'closed'].includes(to);
    case 'waiting_on_user':
      return ['open', 'in_progress', 'resolved', 'closed'].includes(to);
    case 'resolved':
      return ['open', 'closed'].includes(to);
    case 'closed':
      return to === 'open' && admin;
    default:
      return false;
  }
}

/** "A resolved ticket can't be moved to waiting on user" (the legacy wording). */
export const moveRefusal = (from: string, to: string | null | undefined) =>
  `A ${from.replace(/_/g, ' ')} ticket can't be moved to ${(to ?? '?').replace(/_/g, ' ')}`;

/** A category the table accepts; anything else is 'general' (legacy support_open / support_web_open). */
export const categoryOf = (value: unknown): string =>
  typeof value === 'string' &&
  (TICKET_CATEGORIES as readonly string[]).includes(value)
    ? value
    : 'general';

/** The first `n` characters (code points, as Postgres left() counts them). */
export function left(value: string, n: number): string {
  if (value.length <= n) return value;
  const chars = Array.from(value);
  return chars.length <= n ? value : chars.slice(0, n).join('');
}

// Control characters except tab, line feed and carriage return.
// oxlint-disable-next-line no-control-regex
const CONTROL = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g;

/**
 * Legacy support_private.clean: drops control characters (keeping tabs and
 * line breaks), trims spaces at both ends and keeps the first `n` characters.
 */
export function clean(value: unknown, n: number): string {
  const text = typeof value === 'string' ? value : '';
  return left(text.replace(CONTROL, '').replace(/^ +| +$/g, ''), n);
}

/** sha256 of a website ticket's private link token (legacy support_private.token_hash). */
export const tokenHash = (token: string): string => sha256(token);

/** A website ticket's private link token: 64 hex characters. */
export const WEB_TOKEN = /^[0-9a-f]{64}$/;

/** The email check of the Contact us form (support_web_open). */
export const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

/** A file of a ticket: `t/<file key>/<name>` in the support-files bucket. */
export const FILE_PATH =
  /^t\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\/([A-Za-z0-9._-]{1,200})$/;

/**
 * A file name safe in a storage path (as the app and the panel made them):
 * letters, digits, dot, dash and underscore, at most 80 characters, never empty.
 */
export function safeFileName(name: string): string {
  let s = name
    .trim()
    .replace(/[^A-Za-z0-9._-]+/g, '_')
    .replace(/_+/g, '_')
    .replace(/\.{2,}/g, '.')
    .replace(/^[._]+/, '');
  if (s.length > 80) {
    const dot = s.lastIndexOf('.');
    const ext = dot > 0 && s.length - dot <= 6 ? s.slice(dot) : '';
    s = s.slice(0, 80 - ext.length) + ext;
  }
  return s || 'file';
}

/** A name shown for a file: at most 120 characters (NUL, which jsonb refuses, dropped). */
export const displayName = (name: string): string =>
  left(name.replace(/\0/g, ''), LIMITS.fileName);
