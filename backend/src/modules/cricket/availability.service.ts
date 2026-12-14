import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { AccessService } from '../access/access.service.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import { ClubPermission } from '../access/permissions.js';
import { AvailabilityRepository } from './availability.repository.js';
import type { AvailabilityView } from './cricket.views.js';
import type { AvailabilityAnswerDto } from './dto/availability.dto.js';
import { MatchesRepository } from './matches.repository.js';

const notFound = () => Errors.notFound('Match not found', 'MATCH_NOT_FOUND');

/**
 * The route only needs View (every member answers for themselves), which
 * suspended clubs keep; answers are writes, so a suspended club refuses them
 * like every other write ("suspended clubs become read-only").
 */
function assertWritable(club: ClubAccess): void {
  if (club.clubStatus !== 'active')
    throw Errors.forbidden(
      'This club is suspended, so it can only be viewed.',
      'CLUB_SUSPENDED',
    );
}

/**
 * Who can play each match. Legacy RLS on `availability`: club members read;
 * every member answers for themselves, owners and admins for anyone in the
 * club (no platform rule).
 */
@Injectable()
export class AvailabilityService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly answers: AvailabilityRepository,
    private readonly matches: MatchesRepository,
    private readonly access: AccessService,
  ) {}

  async list(club: ClubAccess, matchId: string): Promise<AvailabilityView[]> {
    await this.matchOf(club, matchId);
    return (await this.answers.listForMatches([matchId])).map((a) => ({
      memberId: a.memberId,
      answer: a.answer,
      updatedAt: a.updatedAt,
    }));
  }

  /** Saves answers (one per member; a later answer replaces the earlier one). */
  async put(
    user: AuthUser,
    club: ClubAccess,
    matchId: string,
    list: AvailabilityAnswerDto[],
  ): Promise<AvailabilityView[]> {
    assertWritable(club);
    const byMember = new Map<string, string>();
    for (const a of list) byMember.set(a.memberId.toLowerCase(), a.answer);
    await this.db.transaction(async (tx) => {
      await this.matchOf(club, matchId, tx);
      await this.assertMayAnswer(user, club, [...byMember.keys()], tx);
      await this.answers.upsert(
        matchId,
        [...byMember].map(([memberId, answer]) => ({ memberId, answer })),
        tx,
      );
    });
    return this.list(club, matchId);
  }

  async remove(
    user: AuthUser,
    club: ClubAccess,
    matchId: string,
    memberId: string,
  ): Promise<void> {
    assertWritable(club);
    await this.db.transaction(async (tx) => {
      await this.matchOf(club, matchId, tx);
      await this.assertMayAnswer(user, club, [memberId], tx);
      if (!(await this.answers.delete(matchId, memberId, tx)))
        throw Errors.notFound('No answer to remove', 'AVAILABILITY_NOT_FOUND');
    });
  }

  private async matchOf(club: ClubAccess, matchId: string, db?: DbOrTx) {
    const m = await this.matches.find(matchId, db);
    if (!m || m.clubId !== club.clubId) throw notFound();
    return m;
  }

  /** Members of this club only; someone else's answer needs AvailabilityManage (owner, admin). */
  private async assertMayAnswer(
    user: AuthUser,
    club: ClubAccess,
    memberIds: string[],
    tx: DbOrTx,
  ): Promise<void> {
    const members = await this.answers.membersOfClub(
      memberIds,
      club.clubId,
      tx,
    );
    if (members.length !== new Set(memberIds).size)
      throw Errors.rule(
        'That member is not in this club',
        'MEMBER_NOT_IN_CLUB',
      );
    if (members.every((m) => m.profileId === user.id)) return;
    if (
      !(await this.access.can(
        user,
        club.clubId,
        ClubPermission.AvailabilityManage,
      ))
    )
      throw Errors.forbidden(
        'Only the club owner and admins can answer for other members',
        'AVAILABILITY_NOT_YOURS',
      );
  }
}
