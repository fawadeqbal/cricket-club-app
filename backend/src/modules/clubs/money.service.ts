import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { isUniqueViolation } from '../../database/pg-errors.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { AuditRepository } from './audit.repository.js';
import { AuditService } from './audit.service.js';
import {
  type CategoryView,
  type DueView,
  type FeePlanView,
  type SupporterView,
  toCategoryView,
} from './clubs.views.js';
import type {
  CreateCategoryDto,
  CreateDueDto,
  CreateFeePlanDto,
  CreateSupporterDto,
  DuesQuery,
  UpdateDueDto,
  UpdateFeePlanDto,
  UpdateSupporterDto,
} from './dto/money.dto.js';
import { MembersRepository } from './members.repository.js';
import { type DueChanges, MoneyRepository } from './money.repository.js';
import { decodeDayCursor, toPage } from './paging.js';
import { TransactionsRepository } from './transactions.repository.js';

export const CATEGORIES_PRO =
  'Custom categories are a Pro feature. Start the free trial or upgrade to Pro.';

/**
 * Supporters, ledger categories, fee plans and dues (legacy policies:
 * members read all of them; supporters are written by owner, admin and
 * treasurer; custom categories added by them on Pro; fee plans and dues by
 * owner and treasurer; platform admins read dues).
 */
