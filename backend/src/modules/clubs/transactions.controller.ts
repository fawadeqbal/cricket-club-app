import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Put,
  Query,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { PageQuery, type Page } from '../../common/http/pagination.js';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
  RequirePlatform,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import type { AdminTransactionView, TransactionView } from './clubs.views.js';
import { IdParamPipe } from './dto/common.js';
import {
  CreateTransactionDto,
  UpdateTransactionDto,
  VoidTransactionDto,
} from './dto/transactions.dto.js';
import { TransactionsService } from './transactions.service.js';

const byTransaction = { param: 'transactionId', via: 'transaction' };

@ApiTags('ledger')
@Controller()
export class TransactionsController {
  constructor(private readonly ledger: TransactionsService) {}

  @Get('clubs/:clubId/transactions')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({ summary: "The club's ledger, newest date first" })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: PageQuery,
  ): Promise<Page<TransactionView>> {
    return this.ledger.list(club.clubId, q);
  }

  @Post('clubs/:clubId/transactions')
  @RequireClub(ClubPermission.MoneyManage)
  @ApiOperation({
    summary: 'Add a ledger entry (owner, admin, treasurer)',
  })
  create(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateTransactionDto,
  ): Promise<TransactionView> {
    return this.ledger.create(user, club, dto);
  }

  @Put('clubs/:clubId/transactions/:transactionId')
  @RequireClub(ClubPermission.MoneyManage)
  @ApiOperation({
    summary:
      'Add or change an entry by an id made on the phone (the app saves offline and retries)',
  })
  upsert(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('transactionId', IdParamPipe) transactionId: string,
    @Body() dto: CreateTransactionDto,
  ): Promise<TransactionView> {
    return this.ledger.upsert(user, club, transactionId, dto);
  }

  @Get('transactions')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Ledger entries of every club, newest first (admin panel)',
  })
  adminList(@Query() q: PageQuery): Promise<Page<AdminTransactionView>> {
    return this.ledger.adminList(q);
  }

  @Patch('transactions/:transactionId')
  @RequireClub(
    ClubPermission.MoneyManage,
    byTransaction,
    PlatformPermission.BillingManage,
  )
  @ApiOperation({
    summary:
      'Change an entry (owner, admin, treasurer; platform owner/billing)',
  })
  update(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('transactionId') transactionId: string,
    @Body() dto: UpdateTransactionDto,
  ): Promise<TransactionView> {
    return this.ledger.update(user, club, transactionId, dto);
  }

  @Post('transactions/:transactionId/void')
  @RequireClub(
    ClubPermission.MoneyManage,
    byTransaction,
    PlatformPermission.BillingManage,
  )
  @HttpCode(200)
  @ApiOperation({
    summary:
      'Void an entry, with a reason (owner, admin, treasurer; platform owner/billing)',
  })
  void(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('transactionId') transactionId: string,
    @Body() dto: VoidTransactionDto,
  ): Promise<TransactionView> {
    return this.ledger.void(user, club, transactionId, dto.reason);
  }

  @Delete('transactions/:transactionId')
  @RequireClub(
    ClubPermission.MoneyManage,
    byTransaction,
    PlatformPermission.BillingManage,
  )
  @ApiOperation({
    summary:
      'Always refused: entries cannot be deleted, void them instead (422)',
  })
  remove(): never {
    return this.ledger.refuseDelete();
  }
}
