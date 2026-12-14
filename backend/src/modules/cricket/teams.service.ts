import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  readCursor,
  requireFields,
  sentFields,
  toPage,
  toTimestamp,
} from './cricket.util.js';
import type { AdminTeamView, TeamView } from './cricket.views.js';
import type { AdminListQuery } from './dto/common.dto.js';
import type { TeamFieldsDto } from './dto/teams.dto.js';
import { type NewTeamRow, TeamsRepository } from './teams.repository.js';

const notFound = () => Errors.notFound('Team not found', 'TEAM_NOT_FOUND');

/**
 * Teams: the club's own sides and saved opponents. Legacy RLS on `teams`:
 * members read; owner, admin, treasurer and scorer add and edit (players and
 * teams are made while scoring); owner and admin delete; platform owner and
 * support manage every club's teams, every platform admin reads them.
 */
@Injectable()
export class TeamsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly teams: TeamsRepository,
  ) {}

  async list(clubId: string, q: PageQuery): Promise<Page<TeamView>> {
    const rows = await this.teams.listByClub(
      clubId,
      q.limit,
      readCursor(q.cursor),
    );
    return toPage(rows, q.limit, (r) => r);
  }

  async get(clubId: string, teamId: string): Promise<TeamView> {
    const team = await this.teams.find(teamId);
    if (!team || team.clubId !== clubId) throw notFound();
    return team;
  }

  async create(clubId: string, dto: TeamFieldsDto): Promise<TeamView> {
    requireFields(dto, ['name']);
    return this.teams.insert(
      { ...this.fields(dto), name: dto.name, clubId },
      this.db,
    );
  }

  /**
   * Creates the team with the id made on the phone, or updates it: a write
   * sent twice is one row. Fields left out keep their value.
   */
  upsert(
    clubId: string,
    teamId: string,
    dto: TeamFieldsDto,
  ): Promise<TeamView> {
    return this.db.transaction(async (tx) => {
      let existing = await this.teams.lock(teamId, tx);
      if (!existing) {
        requireFields(dto, ['name']);
        const made = await this.teams.insertIfAbsent(
          { ...this.fields(dto), name: dto.name, id: teamId, clubId },
          tx,
        );
        if (made) return made;
        existing = await this.teams.lock(teamId, tx);
      }
      if (!existing || existing.clubId !== clubId)
        throw Errors.conflict(
          'This id belongs to a team of another club',
          'TEAM_IN_OTHER_CLUB',
        );
      return this.teams.update(teamId, this.fields(dto), tx);
    });
  }

  async update(
    clubId: string,
    teamId: string,
    dto: TeamFieldsDto,
  ): Promise<TeamView> {
    return this.db.transaction(async (tx) => {
      const existing = await this.teams.lock(teamId, tx);
      if (!existing || existing.clubId !== clubId) throw notFound();
      return this.teams.update(teamId, this.fields(dto), tx);
    });
  }

  /** Deletes the team; its players stay in the club without a squad. */
  async remove(clubId: string, teamId: string): Promise<void> {
    const rows = await this.teams.delete(teamId, clubId);
    if (!rows.length) throw notFound();
  }

  async adminList(q: AdminListQuery): Promise<Page<AdminTeamView>> {
    const rows = await this.teams.adminList(
      q.clubId,
      q.limit,
      readCursor(q.cursor),
    );
    return toPage(rows, q.limit, (r) => r);
  }

  private fields(dto: TeamFieldsDto): Partial<NewTeamRow> {
    const { createdAt, ...rest } = sentFields(dto, [
      'name',
      'shortName',
      'color',
      'isOwn',
      'createdAt',
    ]);
    return {
      ...rest,
      ...(createdAt !== undefined ? { createdAt: toTimestamp(createdAt) } : {}),
    };
  }
}
