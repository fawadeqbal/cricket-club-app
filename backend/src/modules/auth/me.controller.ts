import { Body, Controller, Delete, Get, HttpCode, Patch } from '@nestjs/common';
import { ApiNoContentResponse, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Authenticated, CurrentUser } from '../access/access.decorators.js';
import type { AuthUser } from '../access/auth-user.js';
import { AuthService, type MeView } from './auth.service.js';
import { UpdateProfileDto } from './dto/auth.dto.js';

@ApiTags('me')
@Controller('me')
export class MeController {
  constructor(private readonly auth: AuthService) {}

  @Get()
  @Authenticated()
  @ApiOperation({
    summary: 'The signed-in person: account, profile and platform role',
  })
  me(@CurrentUser() user: AuthUser): Promise<MeView> {
    return this.auth.me(user);
  }

  @Patch()
  @Authenticated()
  @ApiOperation({ summary: 'Change name, phone or language' })
  update(
    @CurrentUser() user: AuthUser,
    @Body() dto: UpdateProfileDto,
  ): Promise<MeView> {
    return this.auth.updateProfile(user, dto);
  }

  @Delete()
  @Authenticated()
  @HttpCode(204)
  @ApiOperation({
    summary:
      'Delete the account, and clubs where this person is the only owner',
  })
  @ApiNoContentResponse()
  async remove(@CurrentUser() user: AuthUser): Promise<void> {
    await this.auth.deleteAccount(user);
  }
}
