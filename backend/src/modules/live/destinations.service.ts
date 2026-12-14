import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { isUniqueViolation } from '../../database/pg-errors.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser } from '../access/auth-user.js';
import {
  type DestinationChanges,
  DestinationsRepository,
} from './destinations.repository.js';
import type {
  SaveDestinationDto,
  UpdateDestinationDto,
} from './dto/destination.dto.js';
import { LiveCommon } from './live-common.service.js';
import { type DestinationView, toDestinationView } from './live.views.js';

const notFound = () =>
  Errors.notFound('Destination not found', 'DESTINATION_NOT_FOUND');

/**
 * Saved stream destinations. Legacy: the live_destinations table through
 * PostgREST, RLS "streamers ..." (owner, admin, scorer: stream keys are
 * secret), triggers live_destinations_pro (require_live_stream) and
 * t_forget_fb_page.
 */
@Injectable()
export class DestinationsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly destinations: DestinationsRepository,
    private readonly common: LiveCommon,
    private readonly events: DomainEvents,
  ) {}

  async list(clubId: string): Promise<DestinationView[]> {
    return (await this.destinations.listForClub(clubId)).map(toDestinationView);
  }

  /**
   * Adds the destination with the app's id, or replaces the given fields of
   * the club's own one. Needs Live in the plan every time: the legacy upsert
   * fired the BEFORE INSERT plan check even when the row existed.
   */
  async save(
    user: AuthUser,
    clubId: string,
    id: string,
    dto: SaveDestinationDto,
  ): Promise<DestinationView> {
    try {
      const row = await this.db.transaction(async (tx) => {
        await this.common.assertLive(clubId, tx);
        const existing = await this.destinations.findById(id, tx, true);
        if (existing && existing.clubId !== clubId) throw notFound();
        const fbPageId =
          dto.fbPageId !== undefined
            ? dto.fbPageId
            : (existing?.fbPageId ?? null);
        assertStreamKey(dto.streamKey, fbPageId);
        const set: DestinationChanges & { streamKey: string } = {
          streamKey: dto.streamKey,
          ...(dto.name !== undefined && { name: dto.name }),
          ...(dto.kind !== undefined && { kind: dto.kind }),
          ...(dto.fbPageId !== undefined && { fbPageId: dto.fbPageId }),
          ...(dto.audience !== undefined && { audience: dto.audience }),
        };
        const saved = await this.destinations.upsertInClub(
          id,
          clubId,
          user.id,
          set,
          tx,
        );
        if (!saved) throw notFound();
        return saved;
      });
      return toDestinationView(row);
    } catch (err) {
      throw pageTaken(err);
    }
  }

  /** Changes some fields (a plain update: no plan check, as the legacy UPDATE policy). */
  async update(
    clubId: string,
    id: string,
    dto: UpdateDestinationDto,
  ): Promise<DestinationView> {
    const current = await this.destinations.findInClub(id, clubId);
    if (!current) throw notFound();
    const set: DestinationChanges = {
      ...(dto.name !== undefined && { name: dto.name }),
      ...(dto.kind !== undefined && { kind: dto.kind }),
      ...(dto.streamKey !== undefined && { streamKey: dto.streamKey }),
      ...(dto.fbPageId !== undefined && { fbPageId: dto.fbPageId }),
      ...(dto.audience !== undefined && { audience: dto.audience }),
    };
    if (!Object.keys(set).length) return toDestinationView(current);
    assertStreamKey(
      set.streamKey ?? current.streamKey,
      set.fbPageId !== undefined ? set.fbPageId : current.fbPageId,
    );
    try {
      const row = await this.destinations.update(id, clubId, set);
      if (!row) throw notFound();
      return toDestinationView(row);
    } catch (err) {
      throw pageTaken(err);
    }
  }

  /**
   * Deletes it. Links and the club's settings that used it lose it (the
   * foreign keys set null); the facebook area forgets a connected page
   * (live.destination.deleted, legacy t_forget_fb_page).
   */
  async remove(clubId: string, id: string): Promise<void> {
    const row = await this.destinations.delete(id, clubId);
    if (!row) throw notFound();
    this.events.emit('live.destination.deleted', {
      destinationId: row.id,
      clubId: row.clubId,
      fbPageId: row.fbPageId,
    });
  }
}

/** live_destinations_stream_key_check: a stream key, unless it is a connected page. */
function assertStreamKey(streamKey: string, fbPageId: string | null): void {
  if (fbPageId === null && streamKey.length < 1)
    throw Errors.badRequest(
      'Add the stream key from Facebook',
      'STREAM_KEY_REQUIRED',
    );
}

function pageTaken(err: unknown): unknown {
  return isUniqueViolation(err, 'live_destinations_fb_page')
    ? Errors.conflict(
        'This Facebook page is already saved for the club',
        'DESTINATION_PAGE_TAKEN',
      )
    : err;
}
