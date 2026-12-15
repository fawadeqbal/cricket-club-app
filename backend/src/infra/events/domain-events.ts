/**
 * Things that happened, for other areas to react to (notifications, realtime,
 * admin alerts). They replace the database triggers in supabase/migrations
 * (notify_private.on_*, admin_actions_from_billing).
 *
 * Rules:
 * - Emit after the transaction commits, never inside it: a listener must not
 *   see (or act on) a change that then rolls back.
 * - Payloads carry ids and the fields that changed; a listener loads anything
 *   else it needs.
 * - Add new events here; listeners use @OnEvent('<name>').
 * - An area that needs an event only it emits and listens to can declare it
 *   in its own `<area>.events.ts` with module augmentation:
 *     declare module '../../infra/events/domain-events.js' {
 *       interface DomainEventMap { 'live.studio.down': { since: string | null } }
 *     }
 */
export interface DomainEventMap {
  /** A person signed up (first sign-in). */
  'auth.user.created': { userId: string; email: string | null };
  /** A device session ended (signed out, ended from another device, by an admin, or token theft). */
  'auth.session.ended': { userId: string; sessionId: string; reason: string };
  /** A person deleted their account. */
  'auth.user.deleted': { userId: string };

  /** A member row got a sign-in linked (joined with the invite code, or added with their account). Legacy on_member. */
  'club.member.linked': {
    clubId: string;
    memberId: string;
    profileId: string;
    previousProfileId: string | null;
    role: string;
  };
  /** A club was suspended or reactivated. Legacy on_club_status. */
  'club.status.changed': {
    clubId: string;
    status: string;
    previousStatus: string;
    reason: string | null;
  };
  /** A club was referred by another club. Legacy on_referred. */
  'club.referred': {
    clubId: string;
    referredBy: string | null;
    previousReferredBy: string | null;
  };
  /** A ledger entry was added. Legacy on_transaction. */
  'money.transaction.created': {
    clubId: string;
    transactionId: string;
    direction: 'in' | 'out';
    amountPkr: number;
    category: string;
    memberId: string | null;
    createdBy: string | null;
  };

  /** A match was created, or its status or result changed. Legacy on_match. */
  'match.changed': {
    matchId: string;
    clubId: string;
    created: boolean;
    status: string;
    previousStatus: string | null;
    result: string;
    previousResult: string | null;
  };
  /**
   * The match's public score card changed (live push to followers). Legacy on_match_card:
   * listeners diff `card` against `previousCard` to find wickets, boundaries, results.
   */
  'match.card.changed': {
    matchId: string;
    clubId: string;
    shortId: string | null;
    isPublic: boolean;
    card: unknown;
    previousCard: unknown;
  };

  /** A billing event was recorded (payment, refund, grant, plan change). Legacy on_billing + admin_actions_from_billing. */
  'billing.event.created': {
    billingEventId: string;
    clubId: string;
    kind: string;
    amountPkr: number;
    note: string;
    actor: string | null;
  };
  /** A Pro payment request was approved or rejected. Legacy on_payment_decided. */
  'billing.payment.decided': {
    paymentRequestId: string;
    clubId: string;
    status: string;
    previousStatus: string;
  };
  /** A club earned a referral reward. Legacy on_reward. */
  'billing.referral.rewarded': { rewardId: string; clubId: string };

  /**
   * A camera link stopped for good: the scorer stopped it (or ended it before any
   * camera came), an admin stopped it, its camera page reported it ended, it was
   * deleted, or the end-stale-links sweep ended it (`stale`). The facebook area
   * ends the link's Facebook lives at once (legacy trigger live_cameras_ended ->
   * fb_private.end_live; the end-stale-lives sweep catches any it missed). May
   * fire more than once for one camera: listeners must not mind.
   */
  'live.camera.stopped': {
    cameraId: string;
    clubId: string;
    reason: 'stopped' | 'ended' | 'admin' | 'deleted' | 'stale' | (string & {});
  };
  /**
   * The scorer took Facebook places off a link during its live (one page,
   * or every Facebook place). The facebook area ends those places' videos
   * at once; the website and the other places go on. `removed` holds the
   * destination ids taken off; `mainRemoved` the main one's id when it went.
   */
  'live.camera.places.removed': {
    cameraId: string;
    clubId: string;
    removed: string[];
    mainRemoved: string | null;
  };
  /** A stream destination was deleted. Legacy trigger t_forget_fb_page (facebook forgets the page). */
  'live.destination.deleted': {
    destinationId: string;
    clubId: string;
    fbPageId: string | null;
  };

  /** An announcement was published. Legacy on_announcement. */
  'platform.announcement.published': { announcementId: string };

  /** Notification rows were written; push them to devices. Legacy notify_private.after_insert. */
  'notifications.created': { notificationIds: string[] };
}

export type DomainEventName = keyof DomainEventMap;
