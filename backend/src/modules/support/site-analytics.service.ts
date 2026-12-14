import { Injectable } from '@nestjs/common';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import type { SiteReportQuery, SiteVisitsQuery } from './dto/site.dto.js';
import { SiteAnalyticsRepository } from './site-analytics.repository.js';
import { siteDevice, siteIsBot, siteSource } from './site-classify.js';
import { left } from './support.rules.js';

/** What the request itself says about the visitor (headers set by the CDN in front). */
export interface SiteRequest {
  userAgent: string;
  /** cf-ipcountry / x-vercel-ip-country */
  country: string;
  /** cf-region / x-vercel-ip-country-region */
  region: string;
  /** cf-ipcity / x-vercel-ip-city */
  city: string;
}

const VISIT = /^v_[a-z0-9]{8,40}$/;
const VISITOR = /^u_[a-z0-9]{8,40}$/;
/** A busy visitor id (a script) starts at most this many visits a day. */
const VISITS_PER_DAY = 40;
/** Pages and presses counted in one visit. */
const EVENTS_PER_VISIT = 300;

const isObject = (v: unknown): v is Record<string, unknown> =>
  typeof v === 'object' && v !== null && !Array.isArray(v);

/** A JSON field as text, the way Postgres `->>` reads it. */
function text(o: Record<string, unknown>, key: string): string | null {
  const v = o[key];
  if (v === undefined || v === null) return null;
  if (typeof v === 'string') return v;
  return typeof v === 'object' ? JSON.stringify(v) : String(v as number);
}

const clamp = (
  v: number | undefined,
  fallback: number,
  lo: number,
  hi: number,
) => Math.max(lo, Math.min(v ?? fallback, hi));

/**
 * The marketing website's visit counter and the admin panel's Marketing site
 * pages. Ports site_track, admin_site_report and admin_site_visits of
 * supabase/migrations/20270102000000_site_analytics.sql.
 */
@Injectable()
export class SiteAnalyticsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly repo: SiteAnalyticsRepository,
  ) {}

  /**
   * One event from the website (legacy site_track): a page view, a press of a
   * Download / Google Play button, or time on the site when the tab is hidden.
   * Bots, junk and someone else's visit id are dropped without an error.
   *
   * Fields (the website's short names): k view|click|leave, v visit id,
   * u visitor id, p path (with the query on a visit's first view), r referrer,
   * l language, h the site's host, c country from the time zone, b button,
   * t target download|apk|play, s seconds on the site.
   */
  async track(body: unknown, req: SiteRequest): Promise<void> {
    // The legacy call wrapped the event as { p: {...} }; take either.
    const p = isObject(body) && isObject(body.p) ? body.p : body;
    if (!isObject(p)) return;
    const ua = left(req.userAgent, 400);
    const k = text(p, 'k');
    const vid = text(p, 'v');
    const uid = text(p, 'u');
    if (
      (k !== 'view' && k !== 'click' && k !== 'leave') ||
      !vid ||
      !VISIT.test(vid) ||
      !uid ||
      !VISITOR.test(uid) ||
      siteIsBot(ua)
    )
      return;

    let path = left(text(p, 'p') ?? '/', 400);
    if (!path.startsWith('/')) path = `/${path}`;
    const cleanPath = path
      .split('#')[0]!
      .split('?')[0]!
      .replace(/\/index\.html$/, '/');
    const button =
      left((text(p, 'b') ?? '').replace(/[^a-z0-9_]/g, ''), 40) || null;
    const t = text(p, 't');
    const target = t === 'download' || t === 'apk' || t === 'play' ? t : null;
    const s = text(p, 's');
    const seconds =
      s !== null && /^[0-9]{1,6}$/.test(s)
        ? Math.min(Number(s), 6 * 3600)
        : null;
    const geo = req.country.toUpperCase();
    const c = text(p, 'c');

    await this.db.transaction(async (tx) => {
      const v = await this.repo.findVisit(tx, vid);
      if (v && v.visitorId !== uid) return;

      if (k === 'leave') {
        if (v && seconds !== null) await this.repo.noteLeave(tx, vid, seconds);
        return;
      }

      if (!v) {
        if ((await this.repo.countRecentVisits(tx, uid)) >= VISITS_PER_DAY)
          return;
        const src = siteSource(path, text(p, 'r'), ua, text(p, 'h'));
        const dev = siteDevice(ua);
        const lang = /^([A-Za-z]{2,3})/.exec(text(p, 'l') ?? '');
        await this.repo.insertVisit(tx, {
          id: vid,
          visitorId: uid,
          landingPath: cleanPath,
          referrerHost: src.referrerHost,
          source: src.source,
          medium: src.medium,
          campaign: src.campaign,
          country:
            /^[A-Z]{2}$/.test(geo) && geo !== 'XX'
              ? geo
              : c !== null && /^[A-Z]{2}$/.test(c)
                ? c
                : null,
          region: left(req.region, 60) || null,
          city: left(req.city, 60) || null,
          device: dev.device,
          os: dev.os,
          browser: dev.browser,
          lang: lang ? lang[1]!.toLowerCase() : null,
          pages: k === 'view' ? 1 : 0,
        });
        if (k === 'view') {
          await this.repo.addEvent(tx, {
            visitId: vid,
            kind: 'view',
            path: cleanPath,
          });
          return;
        }
      } else if (v.pages + v.clicks >= EVENTS_PER_VISIT) {
        return;
      } else if (k === 'view') {
        await this.repo.noteView(tx, vid);
        await this.repo.addEvent(tx, {
          visitId: vid,
          kind: 'view',
          path: cleanPath,
        });
        return;
      }

      // A press of a Download / Google Play button.
      if (!button || !target) return;
      await this.repo.noteClick(
        tx,
        vid,
        button,
        target === 'apk' || target === 'play',
      );
      await this.repo.addEvent(tx, {
        visitId: vid,
        kind: 'click',
        path: cleanPath,
        button,
        target,
      });
    });
  }

  /** admin_site_report: the last `days` days (1 to 365, default 7). */
  report(q: SiteReportQuery): Promise<unknown> {
    return this.repo.report(clamp(q.days, 7, 1, 365));
  }

  /** admin_site_visits: a page of visits, filtered by outcome, source or a search. */
  visits(q: SiteVisitsQuery): Promise<unknown> {
    const search = (q.q ?? '').replace(/^ +| +$/g, '').toLowerCase();
    return this.repo.visits({
      days: clamp(q.days, 7, 1, 365),
      page: Math.max(1, q.page ?? 1),
      size: clamp(q.pageSize, 20, 1, 500),
      did: q.did ?? null,
      source: q.source ?? null,
      q: search || null,
    });
  }
}
