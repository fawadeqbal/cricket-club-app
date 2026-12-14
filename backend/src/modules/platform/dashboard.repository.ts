import { Injectable } from '@nestjs/common';
import { sql } from 'drizzle-orm';
import type { DbOrTx } from '../../database/database.types.js';

/** The numbers of one window (the last d days, or the d days before). */
export interface LegacyWindow {
  newClubs: number;
  matches: number;
  revenue: number;
  activeClubs: number;
  liveViewers: number;
}

/** admin_dashboard()'s jsonb, key for key (without generatedAt). */
export interface LegacyDashboard {
  clubs: {
    total: number;
    pro: number;
    trial: number;
    free: number;
    suspended: number;
  };
  current: LegacyWindow;
  previous: LegacyWindow;
  mrr: number;
  queues: {
    paymentsToCheck: number;
    trialsEndingSoon: number;
    proExpiringSoon: number;
    liveNow: number;
  };
  daily: {
    day: string;
    newClubs: number;
    matches: number;
    revenue: number;
    activeClubs: number;
  }[];
  topCities: { label: string; value: number }[];
}

/** Platform-wide numbers for the admin dashboard (reads every area's tables). */
@Injectable()
export class DashboardRepository {
  /** Supabase ran in UTC: days start at midnight UTC for the rest of this transaction. */
  async useUtc(tx: DbOrTx): Promise<void> {
    await tx.execute(sql`set local time zone 'UTC'`);
  }

  /**
   * legacy admin_dashboard(p_days), same query. Days are UTC days, as on
   * Supabase: call it inside a transaction after `set local time zone 'UTC'`
   * (see DashboardService).
   */
  async numbers(db: DbOrTx, days: number): Promise<LegacyDashboard> {
    const { rows } = await db.execute<{ res: LegacyDashboard }>(sql`
      with bounds as (
        select t0, t0 - make_interval(days => ${days}::int) as p0
        from (select date_trunc('day', now()) - make_interval(days => ${days}::int - 1) as t0) x
      ), days as (
        select generate_series((select p0 from bounds), date_trunc('day', now()), interval '1 day') as day
      ), active as (
        select date_trunc('day', m.updated_at) as day, m.club_id from matches m where m.updated_at >= (select p0 from bounds)
        union select date_trunc('day', t.created_at), t.club_id from transactions t where t.created_at >= (select p0 from bounds)
        union select date_trunc('day', cm.updated_at), cm.club_id from club_members cm where cm.updated_at >= (select p0 from bounds)
      ), daily as (
        select days.day,
          (select count(*) from clubs c where c.created_at >= days.day and c.created_at < days.day + interval '1 day') as new_clubs,
          (select count(*) from matches m where m.status <> 'upcoming' and m.starts_at >= days.day and m.starts_at < days.day + interval '1 day') as matches,
          (select coalesce(sum(b.amount_pkr), 0) from billing_events b where b.kind = 'payment' and b.at >= days.day and b.at < days.day + interval '1 day') as revenue,
          (select count(distinct a.club_id) from active a where a.day = days.day) as active_clubs
        from days
      ), win as (
        select (day >= (select t0 from bounds)) as cur, sum(new_clubs) nc, sum(matches) m, sum(revenue) r, round(avg(active_clubs)) ac
        from daily group by 1
      ), viewers as (
        select (coalesce(l.live_since, l.created_at) >= (select t0 from bounds)) as cur,
               sum(case when l.fans->>'peak' ~ '^[0-9]+$' then (l.fans->>'peak')::bigint else 0 end) as v
        from live_cameras l
        where coalesce(l.live_since, l.created_at) >= (select p0 from bounds)
        group by 1
      ), mix as (
        select
          count(*) as total,
          count(*) filter (where plan = 'pro' and (plan_expires_at is null or plan_expires_at > now())) as pro,
          count(*) filter (where not (plan = 'pro' and (plan_expires_at is null or plan_expires_at > now())) and trial_ends_at > now()) as trial,
          count(*) filter (where status = 'suspended') as suspended
        from clubs
      )
      select jsonb_build_object(
        'clubs', (select jsonb_build_object('total', total, 'pro', pro, 'trial', trial, 'free', total - pro - trial, 'suspended', suspended) from mix),
        'current', (select jsonb_build_object('newClubs', coalesce(nc, 0), 'matches', coalesce(m, 0), 'revenue', coalesce(r, 0), 'activeClubs', coalesce(ac, 0),
                       'liveViewers', coalesce((select v from viewers where viewers.cur), 0)) from win where cur),
        'previous', (select jsonb_build_object('newClubs', coalesce(nc, 0), 'matches', coalesce(m, 0), 'revenue', coalesce(r, 0), 'activeClubs', coalesce(ac, 0),
                        'liveViewers', coalesce((select v from viewers where not viewers.cur), 0)) from win where not cur),
        'mrr', (select pro from mix) * coalesce((select price_month_pkr from plans where id = 'pro'), 0),
        'queues', jsonb_build_object(
          'paymentsToCheck', (select count(*) from payment_requests where status = 'pending'),
          'trialsEndingSoon', (select count(*) from clubs where plan = 'free' and trial_ends_at > now() and trial_ends_at < now() + interval '3 days'),
          'proExpiringSoon', (select count(*) from clubs where plan = 'pro' and plan_expires_at < now() + interval '7 days'),
          'liveNow', (select count(*) from matches where status = 'live')),
        'daily', (select coalesce(jsonb_agg(jsonb_build_object('day', to_char(day, 'YYYY-MM-DD'), 'newClubs', new_clubs, 'matches', matches,
                    'revenue', revenue, 'activeClubs', active_clubs) order by day), '[]') from daily where day >= (select t0 from bounds)),
        'topCities', (select coalesce(jsonb_agg(jsonb_build_object('label', city, 'value', n) order by n desc, city), '[]')
                      from (select coalesce(nullif(city, ''), 'No city') city, count(*) n from clubs group by 1 order by 2 desc, 1 limit 6) x)
      ) as res`);
    return rows[0]!.res;
  }

  /**
   * Support tickets someone should answer: open, or an unread reply on a
   * ticket that isn't closed (the panel's sidebar badge).
   */
  async supportToAnswer(db: DbOrTx): Promise<number> {
    const { rows } = await db.execute<{ n: number }>(sql`
      select count(*)::int as n from support_tickets
      where status = 'open' or (admin_unread > 0 and status <> 'closed')`);
    return rows[0]?.n ?? 0;
  }
}
