import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import type { Page, PageQuery } from '../../common/http/pagination.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import {
  readCursor,
  requireFields,
  sentFields,
  toPage,
  toTimestamp,
} from './cricket.util.js';
import type { AdminPlayerView, PlayerView } from './cricket.views.js';
import type {
  AdminPlayersQuery,
  PlayerFieldsDto,
  UpsertPlayerDto,
} from './dto/players.dto.js';
import {
  type NewPlayerRow,
  type PlayerRow,
  PlayersRepository,
} from './players.repository.js';

const notFound = () => Errors.notFound('Player not found', 'PLAYER_NOT_FOUND');

/**
 * Squad players (a name is enough; one without a member link is a guest).
 * Legacy RLS on `players`: members read; owner, admin, treasurer and scorer
 * add and edit; owner and admin delete; platform owner and support manage,
 * every platform admin reads.
 */
@Injectable()
export class PlayersService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly players: PlayersRepository,
  ) {}

  async list(clubId: string, q: PageQuery): Promise<Page<PlayerView>> {
    const rows = await this.players.listByClub(
      clubId,
      q.limit,
      readCursor(q.cursor),
    );
    return toPage(rows, q.limit, (r) => r);
  }

  async get(clubId: string, playerId: string): Promise<PlayerView> {
    const p = await this.players.find(playerId);
    if (!p || p.clubId !== clubId) throw notFound();
    return p;
  }

  async create(clubId: string, dto: PlayerFieldsDto): Promise<PlayerView> {
    requireFields(dto, ['name']);
    return this.db.transaction(async (tx) => {
      await this.checkLinks(clubId, [dto], new Set(), tx);
      return this.players.insert(
        { ...this.fields(dto), name: dto.name, clubId },
        tx,
      );
    });
  }

  /**
   * Creates or updates several players at once with the ids made on the
   * phone (the app sends its queued player writes in one request). Fields
   * left out keep their value. A player may be merged into another one of
   * the same batch.
   */
  upsertMany(clubId: string, list: UpsertPlayerDto[]): Promise<PlayerView[]> {
    // The same player twice in one batch: the later version wins.
    const byId = new Map<string, UpsertPlayerDto>();
    for (const p of list) byId.set(p.id.toLowerCase(), p);
    const batch = [...byId.values()];
    const ids = new Set(byId.keys());
    return this.db.transaction(async (tx) => {
      const existing = new Map(
        (await this.players.lockMany([...ids], tx)).map((p) => [p.id, p]),
      );
      if ([...existing.values()].some((p) => p.clubId !== clubId))
        throw Errors.conflict(
          'This id belongs to a player of another club',
          'PLAYER_IN_OTHER_CLUB',
        );
      for (const p of batch)
        if (!existing.has(p.id.toLowerCase())) requireFields(p, ['name']);
      await this.checkLinks(clubId, batch, ids, tx);
      const saved = new Map<string, PlayerRow>();
      for (const p of mergeTargetsFirst(batch)) {
        const id = p.id.toLowerCase();
        saved.set(id, await this.saveOne(clubId, id, p, existing.get(id), tx));
      }
      return batch.map((p) => saved.get(p.id.toLowerCase())!);
    });
  }

  async update(
    clubId: string,
    playerId: string,
    dto: PlayerFieldsDto,
  ): Promise<PlayerView> {
    return this.db.transaction(async (tx) => {
      const [existing] = await this.players.lockMany([playerId], tx);
      if (!existing || existing.clubId !== clubId) throw notFound();
      await this.checkLinks(clubId, [dto], new Set(), tx);
      return this.players.update(playerId, this.fields(dto), tx);
    });
  }

  async remove(clubId: string, playerId: string): Promise<void> {
    const rows = await this.players.delete(playerId, clubId);
    if (!rows.length) throw notFound();
  }

  async adminList(q: AdminPlayersQuery): Promise<Page<AdminPlayerView>> {
    const rows = await this.players.adminList(
      { clubId: q.clubId, includeMerged: q.includeMerged },
      q.limit,
      readCursor(q.cursor),
    );
    return toPage(rows, q.limit, (r) => r);
  }

  private async saveOne(
    clubId: string,
    id: string,
    dto: PlayerFieldsDto,
    existing: PlayerRow | undefined,
    tx: DbOrTx,
  ): Promise<PlayerRow> {
    if (!existing) {
      requireFields(dto, ['name']);
      const made = await this.players.insertIfAbsent(
        { ...this.fields(dto), name: dto.name, id, clubId },
        tx,
      );
      if (made) return made;
      // Made meanwhile by a retry of the same write.
      const [again] = await this.players.lockMany([id], tx);
      if (!again || again.clubId !== clubId)
        throw Errors.conflict(
          'This id belongs to a player of another club',
          'PLAYER_IN_OTHER_CLUB',
        );
    }
    return this.players.update(id, this.fields(dto), tx);
  }

  /**
   * The squad, member and merged-into player must be the club's own (the
   * database only checked that they exist). `batchIds`: players being saved
   * in the same request, which may be merge targets.
   */
  private async checkLinks(
    clubId: string,
    list: PlayerFieldsDto[],
    batchIds: Set<string>,
    tx: DbOrTx,
  ): Promise<void> {
    const ids = (pick: (p: PlayerFieldsDto) => string | null | undefined) => [
      ...new Set(
        list
          .map(pick)
          .filter((v): v is string => !!v)
          .map((v) => v.toLowerCase()),
      ),
    ];
    const teamIds = ids((p) => p.teamId);
    const memberIds = ids((p) => p.memberId);
    const mergedIds = ids((p) => p.mergedInto).filter((v) => !batchIds.has(v));
    const teams = await this.players.teamsInClub(teamIds, clubId, tx);
    if (teamIds.some((t) => !teams.has(t)))
      throw Errors.rule(
        'That team is not one of this club’s teams',
        'TEAM_NOT_IN_CLUB',
      );
    const members = await this.players.membersInClub(memberIds, clubId, tx);
    if (memberIds.some((m) => !members.has(m)))
      throw Errors.rule(
        'That member is not in this club',
        'MEMBER_NOT_IN_CLUB',
      );
    const merged = await this.players.playersInClub(mergedIds, clubId, tx);
    if (mergedIds.some((m) => !merged.has(m)))
      throw Errors.rule(
        'The player to merge into is not in this club',
        'PLAYER_NOT_IN_CLUB',
      );
  }

  private fields(dto: PlayerFieldsDto): Partial<NewPlayerRow> {
    const { mergedAt, createdAt, ...rest } = sentFields(dto, [
      'name',
      'role',
      'teamId',
      'memberId',
      'phone',
      'status',
      'mergedInto',
      'mergedAt',
      'addedInMatch',
      'createdAt',
    ]);
    return {
      ...rest,
      ...(mergedAt !== undefined
        ? { mergedAt: mergedAt === null ? null : toTimestamp(mergedAt) }
        : {}),
      ...(createdAt !== undefined ? { createdAt: toTimestamp(createdAt) } : {}),
    };
  }
}

/** Saves a merge target before the players merged into it (the reference must exist). */
function mergeTargetsFirst(batch: UpsertPlayerDto[]): UpsertPlayerDto[] {
  const ids = new Set(batch.map((p) => p.id.toLowerCase()));
  const done = new Set<string>();
  const pending = [...batch];
  const out: UpsertPlayerDto[] = [];
  while (pending.length) {
    const i = pending.findIndex((p) => {
      const target = p.mergedInto?.toLowerCase();
      return (
        !target ||
        target === p.id.toLowerCase() ||
        !ids.has(target) ||
        done.has(target)
      );
    });
    // A merge loop: keep the order and let the database decide.
    const [next] = pending.splice(i < 0 ? 0 : i, 1);
    out.push(next!);
    done.add(next!.id.toLowerCase());
  }
  return out;
}
