import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { StorageService } from '../../infra/storage/storage.service.js';
import type { ClubAccess } from '../access/auth-user.js';
import { ClubsRepository } from './clubs.repository.js';
import type { LogoView } from './clubs.views.js';

/** The part of a multipart upload the logo routes read. */
export interface UploadedImage {
  buffer: Buffer;
  mimetype: string;
  size: number;
}

/** "club/<id>.png": the club's own logo (the app's layout is <kind>/<name>). */
const CLUB_LOGO = /^club\//;
/** A picture's file name: ends in .png, .jpg, .jpeg or .webp. */
const IMAGE_NAME = /\.(png|jpe?g|webp)$/i;

/**
 * Logos for the live stream: club, team, tournament and sponsor logos in
 * the public "logos" bucket, one folder per club (<club id>/<kind>/<name>,
 * as in Supabase Storage). Anyone may read them (FilesController); the
 * club's owner, admins, treasurers and scorers write them (legacy "club
 * staff add/replace/remove logos" policies). Uploading the club's own logo
 * also sets the club's logo address.
 */
@Injectable()
export class LogosService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly storage: StorageService,
    private readonly clubs: ClubsRepository,
  ) {}

  /** Puts (or replaces: the app uploads with upsert) a logo in the club's folder. */
  async upload(
    club: ClubAccess,
    path: string,
    file: UploadedImage | undefined,
  ): Promise<LogoView> {
    if (!file?.buffer?.length)
      throw Errors.badRequest('Send the picture as "file"', 'FILE_REQUIRED');
    const key = this.keyOf(club.clubId, path);
    await this.storage.put('logos', key, file.buffer, file.mimetype);
    const url = this.storage.publicUrl('logos', key);
    if (CLUB_LOGO.test(key.slice(club.clubId.length + 1)))
      await this.clubs.update(this.db, club.clubId, {
        // A new address each time, so pages don't keep showing an old logo.
        logoUrl: `${url}?v=${Date.now()}`,
      });
    return { path: key, url };
  }

  async remove(club: ClubAccess, path: string): Promise<void> {
    const key = this.keyOf(club.clubId, path);
    await this.storage.delete('logos', key);
    const current = await this.clubs.findById(this.db, club.clubId);
    const url = this.storage.publicUrl('logos', key);
    if (
      current?.logoUrl &&
      (current.logoUrl === url || current.logoUrl.startsWith(`${url}?`))
    )
      await this.clubs.update(this.db, club.clubId, { logoUrl: null });
  }

  /**
   * The object's key: always inside the club's own folder, and named like a
   * picture (the app names them <kind>/<hex>.png or .jpg). Other names could
   * clash with the files the local storage driver keeps beside each object.
   */
  private keyOf(clubId: string, path: string): string {
    const p = path.replace(/^\/+/, '');
    if (
      !p ||
      !IMAGE_NAME.test(p) ||
      p.split('/').some((part) => !part || part === '..' || part === '.')
    )
      throw Errors.badRequest('Invalid file name', 'INVALID_FILE_KEY');
    return `${clubId}/${p}`;
  }
}
