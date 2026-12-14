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
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { PageQuery, type Page } from '../../common/http/pagination.js';
import {
  CurrentClub,
  CurrentUser,
  RequireClub,
  RequirePlatform,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import type { AdminFundGoalView, FundGoalView } from './clubs.views.js';
import { IdParamPipe } from './dto/common.js';
import { CreateFundGoalDto, UpdateFundGoalDto } from './dto/fund-goals.dto.js';
import { FundGoalsService } from './fund-goals.service.js';

const byGoal = { param: 'fundGoalId', via: 'fundGoal' };

@ApiTags('fund goals')
@Controller()
export class FundGoalsController {
  constructor(private readonly goals: FundGoalsService) {}

  @Get('clubs/:clubId/fund-goals')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({
    summary: "The club's fund goals, oldest first, with the amount raised",
  })
  list(@CurrentClub() club: ClubAccess): Promise<FundGoalView[]> {
    return this.goals.list(club.clubId);
  }

  @Post('clubs/:clubId/fund-goals')
  @RequireClub(ClubPermission.MoneyManage)
  @ApiOperation({
    summary: 'Add a fund goal (owner, admin, treasurer; Pro feature)',
  })
  create(
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateFundGoalDto,
  ): Promise<FundGoalView> {
    return this.goals.create(club, dto);
  }

  @Put('clubs/:clubId/fund-goals/:fundGoalId')
  @RequireClub(ClubPermission.MoneyManage)
  @ApiOperation({
    summary:
      'Add or change a fund goal by an id made on the phone (Pro feature)',
  })
  upsert(
    @CurrentClub() club: ClubAccess,
    @Param('fundGoalId', IdParamPipe) fundGoalId: string,
    @Body() dto: CreateFundGoalDto,
  ): Promise<FundGoalView> {
    return this.goals.upsert(club, fundGoalId, dto);
  }

  @Get('fund-goals')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Fund goals of every club, newest first (admin panel)',
  })
  adminList(@Query() q: PageQuery): Promise<Page<AdminFundGoalView>> {
    return this.goals.adminList(q);
  }

  @Patch('fund-goals/:fundGoalId')
  @RequireClub(ClubPermission.MoneyManage, byGoal)
  @ApiOperation({ summary: 'Change a fund goal (Pro feature)' })
  update(
    @CurrentClub() club: ClubAccess,
    @Param('fundGoalId') fundGoalId: string,
    @Body() dto: UpdateFundGoalDto,
  ): Promise<FundGoalView> {
    return this.goals.update(club, fundGoalId, dto);
  }

  @Delete('fund-goals/:fundGoalId')
  @RequireClub(ClubPermission.MoneyManage, byGoal)
  @HttpCode(204)
  @ApiOperation({
    summary: 'Delete a fund goal (Pro clubs). Payments towards it stay',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('fundGoalId') fundGoalId: string,
  ): Promise<void> {
    await this.goals.remove(user, club, fundGoalId);
  }
}
