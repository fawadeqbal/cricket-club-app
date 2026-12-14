import {
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
} from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import { RequirePlatform } from '../access/access.decorators.js';
import { PlatformPermission } from '../access/permissions.js';
import { SessionService } from './session.service.js';

/** A person's devices in the admin panel (Users page). */
@ApiTags('admin: users')
@Controller('admin/users/:userId/sessions')
export class AdminSessionsController {
  constructor(private readonly sessions: SessionService) {}

  @Get()
  @RequirePlatform(PlatformPermission.UsersManage)
  @ApiOperation({
    summary: 'Signed-in devices and recent sign-in history of a person',
  })
  list(@Param('userId', ParseUUIDPipe) userId: string) {
    return this.sessions.adminView(userId);
  }

  @Delete()
  @RequirePlatform(PlatformPermission.UsersManage)
  @HttpCode(200)
  @ApiOperation({ summary: 'Sign the person out everywhere' })
  async endAll(
    @Param('userId', ParseUUIDPipe) userId: string,
  ): Promise<{ ended: number }> {
    return { ended: await this.sessions.adminEnd(userId) };
  }

  @Delete(':sessionId')
  @RequirePlatform(PlatformPermission.UsersManage)
  @HttpCode(200)
  @ApiOperation({ summary: "Sign one of the person's devices out" })
  async endOne(
    @Param('userId', ParseUUIDPipe) userId: string,
    @Param('sessionId', ParseUUIDPipe) sessionId: string,
  ): Promise<{ ended: number }> {
    return { ended: await this.sessions.adminEnd(userId, sessionId) };
  }
}
