import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Page } from '../../common/http/pagination.js';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import type {
  CategoryView,
  DueView,
  FeePlanView,
  SupporterView,
} from './clubs.views.js';
import {
  CategoriesQuery,
  CreateCategoryDto,
  CreateDueDto,
  CreateFeePlanDto,
  CreateSupporterDto,
  DuesQuery,
  UpdateDueDto,
  UpdateFeePlanDto,
  UpdateSupporterDto,
} from './dto/money.dto.js';
import { MoneyService } from './money.service.js';

/** Donors and sponsors (legacy supporters policies). */
@ApiTags('supporters')
@Controller()
export class SupportersController {
  constructor(private readonly money: MoneyService) {}

  @Get('clubs/:clubId/supporters')
  @RequireClub(ClubPermission.View)
  @ApiOperation({ summary: "The club's donors and sponsors, by name" })
  list(@CurrentClub() club: ClubAccess): Promise<SupporterView[]> {
    return this.money.listSupporters(club.clubId);
  }

  @Post('clubs/:clubId/supporters')
  @RequireClub(ClubPermission.MoneyManage)
  @ApiOperation({
    summary:
      'Add a donor or sponsor (owner, admin, treasurer). With an id made on the phone, a retry changes the same one',
  })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateSupporterDto,
  ): Promise<SupporterView> {
    return this.money.createSupporter(club, dto);
  }

  @Patch('supporters/:supporterId')
  @RequireClub(ClubPermission.MoneyManage, {
    param: 'supporterId',
    via: 'supporter',
  })
  @ApiOperation({ summary: 'Change a donor or sponsor' })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('supporterId') supporterId: string,
    @Body() dto: UpdateSupporterDto,
  ): Promise<SupporterView> {
    return this.money.updateSupporter(club, supporterId, dto);
  }

  @Delete('supporters/:supporterId')
  @RequireClub(ClubPermission.MoneyManage, {
    param: 'supporterId',
    via: 'supporter',
  })
  @HttpCode(204)
  @ApiOperation({
    summary: 'Remove a donor or sponsor. Their ledger entries stay',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('supporterId') supporterId: string,
  ): Promise<void> {
    await this.money.removeSupporter(user, club, supporterId);
  }
}

/** Ledger categories: the defaults for everyone, plus a Pro club's own (legacy categories policies). */
@ApiTags('ledger')
@Controller('clubs/:clubId/categories')
export class CategoriesController {
  constructor(private readonly money: MoneyService) {}

  @Get()
  @RequireClub(ClubPermission.View)
  @ApiOperation({
    summary: "The default categories and the club's own, by direction",
  })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: CategoriesQuery,
  ): Promise<CategoryView[]> {
    return this.money.listCategories(club.clubId, q.direction);
  }

  @Post()
  @RequireClub(ClubPermission.MoneyManage)
  @ApiOperation({
    summary: 'Add a custom category (owner, admin, treasurer; Pro feature)',
  })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateCategoryDto,
  ): Promise<CategoryView> {
    return this.money.createCategory(club, dto);
  }
}

/** Fee plans (legacy fee_plans policies: members read, owner and treasurer write). */
@ApiTags('fees')
@Controller()
export class FeePlansController {
  constructor(private readonly money: MoneyService) {}

  @Get('clubs/:clubId/fee-plans')
  @RequireClub(ClubPermission.View)
  @ApiOperation({ summary: "The club's fee plans" })
  list(@CurrentClub() club: ClubAccess): Promise<FeePlanView[]> {
    return this.money.listFeePlans(club.clubId);
  }

  @Post('clubs/:clubId/fee-plans')
  @RequireClub(ClubPermission.FeesManage)
  @ApiOperation({ summary: 'Add a fee plan (owner, treasurer)' })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateFeePlanDto,
  ): Promise<FeePlanView> {
    return this.money.createFeePlan(club, dto);
  }

  @Patch('fee-plans/:feePlanId')
  @RequireClub(ClubPermission.FeesManage, {
    param: 'feePlanId',
    via: 'feePlan',
  })
  @ApiOperation({ summary: 'Change a fee plan (owner, treasurer)' })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('feePlanId') feePlanId: string,
    @Body() dto: UpdateFeePlanDto,
  ): Promise<FeePlanView> {
    return this.money.updateFeePlan(club, feePlanId, dto);
  }

  @Delete('fee-plans/:feePlanId')
  @RequireClub(ClubPermission.FeesManage, {
    param: 'feePlanId',
    via: 'feePlan',
  })
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete a fee plan (owner, treasurer)' })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('feePlanId') feePlanId: string,
  ): Promise<void> {
    await this.money.removeFeePlan(club, feePlanId);
  }
}

/** Dues per member and period (legacy dues policies: members and platform admins read, owner and treasurer write). */
@ApiTags('fees')
@Controller()
export class DuesController {
  constructor(private readonly money: MoneyService) {}

  @Get('clubs/:clubId/dues')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({ summary: "The club's dues, newest period first" })
  list(
    @CurrentClub() club: ClubAccess,
    @Query() q: DuesQuery,
  ): Promise<Page<DueView>> {
    return this.money.listDues(club.clubId, q);
  }

  @Post('clubs/:clubId/dues')
  @RequireClub(ClubPermission.FeesManage)
  @ApiOperation({
    summary: 'Add a due for a member and period (owner, treasurer)',
  })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateDueDto,
  ): Promise<DueView> {
    return this.money.createDue(club, dto);
  }

  @Patch('dues/:dueId')
  @RequireClub(ClubPermission.FeesManage, { param: 'dueId', via: 'due' })
  @ApiOperation({
    summary: 'Change a due, e.g. mark it paid (owner, treasurer)',
  })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('dueId') dueId: string,
    @Body() dto: UpdateDueDto,
  ): Promise<DueView> {
    return this.money.updateDue(club, dueId, dto);
  }

  @Delete('dues/:dueId')
  @RequireClub(ClubPermission.FeesManage, { param: 'dueId', via: 'due' })
  @HttpCode(204)
  @ApiOperation({ summary: 'Delete a due (owner, treasurer)' })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('dueId') dueId: string,
  ): Promise<void> {
    await this.money.removeDue(club, dueId);
  }
}
