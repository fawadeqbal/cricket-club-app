import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { AuditRepository } from './audit.repository.js';
import { AuditService } from './audit.service.js';
import type { AdminFundGoalView, FundGoalView } from './clubs.views.js';
import type {
  CreateFundGoalDto,
  UpdateFundGoalDto,
} from './dto/fund-goals.dto.js';
import {
  type FundGoalChanges,
  FundGoalsRepository,
} from './fund-goals.repository.js';
import { toPage, withoutCursorAt } from './paging.js';
import { TransactionsRepository } from './transactions.repository.js';

export const FUND_GOALS_PRO =
  'Fund goals are a Pro feature. Start the free trial or upgrade to Pro.';

/**
 * Fund goals (legacy fund_goals policies): members and platform admins
 * read; owner, admin and treasurer add and edit them while the plan has
 * fund goals (club_has 'fund_goals'), and delete them on Pro (club_is_pro).
 * Payments towards a deleted goal stay in the ledger.
 */
@Injectable()
export class FundGoalsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly goals: FundGoalsRepository,
    private readonly ledger: TransactionsRepository,
    private readonly audit: AuditService,
    private readonly auditRows: AuditRepository,
    private readonly entitlements: EntitlementsService,
  ) {}

  list(clubId: string): Promise<FundGoalView[]> {
    return this.goals.listByClub(this.db, clubId);
  }

  async adminList(q: PageQuery): Promise<Page<AdminFundGoalView>> {
    const rows = await this.goals.adminList(this.db, q.limit, q.cursor);
    return toPage(
      rows,
      q.limit,
      (r) => ({ at: r.cursorAt, id: r.id }),
      withoutCursorAt,
    );
  }

  async create(
    club: ClubAccess,
    dto: CreateFundGoalDto,
  ): Promise<FundGoalView> {
    if (dto.id) return this.upsert(club, dto.id, dto);
    return this.db.transaction(async (tx) => {
      await this.assertPlanHasGoals(tx, club.clubId);
      const row = await this.goals.insert(tx, {
        clubId: club.clubId,
        title: dto.title,
        targetPkr: dto.targetPkr,
        deadline: dto.deadline ?? null,
      });
      return (await this.goals.withRaised(tx, row!.id))!;
    });
  }

  /** PUT /clubs/:clubId/fund-goals/:fundGoalId: the app's outbox (legacy upsert). */
  async upsert(
    club: ClubAccess,
    id: string,
    dto: CreateFundGoalDto,
  ): Promise<FundGoalView> {
    if (dto.id !== undefined && dto.id !== id)
      throw Errors.badRequest(
        'The id in the body is not the one in the address',
        'ID_MISMATCH',
      );
    return this.db.transaction(async (tx) => {
      await this.assertPlanHasGoals(tx, club.clubId);
      const existing = await this.goals.findById(tx, id);
      if (existing && existing.clubId !== club.clubId)
        throw Errors.conflict('This id belongs to another record', 'ID_TAKEN');
      const inserted = existing
        ? undefined
        : await this.goals.insert(tx, {
            id,
            clubId: club.clubId,
            title: dto.title,
            targetPkr: dto.targetPkr,
            deadline: dto.deadline ?? null,
          });
      if (!inserted) await this.goals.update(tx, id, this.fieldsOf(dto));
      return (await this.goals.withRaised(tx, id))!;
    });
  }

  async update(
    club: ClubAccess,
    id: string,
    dto: UpdateFundGoalDto,
  ): Promise<FundGoalView> {
    return this.db.transaction(async (tx) => {
      await this.findInClub(tx, club.clubId, id);
      await this.assertPlanHasGoals(tx, club.clubId);
      await this.goals.update(tx, id, this.fieldsOf(dto));
      return (await this.goals.withRaised(tx, id))!;
    });
  }

  /**
   * Swipe to delete (legacy swipe_deletes): Pro clubs only. Entries towards
   * the goal lose the link (the foreign key's SET NULL, logged as an update
   * of each entry, as Supabase did).
   */
  async remove(user: AuthUser, club: ClubAccess, id: string): Promise<void> {
    await this.db.transaction(async (tx) => {
      await this.findInClub(tx, club.clubId, id);
      if (!(await this.entitlements.isPro(club.clubId, tx)))
        throw Errors.planRequired(FUND_GOALS_PRO, 'PLAN_REQUIRED');
      const entries = await this.auditRows.snapshotsWhere(
        tx,
        'transactions',
        'fund_goal_id',
        id,
      );
      if (entries.length) await this.ledger.clearLink(tx, 'fundGoalId', id);
      await this.goals.delete(tx, id);
      for (const entry of entries)
        await this.audit.updated(tx, 'transactions', entry, user.id);
    });
  }

  private async findInClub(db: DbOrTx, clubId: string, id: string) {
    const row = await this.goals.findInClub(db, clubId, id);
    if (!row)
      throw Errors.notFound('Fund goal not found', 'FUND_GOAL_NOT_FOUND');
    return row;
  }

  private assertPlanHasGoals(db: DbOrTx, clubId: string): Promise<void> {
    return this.entitlements.assertFeature(
      clubId,
      'fundGoals',
      FUND_GOALS_PRO,
      db,
    );
  }

  private fieldsOf(dto: UpdateFundGoalDto): FundGoalChanges {
    const set: FundGoalChanges = {};
    if (dto.title !== undefined) set.title = dto.title;
    if (dto.targetPkr !== undefined) set.targetPkr = dto.targetPkr;
    if (dto.deadline !== undefined) set.deadline = dto.deadline;
    return set;
  }
}
