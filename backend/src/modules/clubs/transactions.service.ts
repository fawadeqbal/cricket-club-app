import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx, Tx } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { AuditService } from './audit.service.js';
import type {
  AdminTransactionView,
  TransactionRow,
  TransactionView,
} from './clubs.views.js';
import type {
  CreateTransactionDto,
  UpdateTransactionDto,
} from './dto/transactions.dto.js';
import { FundGoalsRepository } from './fund-goals.repository.js';
import { MembersRepository } from './members.repository.js';
import { MoneyRepository } from './money.repository.js';
import { decodeDayCursor, toPage, withoutCursorAt } from './paging.js';
import {
  type TransactionChanges,
  TransactionsRepository,
} from './transactions.repository.js';

/**
 * The club's ledger (legacy transactions policies: members read; owner,
 * admin and treasurer add and edit; platform owner/billing void; nothing is
 * ever deleted, entries are voided. Every insert and update goes to the
 * audit log, and a new entry fires money.transaction.created).
 */
@Injectable()
export class TransactionsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly ledger: TransactionsRepository,
    private readonly memberRows: MembersRepository,
    private readonly money: MoneyRepository,
    private readonly goals: FundGoalsRepository,
    private readonly audit: AuditService,
    private readonly events: DomainEvents,
  ) {}

  async list(clubId: string, q: PageQuery): Promise<Page<TransactionView>> {
    const rows = await this.ledger.listByClub(
      this.db,
      clubId,
      q.limit,
      decodeDayCursor(q.cursor),
    );
    return toPage(
      rows,
      q.limit,
      (r) => ({ date: r.date, id: r.id }),
      (r) => r,
    );
  }

  async adminList(q: PageQuery): Promise<Page<AdminTransactionView>> {
    const rows = await this.ledger.adminList(this.db, q.limit, q.cursor);
    return toPage(
      rows,
      q.limit,
      (r) => ({ at: r.cursorAt, id: r.id }),
      withoutCursorAt,
    );
  }

  /** POST /clubs/:clubId/transactions: a new entry, written by the caller. */
  async create(
    user: AuthUser,
    club: ClubAccess,
    dto: CreateTransactionDto,
  ): Promise<TransactionView> {
    if (dto.id) return this.upsert(user, club, dto.id, dto);
    const row = await this.db.transaction(async (tx) => {
      await this.assertLinks(tx, club.clubId, dto);
      return (await this.insertIn(tx, user, club.clubId, undefined, dto))!;
    });
    this.announce(row);
    return row;
  }

  /**
   * PUT /clubs/:clubId/transactions/:transactionId: the app's offline outbox
   * sends each entry with an id made on the phone (legacy upsert), so a
   * retry still makes one entry.
   */
  async upsert(
    user: AuthUser,
    club: ClubAccess,
    id: string,
    dto: CreateTransactionDto,
  ): Promise<TransactionView> {
    if (dto.id !== undefined && dto.id !== id)
      throw Errors.badRequest(
        'The id in the body is not the one in the address',
        'ID_MISMATCH',
      );
    const { row, created } = await this.db.transaction(async (tx) => {
      await this.assertLinks(tx, club.clubId, dto);
      const existing = await this.ledger.findById(tx, id);
      if (existing && existing.clubId !== club.clubId)
        throw Errors.conflict('This id belongs to another record', 'ID_TAKEN');
      if (!existing) {
        const inserted = await this.insertIn(tx, user, club.clubId, id, dto);
        if (inserted) return { row: inserted, created: true };
      }
      return {
        row: await this.updateIn(tx, user, id, this.fieldsOf(dto)),
        created: false,
      };
    });
    if (created) this.announce(row);
    return row;
  }

  /** PATCH /transactions/:transactionId (legacy "money roles edit" / "platform voids ledger"). */
  async update(
    user: AuthUser,
    club: ClubAccess,
    id: string,
    dto: UpdateTransactionDto,
  ): Promise<TransactionView> {
    return this.db.transaction(async (tx) => {
      await this.findInClub(tx, club.clubId, id);
      await this.assertLinks(tx, club.clubId, dto);
      return this.updateIn(tx, user, id, this.fieldsOf(dto));
    });
  }

  /** POST /transactions/:transactionId/void: entries are voided, never deleted. */
  async void(
    user: AuthUser,
    club: ClubAccess,
    id: string,
    reason: string,
  ): Promise<TransactionView> {
    return this.db.transaction(async (tx) => {
      await this.findInClub(tx, club.clubId, id);
      return this.updateIn(tx, user, id, {
        status: 'void',
        voidReason: reason,
      });
    });
  }

  /** Legacy forbid_delete: the ledger has no delete. */
  refuseDelete(): never {
    throw Errors.rule(
      'Entries cannot be deleted. Void them instead.',
      'ENTRY_NOT_DELETABLE',
    );
  }

  private async insertIn(
    tx: Tx,
    user: AuthUser,
    clubId: string,
    id: string | undefined,
    dto: CreateTransactionDto,
  ): Promise<TransactionRow | undefined> {
    const row = await this.ledger.insert(tx, {
      ...this.fieldsOf(dto),
      ...(id ? { id } : {}),
      clubId,
      direction: dto.direction,
      amountPkr: dto.amountPkr,
      category: dto.category,
      createdBy: user.id,
    });
    if (row) await this.audit.inserted(tx, 'transactions', row.id, user.id);
    return row;
  }

  private async updateIn(
    tx: Tx,
    user: AuthUser,
    id: string,
    set: TransactionChanges,
  ): Promise<TransactionRow> {
    const before = await this.audit.snapshot(tx, 'transactions', id);
    if (!before) throw notFound();
    const row = await this.ledger.update(tx, id, set);
    if (!row) throw notFound();
    await this.audit.updated(tx, 'transactions', before, user.id);
    return row;
  }

  private async findInClub(
    db: DbOrTx,
    clubId: string,
    id: string,
  ): Promise<TransactionRow> {
    const row = await this.ledger.findById(db, id);
    if (!row || row.clubId !== clubId) throw notFound();
    return row;
  }

  /** An entry can only point at the club's own member, supporter and fund goal. */
  private async assertLinks(
    db: DbOrTx,
    clubId: string,
    dto: UpdateTransactionDto,
  ): Promise<void> {
    if (
      dto.memberId &&
      !(await this.memberRows.findInClub(db, clubId, dto.memberId))
    )
      throw Errors.rule('Member not found in this club', 'MEMBER_NOT_FOUND');
    if (
      dto.supporterId &&
      !(await this.money.supporterInClub(db, clubId, dto.supporterId))
    )
      throw Errors.rule(
        'Supporter not found in this club',
        'SUPPORTER_NOT_FOUND',
      );
    if (
      dto.fundGoalId &&
      !(await this.goals.findInClub(db, clubId, dto.fundGoalId))
    )
      throw Errors.rule(
        'Fund goal not found in this club',
        'FUND_GOAL_NOT_FOUND',
      );
  }

  /** Legacy notify_private.on_transaction ran after every insert; its listeners filter. */
  private announce(row: TransactionRow): void {
    this.events.emit('money.transaction.created', {
      clubId: row.clubId,
      transactionId: row.id,
      direction: row.direction as 'in' | 'out',
      amountPkr: row.amountPkr,
      category: row.category,
      memberId: row.memberId,
      createdBy: row.createdBy,
    });
  }

  private fieldsOf(dto: UpdateTransactionDto): TransactionChanges {
    const set: TransactionChanges = {};
    if (dto.direction !== undefined) set.direction = dto.direction;
    if (dto.amountPkr !== undefined) set.amountPkr = dto.amountPkr;
    if (dto.date !== undefined) set.date = dto.date;
    if (dto.category !== undefined) set.category = dto.category;
    if (dto.memberId !== undefined) set.memberId = dto.memberId;
    if (dto.supporterId !== undefined) set.supporterId = dto.supporterId;
    if (dto.partyType !== undefined) set.partyType = dto.partyType;
    if (dto.partyName !== undefined) set.partyName = dto.partyName;
    if (dto.fundGoalId !== undefined) set.fundGoalId = dto.fundGoalId;
    if (dto.method !== undefined) set.method = dto.method;
    if (dto.note !== undefined) set.note = dto.note;
    if (dto.receiptPath !== undefined) set.receiptPath = dto.receiptPath;
    if (dto.status !== undefined) set.status = dto.status;
    if (dto.voidReason !== undefined) set.voidReason = dto.voidReason;
    return set;
  }
}

const notFound = () =>
  Errors.notFound('Entry not found', 'TRANSACTION_NOT_FOUND');
