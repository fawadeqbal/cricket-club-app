import { Injectable } from '@nestjs/common';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  type ClubLiveChanges,
  ClubLiveRepository,
} from './club-live.repository.js';
import type { SaveClubLiveDto } from './dto/club-live.dto.js';
import { LiveCommon } from './live-common.service.js';
import { type ClubLiveView, toClubLiveView } from './live.views.js';

/**
 * The club's live settings and always-on camera link. Legacy: the club_live
 * table through PostgREST, RLS "streamers ..." (owner, admin, scorer; no
 * delete), triggers club_live_destination_in_club and club_live_pro.
 */
@Injectable()
export class ClubLiveService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly clubLive: ClubLiveRepository,
    private readonly common: LiveCommon,
  ) {}

  async get(clubId: string): Promise<{ clubLive: ClubLiveView | null }> {
    const row = await this.clubLive.find(clubId);
    return { clubLive: row ? toClubLiveView(row) : null };
  }

  /**
   * Adds the club's settings or changes the given fields. The destination
   * must be the club's own; Live must be in the plan every time (the legacy
   * upsert fired the BEFORE INSERT plan check even when the row existed).
   */
  async save(clubId: string, dto: SaveClubLiveDto): Promise<ClubLiveView> {
    const set: ClubLiveChanges = {
      ...(dto.destinationId !== undefined && {
        destinationId: dto.destinationId,
      }),
      ...(dto.extraDestinations !== undefined && {
        extraDestinations: dto.extraDestinations,
      }),
      ...(dto.websiteOnly !== undefined && { websiteOnly: dto.websiteOnly }),
      ...(dto.websiteOn !== undefined && { websiteOn: dto.websiteOn }),
      ...(dto.autoStart !== undefined && { autoStart: dto.autoStart }),
      ...(dto.showStrip !== undefined && { showStrip: dto.showStrip }),
      ...(dto.showPopups !== undefined && { showPopups: dto.showPopups }),
      ...(dto.endAfterResult !== undefined && {
        endAfterResult: dto.endAfterResult,
      }),
    };
    const row = await this.db.transaction(async (tx) => {
      await this.common.assertDestinationInClub(dto.destinationId, clubId, tx);
      await this.common.assertLive(clubId, tx);
      return this.clubLive.upsert(clubId, set, tx);
    });
    return toClubLiveView(row);
  }
}
