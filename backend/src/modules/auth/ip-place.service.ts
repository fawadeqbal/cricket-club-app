import { Injectable, Logger } from '@nestjs/common';
import { and, eq, gt, sql } from 'drizzle-orm';
import { AppConfig } from '../../config/app-config.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import { ipPlaces } from '../../database/schema/index.js';

export interface Place {
  city: string;
  region: string;
  country: string;
  countryCode: string;
  network: string;
}

const KEEP_DAYS = 30;

/**
 * The town of an IP, for "Security & devices" (legacy ip-place Edge Function).
 * Only ever asked about the caller's own IP. Kept 30 days in ip_places.
 */
@Injectable()
export class IpPlaceService {
  private readonly logger = new Logger(IpPlaceService.name);

  constructor(
    @InjectDb() private readonly db: Db,
    private readonly config: AppConfig,
  ) {}

  async cached(ip: string): Promise<Place | null> {
    const [row] = await this.db
      .select()
      .from(ipPlaces)
      .where(
        and(
          eq(ipPlaces.ip, ip),
          gt(
            ipPlaces.lookedUpAt,
            sql`now() - make_interval(days => ${KEEP_DAYS})`,
          ),
        ),
      )
      .limit(1);
    return row
      ? {
          city: row.city,
          region: row.region,
          country: row.country,
          countryCode: row.countryCode,
          network: row.network,
        }
      : null;
  }

  /** Cached place, or a fresh lookup (saved). Null when unknown or lookups are off. */
  async place(ip: string | null): Promise<Place | null> {
    if (!ip) return null;
    const kept = await this.cached(ip);
    if (kept || !this.config.get('IP_LOOKUP_ENABLED')) return kept;
    const found = await this.lookUp(ip).catch((err: unknown) => {
      this.logger.warn({ err, ip }, 'IP lookup failed');
      return null;
    });
    if (found) {
      await this.db
        .insert(ipPlaces)
        .values({ ip, ...found, lookedUpAt: new Date() })
        .onConflictDoUpdate({
          target: ipPlaces.ip,
          set: { ...found, lookedUpAt: new Date() },
        });
    }
    return found;
  }

  /** Looks the IP up in the background (after a sign-in). */
  lookUpLater(ip: string | null): void {
    if (!ip || !this.config.get('IP_LOOKUP_ENABLED')) return;
    void this.place(ip).catch(() => undefined);
  }

  private async lookUp(ip: string): Promise<Place | null> {
    const token = this.config.get('IPINFO_TOKEN');
    const signal = AbortSignal.timeout(5000);
    if (token) {
      const r = await fetch(
        `https://ipinfo.io/${encodeURIComponent(ip)}/json?token=${token}`,
        { signal },
      );
      if (!r.ok) return null;
      const j = (await r.json()) as Record<
        string,
        string | boolean | undefined
      >;
      if (j.bogon) return null;
      return {
        city: String(j.city ?? ''),
        region: String(j.region ?? ''),
        country: String(j.country_name ?? j.country ?? ''),
        countryCode: String(j.country ?? '').slice(0, 4),
        network: String(j.org ?? '').replace(/^AS\d+\s+/, ''),
      };
    }
    const r = await fetch(
      `https://ipwho.is/${encodeURIComponent(ip)}?fields=success,city,region,country,country_code,connection`,
      {
        signal,
      },
    );
    if (!r.ok) return null;
    const j = (await r.json()) as {
      success?: boolean;
      city?: string;
      region?: string;
      country?: string;
      country_code?: string;
      connection?: { isp?: string; org?: string };
    };
    if (!j.success) return null;
    return {
      city: j.city ?? '',
      region: j.region ?? '',
      country: j.country ?? '',
      countryCode: (j.country_code ?? '').slice(0, 4),
      network: j.connection?.isp || j.connection?.org || '',
    };
  }
}
