import { Global, Module, type OnModuleInit } from '@nestjs/common';
import { and, eq } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { clubMembers, matches } from '../../database/schema/index.js';
import { AuthModule } from '../../modules/auth/auth.module.js';
import { RealtimeGateway } from './realtime.gateway.js';
import { RealtimeService } from './realtime.service.js';

@Global()
@Module({
  imports: [AuthModule],
  providers: [RealtimeService, RealtimeGateway],
  exports: [RealtimeService],
})
export class RealtimeModule implements OnModuleInit {
  constructor(
    private readonly realtime: RealtimeService,
    @InjectDb() private readonly db: Db,
  ) {}

  /** Rooms every client needs; areas add their own. */
  onModuleInit(): void {
    const isMember = async (userId: string, clubId: string) => {
      const [m] = await this.db
        .select({ id: clubMembers.id })
        .from(clubMembers)
        .where(
          and(
            eq(clubMembers.clubId, clubId),
            eq(clubMembers.profileId, userId),
            eq(clubMembers.status, 'active'),
          ),
        )
        .limit(1);
      return !!m;
    };
    this.realtime.registerRoom('user', async (user, id) => user?.id === id);
    this.realtime.registerRoom(
      'club',
      async (user, id) => !!user && (await isMember(user.id, id)),
    );
    // Live scorecards: public matches for anyone, others for the club (legacy realtime + RLS on matches).
    this.realtime.registerRoom('match', async (user, id) => {
      const [m] = await this.db
        .select({ isPublic: matches.isPublic, clubId: matches.clubId })
        .from(matches)
        .where(eq(matches.id, id))
        .limit(1);
      if (!m) return false;
      return m.isPublic || (!!user && (await isMember(user.id, m.clubId)));
    });
  }
}
