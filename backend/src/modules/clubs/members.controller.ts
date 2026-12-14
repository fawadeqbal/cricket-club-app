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
import type { AdminMemberView, MemberView } from './clubs.views.js';
import { IdParamPipe } from './dto/common.js';
import { CreateMemberDto, UpdateMemberDto } from './dto/members.dto.js';
import { MembersService } from './members.service.js';

const byMember = { param: 'memberId', via: 'member' };

@ApiTags('members')
@Controller()
export class MembersController {
  constructor(private readonly members: MembersService) {}

  @Get('clubs/:clubId/members')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({ summary: "The club's members, by name" })
  list(@CurrentClub() club: ClubAccess): Promise<MemberView[]> {
    return this.members.list(club.clubId);
  }

  @Post('clubs/:clubId/members')
  @RequireClub(ClubPermission.MembersManage, {}, PlatformPermission.ClubsManage)
  @ApiOperation({
    summary:
      "Add a member (owner, admin, treasurer; platform owner/support). The plan's member limit applies",
  })
  create(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: CreateMemberDto,
  ): Promise<MemberView> {
    return this.members.create(user, club, dto);
  }

  @Put('clubs/:clubId/members/:memberId')
  @RequireClub(ClubPermission.MembersManage, {}, PlatformPermission.ClubsManage)
  @ApiOperation({
    summary:
      'Add or change a member by an id made on the phone (the app saves offline and retries)',
  })
  upsert(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('memberId', IdParamPipe) memberId: string,
    @Body() dto: CreateMemberDto,
  ): Promise<MemberView> {
    return this.members.upsert(user, club, memberId, dto);
  }

  @Get('members')
  @RequirePlatform(PlatformPermission.View)
  @ApiOperation({
    summary: 'Members of every club, newest first (admin panel)',
  })
  adminList(@Query() q: PageQuery): Promise<Page<AdminMemberView>> {
    return this.members.adminList(q);
  }

  @Patch('members/:memberId')
  @RequireClub(
    ClubPermission.MembersManage,
    byMember,
    PlatformPermission.ClubsManage,
  )
  @ApiOperation({
    summary:
      'Change a member (owner, admin, treasurer; platform owner/support). Only the owner changes fees',
  })
  update(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('memberId') memberId: string,
    @Body() dto: UpdateMemberDto,
  ): Promise<MemberView> {
    return this.members.update(user, club, memberId, dto);
  }

  @Delete('members/:memberId')
  @RequireClub(
    ClubPermission.MembersRemove,
    byMember,
    PlatformPermission.ClubsManage,
  )
  @HttpCode(204)
  @ApiOperation({
    summary:
      'Remove a member (owner; platform owner/support). Their ledger entries stay',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Param('memberId') memberId: string,
  ): Promise<void> {
    await this.members.remove(user, club, memberId);
  }
}
