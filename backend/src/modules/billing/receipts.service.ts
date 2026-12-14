import { randomUUID } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  StorageService,
  type StoredFile,
} from '../../infra/storage/storage.service.js';
import { PaymentsRepository } from './payments.repository.js';

export const RECEIPTS = 'payment-receipts' as const;

/** An uploaded file, as multer hands it over (memory storage). */
export interface UploadedReceipt {
  buffer: Buffer;
  mimetype: string;
  size: number;
  originalname?: string;
}

const EXTENSIONS: Record<string, string> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'image/heic': 'heic',
  'application/pdf': 'pdf',
};

/**
 * Receipt photos of Pro payments: the private `payment-receipts` bucket, one
 * folder per club (legacy storage policies "club uploads receipts" and "club
 * and admin read receipts"). Files are only ever streamed through checked routes.
 */
@Injectable()
export class ReceiptsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly storage: StorageService,
    private readonly payments: PaymentsRepository,
  ) {}

  /** Stores the photo under `<clubId>/<random>.<ext>` and returns that path for submit-payment. */
  async upload(
    clubId: string,
    file: UploadedReceipt | undefined,
  ): Promise<{ path: string }> {
    if (!file?.buffer?.length)
      throw Errors.badRequest(
        'Add a photo of the receipt.',
        'RECEIPT_REQUIRED',
      );
    const path = `${clubId}/${randomUUID()}.${EXTENSIONS[file.mimetype] ?? 'bin'}`;
    await this.storage.put(RECEIPTS, path, file.buffer, file.mimetype);
    return { path };
  }

  /** A file in the club's folder. */
  async read(clubId: string, name: string): Promise<StoredFile> {
    return this.get(`${clubId}/${name}`);
  }

  /** The receipt of a payment (admin panel). */
  async forPayment(paymentId: string): Promise<StoredFile> {
    const p = await this.payments.byId(this.db, paymentId);
    if (!p) throw Errors.notFound('Payment not found', 'PAYMENT_NOT_FOUND');
    if (!p.receiptPath)
      throw Errors.notFound(
        'This payment has no receipt photo',
        'FILE_NOT_FOUND',
      );
    return this.get(p.receiptPath);
  }

  private async get(key: string): Promise<StoredFile> {
    const file = await this.storage.get(RECEIPTS, key);
    if (!file) throw Errors.notFound('File not found', 'FILE_NOT_FOUND');
    return file;
  }
}
