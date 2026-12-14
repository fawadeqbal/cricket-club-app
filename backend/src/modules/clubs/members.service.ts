import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx, Tx } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { AuditRepository } from './audit.repository.js';
import { AuditService } from './audit.service.js';
import type { AdminMemberView, MemberRow, MemberView } from './clubs.views.js';
import type { CreateMemberDto, UpdateMemberDto } from './dto/members.dto.js';
import {
  type MemberChanges,
  MembersRepository,
  type NewMember,
} from './members.repository.js';
import { toPage, withoutCursorAt } from './paging.js';
import { TransactionsRepository } from './transactions.repository.js';

/** Fee columns only the owner (or a platform admin) may change on an existing member. */
const FEE_FIELDS = [
  'monthlyFee',
  'feePeriod',
  'feePlans',
  'admissionFee',
  'admissionWaived',
] as const satisfies readonly (keyof MemberChanges)[];

/** A member row whose sign-in changed in a transaction, to announce after commit. */
export interface MemberLink {
  row: MemberRow;
  previousProfileId: string | null;
}

/**
 * Club members (legacy club_members policies and triggers: managers add and
 * edit, the owner removes, platform owner/support manage; the plan's member
 * limit; only the owner changes fees; every change goes to the audit log).
 */
@Injectable()
export class MembersService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly members: MembersRepository,
    private readonly ledger: TransactionsRepository,
    private readonly audit: AuditService,
    private readonly auditRows: AuditRepository,
    private readonly entitlements: EntitlementsService,
    private readonly events: DomainEvents,
  ) {}

  list(clubId: string): Promise<MemberView[]> {
    return this.members.listByClub(this.db, clubId);
  }

  async adminList(q: PageQuery): Promise<Page<AdminMemberView>> {
    const rows = await this.members.adminList(this.db, q.limit, q.cursor);
    return toPage(
      rows,
      q.limit,
      (r) => ({ at: r.cursorAt, id: r.id }),
      withoutCursorAt,
    );
  }

  /**
   * Adds a member row inside the caller's transaction: the plan's member
   * limit (legacy enforce_member_limit, skipped when the id already exists,
   * as an upsert of an existing row), then the audit entry. Undefined when a
   * row with this id exists already.
   */
  async insertMember(
    tx: Tx,
    actor: string | null,
    values: NewMember,
  ): Promise<MemberRow | undefined> {
    await this.members.lockNewMembers(tx, values.clubId);
    if (values.id && (await this.members.findById(tx, values.id)))
      return undefined;
    await this.assertRoomForMember(tx, values.clubId);
    const row = await this.members.insert(tx, values);
    if (!row) return undefined;
    await this.audit.inserted(tx, 'club_members', row.id, actor);
    return row;
  }

  /** Changes a member row inside the caller's transaction, with its audit entry. */
  async updateMember(
    tx: Tx,
    actor: string | null,
    id: string,
    set: MemberChanges,
  ): Promise<{ row: MemberRow; previousProfileId: string | null }> {
    const before = await this.audit.snapshot(tx, 'club_members', id);
    if (!before) throw Errors.notFound('Member not found', 'MEMBER_NOT_FOUND');
    const row = await this.members.update(tx, id, set);
    if (!row) throw Errors.notFound('Member not found', 'MEMBER_NOT_FOUND');
    await this.audit.updated(tx, 'club_members', before, actor);
    return {
      row,
      previousProfileId: (before.profile_id as string | null) ?? null,
    };
  }

  /**
   * Tells the other areas that a member row got a sign-in (legacy
   * notify_private.on_member: an active row whose profile_id was set or
   * changed). Call after the transaction commits.
   */
  announceLinks(links: MemberLink[]): void {
    for (const { row, previousProfileId } of links) {
      if (
        !row.profileId ||
        row.profileId === previousProfileId ||
        row.status !== 'active'
      )
        continue;
      this.events.emit('club.member.linked', {
        clubId: row.clubId,
        memberId: row.id,
        profileId: row.profileId,
        previousProfileId,
        role: row.role,
      });
    }
  }

  /** POST /clubs/:clubId/members (legacy insert into club_members). */
  async create(
    user: AuthUser,
    club: ClubAccess,
    dto: CreateMemberDto,
  ): Promise<MemberView> {
    if (dto.id) return this.upsert(user, club, dto.id, dto);
    this.guardOwnerRole(user, club, null, this.fieldsOf(dto));
    const row = await this.db.transaction(async (tx) => {
      const inserted = await this.insertMember(tx, user.id, {
        ...this.fieldsOf(dto),
        clubId: club.clubId,
        name: dto.name,
      });
      return inserted!;
    });
    return row;
  }

  /**
   * PUT /clubs/:clubId/members/:memberId: the app's offline outbox sends
   * every member with an id made on the phone, so a retry still makes one
   * row (legacy PostgREST upsert). A new row follows the insert rules, an
   * existing one the update rules (fee changes need the owner).
   */
  async upsert(
    user: AuthUser,
    club: ClubAccess,
    memberId: string,
    dto: CreateMemberDto,
  ): Promise<MemberView> {
    if (dto.id !== undefined && dto.id !== memberId)
      throw Errors.badRequest(
        'The id in the body is not the one in the address',
        'ID_MISMATCH',
      );
    return this.db.transaction(async (tx) => {
      const existing = await this.members.findById(tx, memberId);
      if (existing && existing.clubId !== club.clubId)
        throw Errors.conflict('This id belongs to another record', 'ID_TAKEN');
      this.guardOwnerRole(
        user,
        club,
        existing?.role ?? null,
        this.fieldsOf(dto),
      );
      if (!existing) {
        const inserted = await this.insertMember(tx, user.id, {
          ...this.fieldsOf(dto),
          id: memberId,
          clubId: club.clubId,
          name: dto.name,
        });
        if (inserted) return inserted;
      }
      const { row } = await this.updateMember(
        tx,
        user.id,
        memberId,
        this.guardFees(user, club, this.fieldsOf(dto)),
      );
      return row;
    });
  }

  /** PATCH /members/:memberId (legacy update on club_members + guard_member_fees). */
  async update(
    user: AuthUser,
    club: ClubAccess,
    memberId: string,
    dto: UpdateMemberDto,
  ): Promise<MemberView> {
    return this.db.transaction(async (tx) => {
      const existing = await this.members.findInClub(tx, club.clubId, memberId);
      if (!existing)
        throw Errors.notFound('Member not found', 'MEMBER_NOT_FOUND');
      this.guardOwnerRole(user, club, existing.role, this.fieldsOf(dto));
      const { row } = await this.updateMember(
        tx,
        user.id,
        memberId,
        this.guardFees(user, club, this.fieldsOf(dto)),
      );
      return row;
    });
  }

  /**
   * DELETE /members/:memberId (legacy "owner removes members"). Their dues
   * go with them; ledger entries stay, without the member (the foreign
   * key's SET NULL, logged as an update of each entry as Supabase did).
   */
  async remove(
    user: AuthUser,
    club: ClubAccess,
    memberId: string,
  ): Promise<void> {
    await this.db.transaction(async (tx) => {
      const before = await this.audit.snapshot(tx, 'club_members', memberId);
      if (!before || before.club_id !== club.clubId)
        throw Errors.notFound('Member not found', 'MEMBER_NOT_FOUND');
      const entries = await this.auditRows.snapshotsWhere(
        tx,
        'transactions',
        'member_id',
        memberId,
      );
      if (entries.length) await this.ledger.clearLink(tx, 'memberId', memberId);
      await this.members.delete(tx, memberId);
      await this.audit.deleted(tx, 'club_members', before, user.id);
      for (const entry of entries)
        await this.audit.updated(tx, 'transactions', entry, user.id);
    });
  }

  /** Legacy enforce_member_limit: the plan's max_members counts active members. */
  private async assertRoomForMember(db: DbOrTx, clubId: string) {
    const limit = await this.entitlements.limit(clubId, 'maxMembers', db);
    if (limit === null) return;
    if ((await this.members.countActive(db, clubId)) >= limit)
      throw Errors.planRequired(
        `Your plan allows up to ${limit} members. Upgrade to Pro for more.`,
        'MEMBER_LIMIT_REACHED',
      );
  }

  /**
   * Legacy guard_member_fees: an update by anyone but the club's owner or a
   * platform admin keeps the member's fees as they were (the rest of the row
   * is still saved, so an edit from a phone with an older copy never fails).
   */
  private guardFees(
    user: AuthUser,
    club: ClubAccess,
    set: MemberChanges,
  ): MemberChanges {
    if (club.role === 'owner' || user.platformRole !== null) return set;
    const kept = { ...set };
    for (const f of FEE_FIELDS) delete kept[f];
    return kept;
  }

  /**
   * Only the club's owner (or a platform admin) may make someone an owner or
   * change an owner's role. The legacy RLS let any manager (admin,
   * treasurer) do it, so they could make themselves owner or demote the
   * owner: closed here on purpose.
   */
  private guardOwnerRole(
    user: AuthUser,
    club: ClubAccess,
    currentRole: string | null,
    set: MemberChanges,
  ): void {
    if (club.role === 'owner' || user.platformRole !== null) return;
    if (set.role === undefined || set.role === currentRole) return;
    if (set.role === 'owner' || currentRole === 'owner')
      throw Errors.forbidden(
        "Only the club's owner can change who owns the club",
        'OWNER_ONLY',
      );
  }

  private fieldsOf(dto: UpdateMemberDto): MemberChanges {
    const set: MemberChanges = {};
    if (dto.name !== undefined) set.name = dto.name;
    if (dto.phone !== undefined) set.phone = dto.phone;
    if (dto.role !== undefined) set.role = dto.role;
    if (dto.status !== undefined) set.status = dto.status;
    if (dto.monthlyFee !== undefined) set.monthlyFee = dto.monthlyFee;
    if (dto.feePeriod !== undefined) set.feePeriod = dto.feePeriod;
    if (dto.feePlans !== undefined) set.feePlans = dto.feePlans;
    if (dto.admissionFee !== undefined) set.admissionFee = dto.admissionFee;
    if (dto.admissionWaived !== undefined)
      set.admissionWaived = dto.admissionWaived;
    if (dto.joinedOn !== undefined) set.joinedOn = dto.joinedOn;
    return set;
  }
}
