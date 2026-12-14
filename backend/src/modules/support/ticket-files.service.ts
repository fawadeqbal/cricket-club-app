import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { randomCode } from '../../common/utils/random.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  StorageService,
  type StoredFile as FileContent,
} from '../../infra/storage/storage.service.js';
import {
  FILE_PATH,
  MAX_FILES_PER_MESSAGE,
  displayName,
  safeFileName,
} from './support.rules.js';
import {
  type StoredFile,
  type TicketRow,
  TicketsRepository,
} from './tickets.repository.js';

export const SUPPORT_BUCKET = 'support-files';

/** A file as multer hands it over (memory storage). */
export interface UploadedFile {
  originalname: string;
  mimetype: string;
  size: number;
  buffer: Buffer;
}

const fileNotFound = () =>
  Errors.badRequest('File not found', 'FILE_NOT_FOUND');
const isObject = (v: unknown): v is Record<string, unknown> =>
  typeof v === 'object' && v !== null && !Array.isArray(v);

/**
 * Files on tickets, in the private support-files bucket, one folder per
 * ticket: `t/<file key>/<name>` (the legacy layout). Uploads go there first;
 * a message then lists them, and each must really be in that ticket's folder.
 * Who may upload or read is decided by the caller (owner, link token, admin).
 */
@Injectable()
export class TicketFilesService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly storage: StorageService,
    private readonly tickets: TicketsRepository,
  ) {}

  /**
   * The files a message lists, as stored (legacy support_private.files): paths
   * (or `{ path, name }`), at most five, each in the ticket's folder.
   * Anything that isn't a list means no files.
   */
  async check(t: TicketRow, raw: unknown): Promise<StoredFile[]> {
    if (!Array.isArray(raw)) return [];
    if (raw.length > MAX_FILES_PER_MESSAGE)
      throw Errors.badRequest('Up to 5 files in one message', 'TOO_MANY_FILES');
    const prefix = `t/${t.fileKey}/`;
    const out: StoredFile[] = [];
    for (const f of raw as unknown[]) {
      const path =
        typeof f === 'string'
          ? f
          : isObject(f) && typeof f.path === 'string'
            ? f.path
            : null;
      if (!path || !path.startsWith(prefix) || !FILE_PATH.test(path))
        throw fileNotFound();
      const stored = await this.storage.get(SUPPORT_BUCKET, path);
      if (!stored) throw fileNotFound();
      const given = isObject(f) && typeof f.name === 'string' ? f.name : '';
      out.push({
        path,
        name: displayName(given || path.slice(path.lastIndexOf('/') + 1)),
        size: stored.body.length,
        type: stored.contentType,
      });
    }
    return out;
  }

  /**
   * Stores an upload in the ticket's folder and answers it as a message lists
   * it. Closed tickets take no new files (the legacy upload policy).
   */
  async upload(
    t: TicketRow,
    file: UploadedFile | undefined,
    closedMessage: string,
  ): Promise<StoredFile> {
    if (!file)
      throw Errors.badRequest('Choose a file to upload', 'FILE_REQUIRED');
    if (t.status === 'closed')
      throw Errors.rule(closedMessage, 'TICKET_CLOSED');
    const path = `t/${t.fileKey}/${randomCode(12, 'abcdefghijklmnopqrstuvwxyz0123456789')}-${safeFileName(file.originalname)}`;
    await this.storage.put(SUPPORT_BUCKET, path, file.buffer, file.mimetype);
    return {
      path,
      name: displayName(file.originalname),
      size: file.buffer.length,
      type: file.mimetype,
    };
  }

  /**
   * A ticket's file, for a caller `may` lets read that ticket (legacy
   * support_files_ok). Anything else is "File not found".
   */
  async read(
    path: string,
    may: (t: TicketRow) => boolean,
  ): Promise<FileContent> {
    const notFound = () => Errors.notFound('File not found', 'FILE_NOT_FOUND');
    const m = FILE_PATH.exec(path);
    if (!m) throw notFound();
    const t = await this.tickets.findByFileKey(this.db, m[1]!);
    if (!t || !may(t)) throw notFound();
    const file = await this.storage.get(SUPPORT_BUCKET, path);
    if (!file) throw notFound();
    return file;
  }
}
