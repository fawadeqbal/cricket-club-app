import { randomUUID } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { EntitlementsService } from '../entitlements/entitlements.service.js';
import { AvailabilityRepository } from './availability.repository.js';
import { BallsRepository } from './balls.repository.js';
import {
  jsonEqual,
  readCursor,
  requireFields,
  sentFields,
  toPage,
  toTimestamp,
} from './cricket.util.js';
import type {
  AdminMatchView,
  AvailabilityView,
  BallView,
  MatchView,
} from './cricket.views.js';
import type { AdminListQuery, MatchIncludeQuery } from './dto/common.dto.js';
import type { ListMatchesQuery, MatchFieldsDto } from './dto/matches.dto.js';
import { MatchRealtime } from './match-realtime.service.js';
import {
  type MatchRow,
  MatchesRepository,
  type NewMatchRow,
} from './matches.repository.js';

const notFound = () => Errors.notFound('Match not found', 'MATCH_NOT_FOUND');

/** The columns a client may write (club, scorer, short id and timestamps are the server's). */
const WRITABLE = [
  'teamA',
  'teamB',
  'kind',
  'format',
  'overs',
  'ballsPerOver',
  'ballType',
  'venue',
  'startsAt',
  'status',
  'squadA',
  'squadB',
  'tossWinner',
  'tossDecision',
  'battingFirst',
  'freeHit',
  'lastManBats',
  'result',
  'tournamentId',
  'fixtureId',
  'isPublic',
  'scoredByUs',
  'teamAId',
  'teamBId',
  'captainA',
  'keeperA',
  'captainB',
  'keeperB',
  'awards',
  'xiSizeA',
  'xiSizeB',
  'publicCard',
  'publicHide',
  'manualScore',
  'details',
  'fanNotes',
] as const satisfies readonly (keyof MatchFieldsDto)[];

interface Saved {
  before: MatchRow | undefined;
  after: MatchRow;
}

/**
 * Matches. Legacy RLS on `matches`: club members read (anyone, through the
 * public pages, when the match is public); owner, admin and scorer add, edit
 * and score; owner and admin delete; platform owner and support manage every
 * club's matches, every platform admin reads them. Triggers ported here:
 * matches_limit (enforce_match_limit), matches_notify and matches_live_push
 * (the match.changed and match.card.changed events), t_touch (updated_at),
 * and Supabase Realtime on matches (MatchRealtime).
 */
