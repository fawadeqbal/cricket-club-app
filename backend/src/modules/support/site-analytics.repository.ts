import { Injectable } from '@nestjs/common';
import { eq, sql } from 'drizzle-orm';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import { siteEvents, siteVisits } from '../../database/schema/index.js';

export type SiteVisitRow = typeof siteVisits.$inferSelect;
export type NewSiteVisit = typeof siteVisits.$inferInsert;

/** Time on the site, from the visit's start, at most six hours (legacy site_track). */
const SECONDS_SO_FAR = sql`greatest(${siteVisits.seconds}, least(extract(epoch from now() - ${siteVisits.startedAt})::integer, 6 * 3600))`;

/** Queries of site_visits and site_events, and the admin panel's Marketing site reports. */
@Injectable()
export class SiteAnalyticsRepository {
  constructor(@InjectDb() private readonly db: Db) {}

  async findVisit(db: DbOrTx, id: string): Promise<SiteVisitRow | null> {
    const [row] = await db
      .select()
      .from(siteVisits)
      .where(eq(siteVisits.id, id))
      .limit(1);
    return row ?? null;
  }

  /** Visits this visitor id started in the last day. */
  async countRecentVisits(db: DbOrTx, visitorId: string): Promise<number> {
    const [row] = await db
      .select({ n: sql<number>`count(*)::int` })
      .from(siteVisits)
      .where(
        sql`${siteVisits.visitorId} = ${visitorId} and ${siteVisits.startedAt} > now() - interval '1 day'`,
      );
    return row?.n ?? 0;
  }

  async insertVisit(db: DbOrTx, values: NewSiteVisit): Promise<void> {
    await db.insert(siteVisits).values(values).onConflictDoNothing();
  }

  async addEvent(
    db: DbOrTx,
    e: {
      visitId: string;
      kind: 'view' | 'click';
      path: string;
      button?: string | null;
      target?: string | null;
    },
  ): Promise<void> {
    await db.insert(siteEvents).values(e);
  }

  /** The tab was hidden or closed: time on the site. */
  async noteLeave(db: DbOrTx, id: string, seconds: number): Promise<void> {
    await db
      .update(siteVisits)
      .set({
        seconds: sql`greatest(${siteVisits.seconds}, ${seconds}::integer)`,
        lastAt: sql`greatest(${siteVisits.lastAt}, now() - interval '1 second')`,
      })
      .where(eq(siteVisits.id, id));
  }

  /** Another page read in the visit. */
  async noteView(db: DbOrTx, id: string): Promise<void> {
    await db
      .update(siteVisits)
      .set({
        pages: sql`${siteVisits.pages} + 1`,
        lastAt: sql`now()`,
        seconds: SECONDS_SO_FAR,
      })
      .where(eq(siteVisits.id, id));
  }

  /** A press of a Download / Google Play button; `download` when the APK started or Play opened. */
  async noteClick(
    db: DbOrTx,
    id: string,
    button: string,
    download: boolean,
  ): Promise<void> {
    await db
      .update(siteVisits)
      .set({
        clicks: sql`${siteVisits.clicks} + 1`,
        lastButton: button,
        lastAt: sql`now()`,
        downloads: download
          ? sql`${siteVisits.downloads} + 1`
          : sql`${siteVisits.downloads}`,
        seconds: SECONDS_SO_FAR,
      })
      .where(eq(siteVisits.id, id));
  }

