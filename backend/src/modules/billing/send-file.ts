import type { Response } from 'express';
import type { StoredFile } from '../../infra/storage/storage.service.js';

/** Streams a private file: never cached by shared caches, never sniffed. */
export function sendFile(res: Response, file: StoredFile): void {
  res.setHeader('Content-Type', file.contentType);
  res.setHeader('Content-Length', String(file.body.length));
  res.setHeader('Cache-Control', 'private, no-store');
  res.setHeader('Content-Disposition', 'inline');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.send(file.body);
}
