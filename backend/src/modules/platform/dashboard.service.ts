import { Injectable } from '@nestjs/common';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  DashboardRepository,
  type LegacyWindow,
} from './dashboard.repository.js';

/** One window of the dashboard: the last `days` days, or the `days` before them. */
export interface DashboardWindow {
  newClubs: number;
  /** Matches that started (live or played) in the window. */
  matches: number;
  /** Pro payments recorded, in rupees. */
  revenuePkr: number;
  /** Clubs active on an average day (a match, ledger entry or roster change). */
  activeClubs: number;
  /** The Facebook peak of each live that started in the window, added up. */
  liveViewers: number;
}

export interface DashboardView {
  generatedAt: Date;
  /** The window length used (1..365). */
  days: number;
  clubs: {
    total: number;
    pro: number;
    trial: number;
    free: number;
    suspended: number;
  };
  current: DashboardWindow;
  previous: DashboardWindow;
  /** Paying Pro clubs times the monthly Pro price. */
  mrrPkr: number;
  queues: {
    paymentsToCheck: number;
    trialsEndingSoon: number;
    proExpiringSoon: number;
    liveNow: number;
    /** Support tickets open, or with a reply nobody has read yet. */
    supportToAnswer: number;
  };
  /** One row per UTC day of the current window, oldest first. */
  daily: {
    day: string;
    newClubs: number;
    matches: number;
    revenuePkr: number;
    activeClubs: number;
  }[];
  topCities: { label: string; value: number }[];
}

const window = (w: LegacyWindow): DashboardWindow => ({
  newClubs: Number(w.newClubs),
  matches: Number(w.matches),
  revenuePkr: Number(w.revenue),
  activeClubs: Number(w.activeClubs),
  liveViewers: Number(w.liveViewers),
});

/**
 * The admin dashboard. Ports admin_dashboard(p_days)
 * (supabase/migrations/20261231000000_admin_panel.sql), plus the support
 * badge count the panel read from support_tickets beside it.
 */
@Injectable()
export class DashboardService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: DashboardRepository,
  ) {}

  async get(days?: number): Promise<DashboardView> {
    const d = Math.max(1, Math.min(days ?? 7, 365));
    const generatedAt = new Date();
    const { n, support } = await this.db.transaction(
      async (tx) => {
        await this.repo.useUtc(tx);
        return {
          n: await this.repo.numbers(tx, d),
          support: await this.repo.supportToAnswer(tx),
        };
      },
      { accessMode: 'read only' },
    );
    return {
      generatedAt,
      days: d,
      clubs: n.clubs,
      current: window(n.current),
      previous: window(n.previous),
      mrrPkr: Number(n.mrr),
      queues: { ...n.queues, supportToAnswer: support },
      daily: n.daily.map((r) => ({
        day: r.day,
        newClubs: Number(r.newClubs),
        matches: Number(r.matches),
        revenuePkr: Number(r.revenue),
        activeClubs: Number(r.activeClubs),
      })),
      topCities: n.topCities,
    };
  }
}