@Injectable()
export class MoneyService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly money: MoneyRepository,
    private readonly memberRows: MembersRepository,
    private readonly ledger: TransactionsRepository,
    private readonly audit: AuditService,
    private readonly auditRows: AuditRepository,
    private readonly entitlements: EntitlementsService,
  ) {}

  // ------------------------------------------------------------ supporters

  listSupporters(clubId: string): Promise<SupporterView[]> {
    return this.money.listSupporters(this.db, clubId);
  }

  async createSupporter(
    club: ClubAccess,
    dto: CreateSupporterDto,
  ): Promise<SupporterView> {
    return this.db.transaction(async (tx) => {
      if (dto.id) {
        const existing = await this.money.findSupporter(tx, dto.id);
        if (existing && existing.clubId !== club.clubId)
          throw Errors.conflict(
            'This id belongs to another record',
            'ID_TAKEN',
          );
        if (existing)
          return (await this.money.updateSupporter(tx, dto.id, {
            name: dto.name,
            ...(dto.phone !== undefined ? { phone: dto.phone } : {}),
            ...(dto.type !== undefined ? { type: dto.type } : {}),
          }))!;
      }
      const row = await this.money.insertSupporter(tx, {
        ...(dto.id ? { id: dto.id } : {}),
        clubId: club.clubId,
        name: dto.name,
        phone: dto.phone ?? null,
        ...(dto.type !== undefined ? { type: dto.type } : {}),
      });
      if (!row)
        throw Errors.conflict('This id belongs to another record', 'ID_TAKEN');
      return row;
    });
  }

  async updateSupporter(
    club: ClubAccess,
    id: string,
    dto: UpdateSupporterDto,
  ): Promise<SupporterView> {
    await this.supporterInClub(this.db, club.clubId, id);
    const row = await this.money.updateSupporter(this.db, id, {
      ...(dto.name !== undefined ? { name: dto.name } : {}),
      ...(dto.phone !== undefined ? { phone: dto.phone } : {}),
      ...(dto.type !== undefined ? { type: dto.type } : {}),
    });
    if (!row) throw supporterNotFound();
    return row;
  }

  /** Entries from the supporter stay, without the link (logged as Supabase did). */
  async removeSupporter(
    user: AuthUser,
    club: ClubAccess,
    id: string,
  ): Promise<void> {
    await this.db.transaction(async (tx) => {
      await this.supporterInClub(tx, club.clubId, id);
      const entries = await this.auditRows.snapshotsWhere(
        tx,
        'transactions',
        'supporter_id',
        id,
      );
      if (entries.length) await this.ledger.clearLink(tx, 'supporterId', id);
      await this.money.deleteSupporter(tx, id);
      for (const entry of entries)
        await this.audit.updated(tx, 'transactions', entry, user.id);
    });
  }

  private async supporterInClub(db: DbOrTx, clubId: string, id: string) {
    const row = await this.money.findSupporter(db, id);
    if (!row || row.clubId !== clubId) throw supporterNotFound();
    return row;
  }

  // ------------------------------------------------------------ categories

  async listCategories(
    clubId: string,
    direction?: 'in' | 'out',
  ): Promise<CategoryView[]> {
    return (await this.money.listCategories(this.db, clubId, direction)).map(
      toCategoryView,
    );
  }

  /** Legacy "pro custom categories": only while the club is on Pro (or a trial). */
  async createCategory(
    club: ClubAccess,
    dto: CreateCategoryDto,
  ): Promise<CategoryView> {
    if (!(await this.entitlements.isPro(club.clubId)))
      throw Errors.planRequired(CATEGORIES_PRO, 'PLAN_REQUIRED');
    return toCategoryView(
      await this.money.insertCategory(this.db, {
        clubId: club.clubId,
        name: dto.name,
        direction: dto.direction,
      }),
    );
  }

  // ------------------------------------------------------------- fee plans

  listFeePlans(clubId: string): Promise<FeePlanView[]> {
    return this.money.listFeePlans(this.db, clubId);
  }

  createFeePlan(club: ClubAccess, dto: CreateFeePlanDto): Promise<FeePlanView> {
    return this.money.insertFeePlan(this.db, {
      clubId: club.clubId,
      type: dto.type,
      amountPkr: dto.amountPkr,
    });
  }

  async updateFeePlan(
    club: ClubAccess,
    id: string,
    dto: UpdateFeePlanDto,
  ): Promise<FeePlanView> {
    await this.feePlanInClub(club.clubId, id);
    const row = await this.money.updateFeePlan(this.db, id, {
      ...(dto.type !== undefined ? { type: dto.type } : {}),
      ...(dto.amountPkr !== undefined ? { amountPkr: dto.amountPkr } : {}),
    });
    if (!row) throw feePlanNotFound();
    return row;
  }

  async removeFeePlan(club: ClubAccess, id: string): Promise<void> {
    await this.feePlanInClub(club.clubId, id);
    await this.money.deleteFeePlan(this.db, id);
  }

  private async feePlanInClub(clubId: string, id: string) {
    const row = await this.money.findFeePlan(this.db, id);
    if (!row || row.clubId !== clubId) throw feePlanNotFound();
    return row;
  }

  // ------------------------------------------------------------------ dues

  async listDues(clubId: string, q: DuesQuery): Promise<Page<DueView>> {
    const rows = await this.money.listDues(this.db, clubId, {
      limit: q.limit,
      after: decodeDayCursor(q.cursor),
      memberId: q.memberId,
      status: q.status,
    });
    return toPage(
      rows,
      q.limit,
      (r) => ({ date: r.period, id: r.id }),
      (r) => r,
    );
  }

  async createDue(club: ClubAccess, dto: CreateDueDto): Promise<DueView> {
    await this.memberInClub(club.clubId, dto.memberId);
    try {
      return await this.money.insertDue(this.db, {
        clubId: club.clubId,
        memberId: dto.memberId,
        period: dto.period,
        amountPkr: dto.amountPkr,
        ...(dto.status !== undefined ? { status: dto.status } : {}),
      });
    } catch (err) {
      if (isUniqueViolation(err, 'dues_member_id_period_key'))
        throw dueExists();
      throw err;
    }
  }

  async updateDue(
    club: ClubAccess,
    id: string,
    dto: UpdateDueDto,
  ): Promise<DueView> {
    await this.dueInClub(club.clubId, id);
    if (dto.memberId !== undefined)
      await this.memberInClub(club.clubId, dto.memberId);
    const set: DueChanges = {};
    if (dto.memberId !== undefined) set.memberId = dto.memberId;
    if (dto.period !== undefined) set.period = dto.period;
    if (dto.amountPkr !== undefined) set.amountPkr = dto.amountPkr;
    if (dto.status !== undefined) set.status = dto.status;
    try {
      const row = await this.money.updateDue(this.db, id, set);
      if (!row) throw dueNotFound();
      return row;
    } catch (err) {
      if (isUniqueViolation(err, 'dues_member_id_period_key'))
        throw dueExists();
      throw err;
    }
  }

  async removeDue(club: ClubAccess, id: string): Promise<void> {
    await this.dueInClub(club.clubId, id);
    await this.money.deleteDue(this.db, id);
  }

  private async dueInClub(clubId: string, id: string) {
    const row = await this.money.findDue(this.db, id);
    if (!row || row.clubId !== clubId) throw dueNotFound();
    return row;
  }

  private async memberInClub(clubId: string, memberId: string) {
    if (!(await this.memberRows.findInClub(this.db, clubId, memberId)))
      throw Errors.rule('Member not found in this club', 'MEMBER_NOT_FOUND');
  }
}

const supporterNotFound = () =>
  Errors.notFound('Supporter not found', 'SUPPORTER_NOT_FOUND');
const feePlanNotFound = () =>
  Errors.notFound('Fee plan not found', 'FEE_PLAN_NOT_FOUND');
const dueNotFound = () => Errors.notFound('Due not found', 'DUE_NOT_FOUND');
const dueExists = () =>
  Errors.conflict(
    'This member already has a due for that period',
    'DUE_EXISTS',
  );
