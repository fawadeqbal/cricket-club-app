import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Page } from '../../common/http/pagination.js';
import {
  Authenticated,
  CurrentClub,
  CurrentUser,
  Public,
  RequireClub,
} from '../access/access.decorators.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission, PlatformPermission } from '../access/permissions.js';
import { AuditService } from './audit.service.js';
import { ClubsService } from './clubs.service.js';
import type {
  AuditEntryView,
  ClubView,
  JoinResultView,
  MyClubView,
  PublicInviteView,
} from './clubs.views.js';
import {
  AuditQuery,
  CreateClubDto,
  JoinClubDto,
  UpdateClubDto,
} from './dto/clubs.dto.js';

@ApiTags('clubs')
@Controller('clubs')
export class ClubsController {
  constructor(
    private readonly clubs: ClubsService,
    private readonly audit: AuditService,
  ) {}

  @Post()
  @Authenticated()
  @ApiOperation({
    summary: 'Make a club, with the caller as its owner (legacy create_club)',
  })
  create(
    @CurrentUser() user: AuthUser,
    @Body() dto: CreateClubDto,
  ): Promise<ClubView> {
    return this.clubs.create(user, dto);
  }

  @Get()
  @Authenticated()
  @ApiOperation({
    summary: "The caller's clubs (active memberships), with their role",
  })
  mine(@CurrentUser() user: AuthUser): Promise<MyClubView[]> {
    return this.clubs.myClubs(user);
  }

  // Static paths before the :clubId routes.
  @Post('join')
  @Authenticated()
  @HttpCode(200)
  @ApiOperation({
    summary:
      "Join a club with its invite code (legacy join_club). Links a member row without a sign-in that has the caller's phone",
  })
  join(
    @CurrentUser() user: AuthUser,
    @Body() dto: JoinClubDto,
  ): Promise<JoinResultView> {
    return this.clubs.join(user, dto);
  }

  @Get(':clubId')
  @RequireClub(ClubPermission.View, {}, PlatformPermission.View)
  @ApiOperation({ summary: 'The club (members; platform admins too)' })
  get(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
  ): Promise<ClubView> {
    return this.clubs.get(user, club);
  }

  @Patch(':clubId')
  @RequireClub(ClubPermission.Update, {}, PlatformPermission.ClubsManage)
  @ApiOperation({
    summary:
      "Change the club's name, city, logo or the fees new members start on (owner; platform owner/support)",
  })
  update(
    @CurrentUser() user: AuthUser,
    @CurrentClub() club: ClubAccess,
    @Body() dto: UpdateClubDto,
  ): Promise<ClubView> {
    return this.clubs.update(user, club, dto);
  }

  @Get(':clubId/audit')
  @RequireClub(ClubPermission.AuditView, {}, PlatformPermission.View)
  @ApiOperation({
    summary:
      'Changes to members and ledger entries, newest first (owner, admin, treasurer; platform admins)',
  })
  auditLog(
    @CurrentClub() club: ClubAccess,
    @Query() q: AuditQuery,
  ): Promise<Page<AuditEntryView>> {
    return this.audit.list(club.clubId, q);
  }
}

@ApiTags('clubs')
@Controller('public/invites')
export class PublicInvitesController {
  constructor(private readonly clubs: ClubsService) {}

  @Get(':code')
  @Public()
  @ApiOperation({
    summary:
      "The website's invite page: the club behind a referral code and the discount (legacy public_invite)",
  })
  get(@Param('code') code: string): Promise<PublicInviteView> {
    return this.clubs.publicInvite(code);
  }
}
