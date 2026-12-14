import {
  applyDecorators,
  type CallHandler,
  type ExecutionContext,
  Injectable,
  type NestInterceptor,
  PayloadTooLargeException,
  StreamableFile,
  UseInterceptors,
} from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import { ApiBody, ApiConsumes } from '@nestjs/swagger';
import { catchError, type Observable, throwError } from 'rxjs';
import { Errors } from '../../common/errors/app.exception.js';
import { BUCKETS } from '../../infra/storage/buckets.js';
import type { StoredFile as FileContent } from '../../infra/storage/storage.service.js';

const MAX_BYTES = BUCKETS['support-files'].maxBytes;

/** A file over the bucket's limit answers FILE_TOO_BIG, as StorageService does. */
@Injectable()
class UploadErrors implements NestInterceptor {
  intercept(_: ExecutionContext, next: CallHandler): Observable<unknown> {
    return next
      .handle()
      .pipe(
        catchError((err: unknown) =>
          throwError(() =>
            err instanceof PayloadTooLargeException
              ? Errors.badRequest(
                  `The file is too big (at most ${Math.round(MAX_BYTES / 1048576)} MB)`,
                  'FILE_TOO_BIG',
                )
              : err,
          ),
        ),
      );
  }
}

/**
 * One file in the multipart field `file` (at most 10 MB, the support-files
 * bucket's limit), plus the text fields named in `fields`.
 */
export const SupportFileUpload = (fields: Record<string, string> = {}) =>
  applyDecorators(
    UseInterceptors(
      UploadErrors,
      FileInterceptor('file', {
        limits: { fileSize: MAX_BYTES, files: 1, fields: 5, fieldSize: 4096 },
        defParamCharset: 'utf8',
      }),
    ),
    ApiConsumes('multipart/form-data'),
    ApiBody({
      schema: {
        type: 'object',
        required: ['file', ...Object.keys(fields)],
        properties: {
          file: { type: 'string', format: 'binary' },
          ...Object.fromEntries(
            Object.entries(fields).map(([k, description]) => [
              k,
              { type: 'string', description },
            ]),
          ),
        },
      },
    }),
  );

/** A ticket's file as the answer (private: no shared caching). */
export const fileAnswer = (file: FileContent): StreamableFile =>
  new StreamableFile(file.body, {
    type: file.contentType,
    length: file.body.length,
  });

/** The `*path` of a route as one string. */
export const joinPath = (path: string | string[]): string =>
  Array.isArray(path) ? path.join('/') : path;
