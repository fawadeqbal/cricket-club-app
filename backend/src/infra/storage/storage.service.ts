import { mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import path from 'node:path';
import {
  DeleteObjectCommand,
  GetObjectCommand,
  NoSuchKey,
  PutObjectCommand,
  S3Client,
} from '@aws-sdk/client-s3';
import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { AppConfig } from '../../config/app-config.js';
import { BUCKETS, type Bucket } from './buckets.js';

export interface StoredFile {
  body: Buffer;
  contentType: string;
}

const SAFE_KEY = /^(?!\/)(?!.*\.\.)[A-Za-z0-9._\-/]{1,300}$/;

/**
 * Files (logos, receipts, support files). STORAGE_DRIVER=local keeps them under
 * STORAGE_DIR (one server, a mounted volume); `s3` uses any S3-compatible store
 * (MinIO, R2, AWS) with one bucket and the bucket name as a key prefix.
 * Access rules are the callers' job: check the club or ticket before calling.
 */
@Injectable()
export class StorageService {
  private s3?: S3Client;

  constructor(private readonly config: AppConfig) {}

  /** Checks type and size against the bucket's limits, then stores the file. */
  async put(
    bucket: Bucket,
    key: string,
    body: Buffer,
    contentType: string,
  ): Promise<void> {
    const spec = BUCKETS[bucket];
    if (!(spec.types as readonly string[]).includes(contentType)) {
      throw Errors.badRequest(
        `Files of type ${contentType} are not allowed here`,
        'FILE_TYPE_NOT_ALLOWED',
      );
    }
    if (body.length > spec.maxBytes) {
      throw Errors.badRequest(
        `The file is too big (at most ${Math.round(spec.maxBytes / 1048576)} MB)`,
        'FILE_TOO_BIG',
      );
    }
    this.assertKey(key);
    if (this.config.get('STORAGE_DRIVER') === 's3') {
      await this.client().send(
        new PutObjectCommand({
          Bucket: this.config.get('S3_BUCKET'),
          Key: `${bucket}/${key}`,
          Body: body,
          ContentType: contentType,
        }),
      );
      return;
    }
    const file = this.localPath(bucket, key);
    await mkdir(path.dirname(file), { recursive: true });
    await writeFile(file, body);
    await writeFile(`${file}.meta.json`, JSON.stringify({ contentType }));
  }

  async get(bucket: Bucket, key: string): Promise<StoredFile | null> {
    this.assertKey(key);
    if (this.config.get('STORAGE_DRIVER') === 's3') {
      try {
        const r = await this.client().send(
          new GetObjectCommand({
            Bucket: this.config.get('S3_BUCKET'),
            Key: `${bucket}/${key}`,
          }),
        );
        const bytes = await r.Body!.transformToByteArray();
        return {
          body: Buffer.from(bytes),
          contentType: r.ContentType ?? 'application/octet-stream',
        };
      } catch (err) {
        if (err instanceof NoSuchKey) return null;
        throw err;
      }
    }
    const file = this.localPath(bucket, key);
    try {
      const [body, meta] = await Promise.all([
        readFile(file),
        readFile(`${file}.meta.json`, 'utf8').catch(() => '{}'),
      ]);
      return {
        body,
        contentType:
          (JSON.parse(meta) as { contentType?: string }).contentType ??
          'application/octet-stream',
      };
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code === 'ENOENT') return null;
      throw err;
    }
  }

  async delete(bucket: Bucket, key: string): Promise<void> {
    this.assertKey(key);
    if (this.config.get('STORAGE_DRIVER') === 's3') {
      await this.client().send(
        new DeleteObjectCommand({
          Bucket: this.config.get('S3_BUCKET'),
          Key: `${bucket}/${key}`,
        }),
      );
      return;
    }
    const file = this.localPath(bucket, key);
    await rm(file, { force: true });
    await rm(`${file}.meta.json`, { force: true });
  }

  /** Address of a file in a public bucket (served by FilesController). */
  publicUrl(bucket: Bucket, key: string): string {
    return `${this.config.get('APP_PUBLIC_URL')}/v1/files/${bucket}/${key}`;
  }

  private assertKey(key: string): void {
    if (!SAFE_KEY.test(key))
      throw Errors.badRequest('Invalid file name', 'INVALID_FILE_KEY');
  }

  private localPath(bucket: Bucket, key: string): string {
    return path.resolve(this.config.get('STORAGE_DIR'), bucket, key);
  }

  private client(): S3Client {
    this.s3 ??= new S3Client({
      endpoint: this.config.get('S3_ENDPOINT'),
      region: this.config.get('S3_REGION'),
      forcePathStyle: this.config.get('S3_FORCE_PATH_STYLE'),
      credentials:
        this.config.get('S3_ACCESS_KEY') && this.config.get('S3_SECRET_KEY')
          ? {
              accessKeyId: this.config.get('S3_ACCESS_KEY')!,
              secretAccessKey: this.config.get('S3_SECRET_KEY')!,
            }
          : undefined,
    });
    return this.s3;
  }
}
