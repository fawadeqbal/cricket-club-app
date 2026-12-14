import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { BallsRepository } from './balls.repository.js';
import type { BallView } from './cricket.views.js';
import type { BallDto, TrimBallsQuery } from './dto/balls.dto.js';
import { MatchRealtime } from './match-realtime.service.js';
import { MatchesRepository } from './matches.repository.js';

const notFound = () => Errors.notFound('Match not found', 'MATCH_NOT_FOUND');

/**
 * The ball-by-ball log (`ball_events`). Legacy RLS: read where the match is
 * public or the reader is a club member; owner, admin and scorer write, fix
 * and undo balls (no platform rule). Supabase Realtime on ball_events is the
 * `balls.changed` event in the match's room.
 */
@Injectable()
export class BallsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly balls: BallsRepository,
    private readonly matches: MatchesRepository,
    private readonly live: MatchRealtime,
  ) {}

  /** The match's balls in scoring order (innings, then ball number). */
  async list(club: ClubAccess, matchId: string): Promise<BallView[]> {
    const m = await this.matches.find(matchId);
    if (!m || m.clubId !== club.clubId) throw notFound();
    // A platform admin who isn't a member reads public matches' balls only.
    if (club.viaPlatform && !m.isPublic) return [];
    return (await this.balls.listForMatches([matchId])).map((b) => ({
      id: b.id,
      inningsNo: b.inningsNo,
      seq: b.seq,
      payload: b.payload,
      createdAt: b.createdAt,
    }));
  }

  /**
   * Adds balls, or replaces the ones with the same id (the phone makes the
   * id from match, innings and ball number, so a ball sent twice is one row).
   */
  async put(
    user: AuthUser,
    club: ClubAccess,
    matchId: string,
    list: BallDto[],
  ): Promise<{ saved: number }> {
    const byId = new Map<string, BallDto>();
    for (const b of list) byId.set(b.id.toLowerCase(), b);
    const balls = [...byId.entries()].map(([id, b]) => ({
      id,
      inningsNo: b.inningsNo,
      seq: b.seq,
      payload: b.payload,
    }));
    const { saved, match } = await this.db.transaction(async (tx) => {
      const m = await this.matches.find(matchId, tx);
      if (!m || m.clubId !== club.clubId) throw notFound();
      const taken = await this.balls.idsInOtherMatches(
        balls.map((b) => b.id),
        matchId,
        tx,
      );
      if (taken.length)
        throw Errors.conflict(
          'A ball id belongs to another match',
          'BALL_IN_OTHER_MATCH',
          { ids: taken },
        );
      return {
        saved: await this.balls.upsert(matchId, balls, user.id, tx),
        match: m,
      };
    });
    this.live.ballsChanged(match, {
      saved,
      deleted: 0,
      innings: [...new Set(balls.map((b) => b.inningsNo))].sort(
        (a, b) => a - b,
      ),
    });
    return { saved };
  }

  /**
   * Undo: drops the balls past the end of the log, either the end of one
   * innings (`inningsNo` + `fromSeq`) or whole innings from `fromInnings` on.
   */
  async trim(
    club: ClubAccess,
    matchId: string,
    q: TrimBallsQuery,
  ): Promise<{ deleted: number }> {
    const oneInnings = q.inningsNo !== undefined && q.fromSeq !== undefined;
    const partOfOne = q.inningsNo !== undefined || q.fromSeq !== undefined;
    const wholeInnings = q.fromInnings !== undefined;
    // Exactly one of the two forms, complete.
    if (partOfOne === wholeInnings || partOfOne !== oneInnings)
      throw Errors.badRequest(
        'Say which balls to drop: inningsNo with fromSeq, or fromInnings',
        'VALIDATION_FAILED',
      );
    const m = await this.matches.find(matchId);
    if (!m || m.clubId !== club.clubId) throw notFound();
    const deleted = oneInnings
      ? await this.balls.deleteFromSeq(
          matchId,
          q.inningsNo!,
          q.fromSeq!,
          this.db,
        )
      : await this.balls.deleteFromInnings(matchId, q.fromInnings!, this.db);
    if (deleted)
      this.live.ballsChanged(m, {
        saved: 0,
        deleted,
        innings: oneInnings ? [q.inningsNo!] : [],
      });
    return { deleted };
  }
}