@Injectable()
export class MatchesService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly matches: MatchesRepository,
    private readonly balls: BallsRepository,
    private readonly availability: AvailabilityRepository,
    private readonly entitlements: EntitlementsService,
    private readonly events: DomainEvents,
    private readonly live: MatchRealtime,
  ) {}

  /** The club's matches, latest start first, with balls and availability when asked. */
  async list(club: ClubAccess, q: ListMatchesQuery): Promise<Page<MatchView>> {
    const rows = await this.matches.listByClub(
      club.clubId,
      q.limit,
      readCursor(q.cursor),
    );
    const page = toPage(rows, q.limit, (r) => r);
    return { ...page, items: await this.withExtras(club, page.items, q) };
  }

  async get(
    club: ClubAccess,
    matchId: string,
    q: MatchIncludeQuery,
  ): Promise<MatchView> {
    const m = await this.matches.find(matchId);
    if (!m || m.clubId !== club.clubId) throw notFound();
    const [view] = await this.withExtras(club, [m], q);
    return view!;
  }

  /** A new match with an id made here (the admin panel). */
  create(
    user: AuthUser,
    club: ClubAccess,
    dto: MatchFieldsDto,
  ): Promise<MatchView> {
    return this.save(user, club.clubId, randomUUID(), dto, 'create');
  }

  /**
   * Creates the match with the id made on the phone, or updates it (the
   * app saves the whole row on every change, offline first): a write sent
   * twice is one row. Fields left out keep their value.
   */
  upsert(
    user: AuthUser,
    club: ClubAccess,
    matchId: string,
    dto: MatchFieldsDto,
  ): Promise<MatchView> {
    return this.save(user, club.clubId, matchId, dto, 'upsert');
  }

  /** Changes only the fields sent. */
  update(
    user: AuthUser,
    club: ClubAccess,
    matchId: string,
    dto: MatchFieldsDto,
  ): Promise<MatchView> {
    return this.save(user, club.clubId, matchId, dto, 'update');
  }

  /** Deletes the match with its balls and availability. */
  async remove(club: ClubAccess, matchId: string): Promise<void> {
    const [gone] = await this.matches.delete(matchId, club.clubId);
    if (!gone) throw notFound();
    this.live.matchDeleted(gone);
  }

  async adminList(q: AdminListQuery): Promise<Page<AdminMatchView>> {
    const rows = await this.matches.adminList(
      q.clubId,
      q.limit,
      readCursor(q.cursor),
    );
    return toPage(rows, q.limit, (r) => r);
  }

  // ------------------------------------------------------------------ saving

  private async save(
    user: AuthUser,
    clubId: string,
    matchId: string,
    dto: MatchFieldsDto,
    mode: 'create' | 'upsert' | 'update',
  ): Promise<MatchView> {
    const set = this.fields(dto);
    const saved = await this.db.transaction(async (tx): Promise<Saved> => {
      let before =
        mode === 'create' ? undefined : await this.matches.lock(matchId, tx);
      if (!before) {
        if (mode === 'update') throw notFound();
        requireFields(dto, ['teamA', 'teamB']);
        await this.checkLinks(clubId, set, undefined, tx);
        await this.checkLimit(
          {
            id: matchId,
            clubId,
            kind: set.kind ?? 'match',
            scoredByUs: set.scoredByUs ?? true,
            status: set.status ?? 'upcoming',
            startsAt: set.startsAt ?? new Date(),
          },
          undefined,
          tx,
        );
        const made = await this.matches.insertIfAbsent(
          {
            ...set,
            teamA: dto.teamA,
            teamB: dto.teamB,
            id: matchId,
            clubId,
            scorerId: user.id,
          },
          tx,
        );
        if (made) return { before: undefined, after: made };
        // Made meanwhile by a retry of the same write: update it instead.
        before = await this.matches.lock(matchId, tx);
        if (!before) throw notFound();
      }
      if (before.clubId !== clubId)
        throw mode === 'update'
          ? notFound()
          : Errors.conflict(
              'This id belongs to a match of another club',
              'MATCH_IN_OTHER_CLUB',
            );
      await this.checkLinks(clubId, set, before, tx);
      await this.checkLimit(
        {
          id: before.id,
          clubId,
          kind: set.kind ?? before.kind,
          scoredByUs: set.scoredByUs ?? before.scoredByUs,
          status: set.status ?? before.status,
          startsAt: set.startsAt ?? before.startsAt,
        },
        before,
        tx,
      );
      return { before, after: await this.matches.update(before.id, set, tx) };
    });
    this.afterSave(saved);
    return saved.after;
  }

  /**
   * Legacy enforce_match_limit (before insert or update on matches): a club
   * on a plan with a monthly limit can't start (live or completed) more
   * scored matches in a calendar month. Practice matches, results typed in
   * (not scored by us), upcoming matches and matches that already started
   * don't count against it, so a match under way keeps saving.
   */
  private async checkLimit(
    next: {
      id: string;
      clubId: string;
      kind: string;
      scoredByUs: boolean;
      status: string;
      startsAt: Date;
    },
    before: MatchRow | undefined,
    tx: DbOrTx,
  ): Promise<void> {
    if (next.kind !== 'match' || !next.scoredByUs || next.status === 'upcoming')
      return;
    if (before && (before.status === 'live' || before.status === 'completed'))
      return;
    const limit = await this.entitlements.limit(
      next.clubId,
      'maxMatchesMonth',
      tx,
    );
    if (limit === null) return;
    await this.matches.lockMatchLimit(next.clubId, tx);
    const used = await this.matches.countScoredInMonth(
      next.clubId,
      next.id,
      next.startsAt,
      tx,
    );
    if (used >= limit)
      throw Errors.planRequired(
        `Your plan allows ${limit} scored matches a month. Upgrade to Pro for unlimited matches.`,
        'MATCH_LIMIT_REACHED',
      );
  }

  /** The tournament and fixture a match points at must be the club's own. */
  private async checkLinks(
    clubId: string,
    set: Partial<NewMatchRow>,
    before: MatchRow | undefined,
    tx: DbOrTx,
  ): Promise<void> {
    if (
      set.tournamentId &&
      set.tournamentId.toLowerCase() !== before?.tournamentId &&
      !(await this.matches.tournamentInClub(set.tournamentId, clubId, tx))
    )
      throw Errors.rule(
        'That tournament is not one of this club’s tournaments',
        'TOURNAMENT_NOT_IN_CLUB',
      );
    if (
      set.fixtureId &&
      set.fixtureId.toLowerCase() !== before?.fixtureId &&
      !(await this.matches.fixtureInClub(set.fixtureId, clubId, tx))
    )
      throw Errors.rule(
        'That fixture is not in one of this club’s tournaments',
        'FIXTURE_NOT_IN_CLUB',
      );
  }

  /** After the commit: domain events (legacy notify triggers) and live page updates. */
  private afterSave({ before, after }: Saved): void {
    if (
      !before ||
      before.status !== after.status ||
      before.result !== after.result
    )
      this.events.emit('match.changed', {
        matchId: after.id,
        clubId: after.clubId,
        created: !before,
        status: after.status,
        previousStatus: before?.status ?? null,
        result: after.result,
        previousResult: before?.result ?? null,
      });
    if (before && !jsonEqual(before.publicCard, after.publicCard))
      this.events.emit('match.card.changed', {
        matchId: after.id,
        clubId: after.clubId,
        shortId: after.shortId,
        isPublic: after.isPublic,
        card: after.publicCard,
        previousCard: before.publicCard,
      });
    this.live.matchSaved(after, !before, before?.tournamentId ?? null);
  }

  private fields(dto: MatchFieldsDto): Partial<NewMatchRow> {
    const { startsAt, ...rest } = sentFields(dto, WRITABLE);
    return {
      ...rest,
      ...(startsAt !== undefined ? { startsAt: toTimestamp(startsAt) } : {}),
    };
  }

  // ------------------------------------------------------------------ reading

  /**
   * Adds the balls and availability answers when asked. Platform admins who
   * aren't members see the balls of public matches only and no answers (the
   * legacy policies on ball_events and availability had no platform rule).
   */
  private async withExtras(
    club: ClubAccess,
    rows: MatchRow[],
    q: MatchIncludeQuery,
  ): Promise<MatchView[]> {
    if (!q.withBalls && !q.withAvailability) return rows;
    const member = !club.viaPlatform;
    const balls = new Map<string, BallView[]>();
    if (q.withBalls) {
      const ids = rows.filter((r) => member || r.isPublic).map((r) => r.id);
      for (const b of await this.balls.listForMatches(ids)) {
        const list = balls.get(b.matchId) ?? [];
        list.push({
          id: b.id,
          inningsNo: b.inningsNo,
          seq: b.seq,
          payload: b.payload,
          createdAt: b.createdAt,
        });
        balls.set(b.matchId, list);
      }
    }
    const answers = new Map<string, AvailabilityView[]>();
    if (q.withAvailability && member) {
      const rowsA = await this.availability.listForMatches(
        rows.map((r) => r.id),
      );
      for (const a of rowsA) {
        const list = answers.get(a.matchId) ?? [];
        list.push({
          memberId: a.memberId,
          answer: a.answer,
          updatedAt: a.updatedAt,
        });
        answers.set(a.matchId, list);
      }
    }
    return rows.map((r) => ({
      ...r,
      ...(q.withBalls ? { balls: balls.get(r.id) ?? [] } : {}),
      ...(q.withAvailability ? { availability: answers.get(r.id) ?? [] } : {}),
    }));
  }
}