  /**
   * admin → Marketing site: the report over the last `days` days, with the
   * period before for comparison (legacy admin_site_report, same JSON).
   * Day boundaries are Pakistan time.
   */
  async report(days: number): Promise<unknown> {
    const D = sql`${days}::int`;
    const T1 = sql`now()`;
    const T0 = sql`(now() - make_interval(days => ${D}))`;
    const P0 = sql`(now() - make_interval(days => 2 * ${D}))`;
    const FRESH = sql`(now() - interval '5 minutes')`;
    const totals = (from: string, start: typeof T0, end: typeof T0) => sql`(
      select jsonb_build_object(
        'visitors', count(distinct visitor_id), 'visits', count(*), 'pageViews', coalesce(sum(pages), 0),
        'engagedVisits', count(*) filter (where engaged), 'clickedVisits', count(*) filter (where clicked),
        'clicks', coalesce(sum(clicks), 0), 'downloadedVisits', count(*) filter (where downloaded),
        'downloads', coalesce(sum(downloads), 0),
        'medianSeconds', coalesce(round(percentile_cont(0.5) within group (order by seconds) filter (where seconds > 0)), 0),
        'newClubs', (select count(*) from clubs c where c.created_at >= ${start} and c.created_at < ${end}))
      from ${sql.raw(from)})`;
    const res = await this.db.execute<{ report: unknown }>(sql`
      with w as (
        select v.*, (v.pages > 1 or v.seconds >= 10 or v.clicks > 0) as engaged,
               (v.clicks > 0) as clicked, (v.downloads > 0) as downloaded
          from site_visits v where v.started_at >= ${T0} and v.started_at < ${T1}
      ), pw as (
        select v.*, (v.pages > 1 or v.seconds >= 10 or v.clicks > 0) as engaged,
               (v.clicks > 0) as clicked, (v.downloads > 0) as downloaded
          from site_visits v where v.started_at >= ${P0} and v.started_at < ${T0}
      ), days as (
        select to_char(g::date, 'YYYY-MM-DD') as day
          from generate_series((${T0} at time zone 'Asia/Karachi')::date,
                               (${T1} at time zone 'Asia/Karachi')::date, interval '1 day') g
      )
      select jsonb_build_object(
        'days', ${D},
        'generatedAt', ${T1},
        'totals', ${totals('w', T0, T1)},
        'previous', ${totals('pw', P0, T0)},
        'daily', (select coalesce(jsonb_agg(jsonb_build_object('day', days.day,
                    'visitors', coalesce(x.visitors, 0), 'visits', coalesce(x.visits, 0),
                    'clicked', coalesce(x.clicked, 0), 'downloaded', coalesce(x.downloaded, 0)) order by days.day), '[]')
                  from days left join (
                    select to_char((started_at at time zone 'Asia/Karachi')::date, 'YYYY-MM-DD') as day,
                           count(distinct visitor_id) visitors, count(*) visits,
                           count(*) filter (where clicked) clicked, count(*) filter (where downloaded) downloaded
                      from w group by 1) x on x.day = days.day),
        'sources', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visits desc), '[]') from (
                      select source, medium, count(distinct visitor_id) visitors, count(*) visits,
                             count(*) filter (where clicked) clicked, count(*) filter (where downloaded) downloaded
                        from w group by 1, 2 order by 4 desc limit 200) x),
        'campaigns', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visits desc), '[]') from (
                      select campaign, source, medium, count(distinct visitor_id) visitors, count(*) visits,
                             count(*) filter (where clicked) clicked, count(*) filter (where downloaded) downloaded
                        from w where campaign is not null group by 1, 2, 3 order by 5 desc limit 200) x),
        'pages', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visits desc), '[]') from (
                      select landing_path as path, count(*) visits, count(*) filter (where clicked) clicked,
                             count(*) filter (where downloaded) downloaded
                        from w group by 1 order by 2 desc limit 300) x),
        'buttons', (select coalesce(jsonb_agg(to_jsonb(x) order by x.clicks desc), '[]') from (
                      select e.button, (array_agg(e.target order by e.at desc))[1] as target, count(*) clicks,
                             (select count(*) from w where w.last_button = e.button and w.downloaded) downloaded
                        from site_events e
                       where e.kind = 'click' and e.button is not null and e.at >= ${T0} and e.at < ${T1}
                       group by 1 order by 3 desc limit 200) x),
        'countries', (select coalesce(jsonb_agg(jsonb_build_object('country', c.country, 'visitors', c.visitors,
                        'regions', coalesce((select jsonb_agg(jsonb_build_object('name', r.region, 'visitors', r.n) order by r.n desc)
                                               from (select region, count(distinct visitor_id) n from w
                                                      where coalesce(w.country, 'Unknown') = c.country and region is not null
                                                      group by 1 order by 2 desc limit 20) r), '[]'))
                        order by c.visitors desc), '[]')
                      from (select coalesce(country, 'Unknown') country, count(distinct visitor_id) visitors
                              from w group by 1 order by 2 desc limit 250) c),
        'cities', (select coalesce(jsonb_agg(to_jsonb(x) order by x.visitors desc), '[]') from (
                      select city, country, count(distinct visitor_id) visitors from w where city is not null
                       group by 1, 2 order by 3 desc limit 200) x),
        'devices', jsonb_build_object(
            'device', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                         from (select device name, count(distinct visitor_id) n from w group by 1) x),
            'os', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                     from (select os name, count(distinct visitor_id) n from w group by 1 order by 2 desc limit 8) x),
            'browser', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                          from (select browser name, count(distinct visitor_id) n from w group by 1 order by 2 desc limit 8) x),
            'lang', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                       from (select coalesce(lang, '?') name, count(distinct visitor_id) n from w group by 1 order by 2 desc limit 8) x),
            'site', (select coalesce(jsonb_agg(jsonb_build_object('name', name, 'visitors', n) order by n desc), '[]')
                       from (select case when landing_path like '/ur/%' then 'ur' else 'en' end name, count(distinct visitor_id) n
                               from w group by 1) x)),
        'live', jsonb_build_object(
            'now', (select count(*) from site_visits where last_at >= ${FRESH}),
            'recent', (select coalesce(jsonb_agg(jsonb_build_object(
                          'at', x.last_at, 'country', x.country, 'region', x.region, 'city', x.city, 'source', x.source,
                          'path', x.landing_path, 'button', x.last_button,
                          'did', case when x.downloads > 0 then 'downloaded' when x.clicks > 0 then 'clicked'
                                      when x.last_at >= ${FRESH} then 'reading' else 'left' end) order by x.last_at desc), '[]')
                         from (select * from site_visits order by last_at desc limit 10) x))
      ) as report`);
    return res.rows[0]?.report;
  }

