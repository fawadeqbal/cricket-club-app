import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser } from '../access/auth-user.js';
import { AdminClubsRepository } from './admin-clubs.repository.js';
import { AdminLogRepository } from './admin-log.repository.js';
import type {
  SetClubNotesDto,
  SetClubStatusDto,
  AdminUpdateClubDto,
} from './dto/admin-clubs.dto.js';
import { readKeyset, toPage, UUID_ID } from './paging.js';

type Rows<K extends keyof AdminClubsRepository> = Awaited<
  ReturnType<AdminClubsRepository[K]>
>;

/** A club as the panel's Clubs list shows it (legacy admin_clubs() row). */
export type AdminClubView = NonNullable<Rows<'summary'>>;
export type AdminMemberView = Rows<'members'>[number]['m'] & {
  clubName: string;
  /** The member's sign-in e-mail, or '' without an account. */
  email: string;
};
export type AdminMatchView = Rows<'matches'>[number];
export type AdminPaymentView = Rows<'payments'>[number]['p'] & {
  clubName: string;
  /** The club whose invite code was used, or null. */
  referrerName: string | null;
};
export type AdminTournamentView = Rows<'tournaments'>[number];
export type AdminBillingView = Rows<'billing'>[number];
export type AdminTeamView = Rows<'teams'>[number];

/** Everything the panel's club page shows. */
export interface AdminClubDetail {
  club: AdminClubView;
  members: AdminMemberView[];
  matches: AdminMatchView[];
  payments: AdminPaymentView[];
  tournaments: AdminTournamentView[];
  billing: AdminBillingView[];
  teams: AdminTeamView[];
}

export const CONFIRM_DELETE = 'DELETE';

const notFound = () => Errors.notFound('Club not found', 'CLUB_NOT_FOUND');

/**
 * The panel's clubs: the list with its numbers, one club's page, and the club
 * actions that belong to the platform. Ports admin_clubs(), admin_set_status(),
 * admin_set_notes(), admin_delete_club() and the "platform reads/edits clubs"
 * policies (supabase/migrations: platform_admin, admin_panel).
 */
@Injectable()
export class AdminClubsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly clubs: AdminClubsRepository,
    private readonly log: AdminLogRepository,
    private readonly events: DomainEvents,
  ) {}

  async list(q: PageQuery): Promise<Page<AdminClubView>> {
    const after = readKeyset(q.cursor, UUID_ID);
    const rows = await this.clubs.list(this.db, q.limit + 1, after);
    return toPage(
      rows,
      q.limit,
      (r) => ({ at: r.cursorAt, id: r.club.id }),
      (r) => r.club,
    );
  }

  async detail(clubId: string): Promise<AdminClubDetail> {
    const club = await this.clubs.summary(this.db, clubId);
    if (!club) throw notFound();
    const [members, matches, payments, tournaments, billing, teams] =
      await Promise.all([
        this.clubs.members(this.db, clubId),
        this.clubs.matches(this.db, clubId),
        this.clubs.payments(this.db, clubId),
        this.clubs.tournaments(this.db, clubId),
        this.clubs.billing(this.db, clubId),
        this.clubs.teams(this.db, clubId),
      ]);
    return {
      club,
      members: members.map((r) => ({
        ...r.m,
        clubName: r.clubName,
        email: r.email ?? '',
      })),
      matches,
      payments: payments.map((r) => ({
        ...r.p,
        clubName: r.clubName,
        referrerName: r.referrerName,
      })),
      tournaments,
      billing,
      teams,
    };
  }

  /** The panel's "Edit club" (name and city). */
  async update(
    clubId: string,
    dto: AdminUpdateClubDto,
  ): Promise<{ id: string; name: string; city: string }> {
    const set = {
      ...(dto.name !== undefined ? { name: dto.name } : {}),
      ...(dto.city !== undefined ? { city: dto.city } : {}),
    };
    const row = Object.keys(set).length
      ? await this.clubs.rename(this.db, clubId, set)
      : await this.clubs.summary(this.db, clubId);
    if (!row) throw notFound();
    return { id: row.id, name: row.name, city: row.city };
  }

  /**
   * Suspends a club (read-only for its members) or turns it back on. The
   * club's owner, admins and treasurer hear about it (club.status.changed).
   */
  async setStatus(
    clubId: string,
    dto: SetClubStatusDto,
  ): Promise<{ id: string; status: string; suspendedReason: string | null }> {
    // The panel sends `reason || null`.
    const reason = dto.reason?.trim() ? dto.reason : null;
    const { row, previous } = await this.db.transaction(async (tx) => {
      const current = await this.clubs.lockStatus(tx, clubId);
      if (!current) throw notFound();
      return {
        row: await this.clubs.setStatus(tx, clubId, dto.status, reason),
        previous: current.status,
      };
    });
    if (row.status !== previous)
      this.events.emit('club.status.changed', {
        clubId,
        status: row.status,
        previousStatus: previous,
        reason: row.suspendedReason,
      });
    return row;
  }

  /** Notes only admins see (null clears them). */
  async setNotes(
    clubId: string,
    dto: SetClubNotesDto,
  ): Promise<{ id: string; notes: string }> {
    const row = await this.clubs.setNotes(this.db, clubId, dto.notes ?? '');
    if (!row) throw notFound();
    return row;
  }

  /** Deletes the club and everything in it, for everyone. Logged in the panel's audit. */
  async delete(
    user: AuthUser,
    clubId: string,
    confirm: string | undefined,
  ): Promise<void> {
    if (confirm !== CONFIRM_DELETE)
      throw Errors.badRequest(
        'Type DELETE to confirm deleting the club.',
        'CONFIRMATION_REQUIRED',
      );
    await this.db.transaction(async (tx) => {
      const name = await this.clubs.delete(tx, clubId);
      if (name === null) throw notFound();
      await this.log.insert(tx, {
        actor: user.id,
        action: 'club.delete',
        targetType: 'club',
        targetId: clubId,
        targetName: name,
        summary: 'Deleted the club and everything in it',
      });
    });
  }
}
