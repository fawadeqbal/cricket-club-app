import {
  Controller,
  Delete,
  HttpCode,
  Param,
  Put,
  UploadedFile,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import {
  ApiBody,
  ApiConsumes,
  ApiNoContentResponse,
  ApiOperation,
  ApiParam,
  ApiTags,
} from '@nestjs/swagger';
import { BUCKETS } from '../../infra/storage/buckets.js';
import { CurrentClub, RequireClub } from '../access/access.decorators.js';
import type { ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import type { LogoView } from './clubs.views.js';
import { LogosService, type UploadedImage } from './logos.service.js';

const pathOf = (path: string | string[]) =>
  Array.isArray(path) ? path.join('/') : path;

/** Logos in the club's folder of the public "logos" bucket (read them at GET /v1/files/logos/<path>). */
@ApiTags('clubs')
@Controller('clubs/:clubId/logo')
export class LogosController {
  constructor(private readonly logos: LogosService) {}

  @Put('*path')
  @RequireClub(ClubPermission.LogoManage)
  // Up to twice the bucket's limit reaches StorageService, which answers FILE_TOO_BIG.
  @UseInterceptors(
    FileInterceptor('file', {
      limits: { fileSize: 2 * BUCKETS.logos.maxBytes, files: 1 },
    }),
  )
  @ApiConsumes('multipart/form-data')
  @ApiBody({
    schema: {
      type: 'object',
      required: ['file'],
      properties: { file: { type: 'string', format: 'binary' } },
    },
  })
  @ApiParam({
    name: 'path',
    description:
      'Where in the club\'s folder, as the app names it: <kind>/<name>, e.g. club/3f9a.png or team/<id>.jpg. "club/..." also becomes the club\'s logo',
  })
  @ApiOperation({
    summary:
      'Upload or replace a logo: PNG, JPEG or WebP up to 1 MB (owner, admin, treasurer, scorer)',
  })
  upload(
    @CurrentClub() club: ClubAccess,
    @Param('path') path: string | string[],
    @UploadedFile() file: UploadedImage | undefined,
  ): Promise<LogoView> {
    return this.logos.upload(club, pathOf(path), file);
  }

  @Delete('*path')
  @RequireClub(ClubPermission.LogoManage)
  @HttpCode(204)
  @ApiOperation({
    summary: 'Remove a logo (owner, admin, treasurer, scorer)',
  })
  @ApiNoContentResponse()
  async remove(
    @CurrentClub() club: ClubAccess,
    @Param('path') path: string | string[],
  ): Promise<void> {
    await this.logos.remove(club, pathOf(path));
  }
}