  /**
   * admin → Marketing site → Visits: one page of visits, newest first, with
   * what each did (legacy admin_site_visits, same JSON).
   */
  async visits(p: {
    days: number;
    page: number;
    size: number;
    did: string | null;
    source: string | null;
    q: string | null;
  }): Promise<unknown> {
    const FRESH = sql`(now() - interval '5 minutes')`;
    const DID = sql`${p.did}::text`;
    const SRC = sql`${p.source}::text`;
    const Q = sql`${p.q}::text`;
    const byDid = sql`(${DID} is null or ${DID} = '' or did = ${DID})`;
    const res = await this.db.execute<{ page: unknown }>(sql`
      with w as (
        select v.*, case when v.downloads > 0 then 'downloaded' when v.clicks > 0 then 'clicked'
                         when v.last_at >= ${FRESH} then 'reading' else 'left' end as did
          from site_visits v
         where v.started_at >= now() - make_interval(days => ${p.days}::int)
      ), f as (
        select * from w
         where (${SRC} is null or ${SRC} = '' or source = ${SRC})
           and (${Q} is null or lower(concat_ws(' ', city, region, country, landing_path, campaign, source)) like '%' || ${Q} || '%')
      )
      select jsonb_build_object(
        'page', ${p.page}::int, 'pageSize', ${p.size}::int,
        'total', (select count(*) from f where ${byDid}),
        'counts', (select jsonb_build_object('all', count(*),
                     'downloaded', count(*) filter (where did = 'downloaded'), 'clicked', count(*) filter (where did = 'clicked'),
                     'reading', count(*) filter (where did = 'reading'), 'left', count(*) filter (where did = 'left')) from f),
        'sources', (select coalesce(jsonb_agg(source order by n desc), '[]') from (select source, count(*) n from w group by 1) s),
        'items', (select coalesce(jsonb_agg(jsonb_build_object(
                     'at', x.last_at, 'startedAt', x.started_at, 'country', x.country, 'region', x.region, 'city', x.city,
                     'source', x.source, 'medium', x.medium, 'campaign', x.campaign, 'path', x.landing_path,
                     'device', x.device, 'os', x.os, 'browser', x.browser, 'lang', x.lang, 'pages', x.pages,
                     'seconds', x.seconds, 'did', x.did, 'button', x.last_button) order by x.last_at desc), '[]')
                    from (select * from f where ${byDid}
                           order by last_at desc offset ${(p.page - 1) * p.size} limit ${p.size}) x)
      ) as page`);
    return res.rows[0]?.page;
  }
}
