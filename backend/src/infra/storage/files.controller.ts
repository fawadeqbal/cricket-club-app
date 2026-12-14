import { Controller, Get, Param, Res } from '@nestjs/common';
import { ApiOperation, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import { Errors } from '../../common/errors/app.exception.js';
import { Public } from '../../modules/access/access.decorators.js';
import { BUCKETS, isBucket } from './buckets.js';
import { StorageService } from './storage.service.js';

/** Serves files from public buckets (club logos). Private files go through their own areas' routes. */
@ApiTags('files')
@Controller('files')
export class FilesController {
  constructor(private readonly storage: StorageService) {}

  @Get(':bucket/*key')
  @Public()
  @ApiOperation({ summary: 'A file from a public bucket' })
  async get(
    @Param('bucket') bucket: string,
    @Param('key') key: string | string[],
    @Res() res: Response,
  ): Promise<void> {
    if (!isBucket(bucket) || !BUCKETS[bucket].public)
      throw Errors.notFound('File not found', 'FILE_NOT_FOUND');
    const file = await this.storage.get(
      bucket,
      Array.isArray(key) ? key.join('/') : key,
    );
    if (!file) throw Errors.notFound('File not found', 'FILE_NOT_FOUND');
    res.setHeader('Content-Type', file.contentType);
    res.setHeader('Cache-Control', 'public, max-age=300');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.send(file.body);
  }
}
