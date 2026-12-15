import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import type { AuthUser } from '../access/auth-user.js';
import type { UpdateSettingsDto } from './dto/settings.dto.js';
import {
  type AppSettingsChange,
  type AppSettingsRow,
  SettingsRepository,
} from './settings.repository.js';

/** An account clubs pay Pro into. */
export interface PayMethodView {
  kind: string;
  title: string;
  accountName: string;
  accountNumber: string;
}

/** The app settings anyone may read (legacy policy "anyone reads app settings"). */
export interface AppSettingsView {
  apkUrl: string;
  playUrl: string;
  appVersion: string;
  apkSize: string;
  payMethods: PayMethodView[];
  payNote: string;
  payWhatsapp: string;
  referralsOn: boolean;
  referralRewardDays: number;
  referralDiscountPct: number;
  referralMaxPerYear: number;
  /** Live video on club websites, for every club (off saves the relay's upload). */
  websiteVideoOn: boolean;
  /**
   * Where clients get their data: supabase, moving (Supabase is read-only for
   * the minute the final copy runs) or api (use apiUrl). Set by the switch
   * command only (backend/scripts/switch-backend.sh).
   */
  backend: 'supabase' | 'moving' | 'api';
  /** This API's address without /v1; '' until the switch. */
  apiUrl: string;
  updatedAt: Date;
}

/** The same, for the panel, with who changed them last. */
export interface AdminSettingsView extends AppSettingsView {
  updatedBy: string | null;
}

/** A plan as the website compares them (legacy public_site_config().plans). */
export interface SitePlanView {
  priceMonthPkr: number;
  priceYearPkr: number;
  /** null = unlimited */
  maxMembers: number | null;
  maxMatchesMonth: number | null;
  maxActiveTournaments: number | null;
  maxTournamentTeams: number | null;
  trialDays: number;
  liveStream: boolean;
  playerStats: boolean;
  brackets: boolean;
  exports: boolean;
  fundGoals: boolean;
  autoReminders: boolean;
}

/** Everything the marketing site shows that the panel controls. */
export interface SiteConfigView {
  apkUrl: string;
  playUrl: string;
  version: string;
  apkSize: string;
  updatedAt: Date;
  /** By plan id: free, pro. */
  plans: Record<string, SitePlanView>;
}

/** pay_methods keeps the app's snake_case keys, as stored on Supabase. */
const payMethodsOf = (raw: unknown): PayMethodView[] =>
  (Array.isArray(raw) ? raw : [])
    .filter(
      (m): m is Record<string, unknown> =>
        !!m && typeof m === 'object' && !Array.isArray(m),
    )
    .map((m) => ({
      kind: str(m.kind),
      title: str(m.title),
      accountName: str(m.account_name),
      accountNumber: str(m.account_number),
    }));
const str = (v: unknown): string =>
  typeof v === 'string'
    ? v
    : typeof v === 'number' || typeof v === 'boolean'
      ? String(v)
      : '';

const publicView = (r: AppSettingsRow): AppSettingsView => ({
  apkUrl: r.apkUrl,
  playUrl: r.playUrl,
  appVersion: r.appVersion,
  apkSize: r.apkSize,
  payMethods: payMethodsOf(r.payMethods),
  payNote: r.payNote,
  payWhatsapp: r.payWhatsapp,
  referralsOn: r.referralsOn,
  referralRewardDays: r.referralRewardDays,
  referralDiscountPct: r.referralDiscountPct,
  referralMaxPerYear: r.referralMaxPerYear,
  websiteVideoOn: r.websiteVideoOn,
  backend: backendOf(r.backend),
  apiUrl: r.apiUrl,
  updatedAt: r.updatedAt,
});

const backendOf = (v: string): AppSettingsView['backend'] =>
  v === 'api' || v === 'moving' ? v : 'supabase';

const SITE = ['apkUrl', 'playUrl', 'appVersion', 'apkSize'] as const;
const PAY = ['payMethods', 'payNote', 'payWhatsapp'] as const;
const REFERRALS = [
  'referralsOn',
  'referralRewardDays',
  'referralDiscountPct',
  'referralMaxPerYear',
] as const;
const LIVE = ['websiteVideoOn'] as const;

/**
 * App settings: the download links, the accounts clubs pay into, invite
 * rewards. Ports the app_settings table rules (read by anyone, changed by an
 * owner), its app_settings_touch trigger and public_site_config()
 * (supabase/migrations: app_settings, site_config_auto_reminders, promo_referrals).
 */
@Injectable()
export class SettingsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly settings: SettingsRepository,
  ) {}

  /** What the app reads (payment accounts) and anyone could read before. */
  async forApp(): Promise<AppSettingsView> {
    return publicView(await this.settings.get(this.db));
  }

  async forAdmin(): Promise<AdminSettingsView> {
    const row = await this.settings.get(this.db);
    return { ...publicView(row), updatedBy: row.updatedBy };
  }

  /** Only a platform owner changes them (legacy policy "owner edits app settings"). */
  async update(
    user: AuthUser,
    dto: UpdateSettingsDto,
  ): Promise<AdminSettingsView> {
    const sent = (keys: readonly (keyof UpdateSettingsDto)[]) =>
      keys.some((k) => dto[k] !== undefined);
    if (user.platformRole !== 'owner') {
      const what = [
        sent(SITE) && 'the website settings',
        sent(PAY) && 'payment accounts',
        sent(REFERRALS) && 'invite rewards',
        sent(LIVE) && 'the website live video',
      ].filter(Boolean);
      throw Errors.forbidden(
        `Only an owner can change ${what.length === 1 ? what[0] : 'the app settings'}.`,
        'PLATFORM_PERMISSION_REQUIRED',
      );
    }
    const change: AppSettingsChange = {
      apkUrl: dto.apkUrl,
      playUrl: dto.playUrl,
      appVersion: dto.appVersion,
      apkSize: dto.apkSize,
      payMethods: dto.payMethods?.map((m) => ({
        kind: m.kind,
        title: m.title,
        account_name: m.accountName ?? '',
        account_number: m.accountNumber,
      })),
      payNote: dto.payNote,
      payWhatsapp: dto.payWhatsapp,
      referralsOn: dto.referralsOn,
      referralRewardDays: dto.referralRewardDays,
      referralDiscountPct: dto.referralDiscountPct,
      referralMaxPerYear: dto.referralMaxPerYear,
      websiteVideoOn: dto.websiteVideoOn,
    };
    for (const k of Object.keys(change) as (keyof AppSettingsChange)[])
      if (change[k] === undefined) delete change[k];
    const row = await this.settings.update(this.db, change, user.id);
    return { ...publicView(row), updatedBy: row.updatedBy };
  }

  /** legacy public_site_config(): the download details and the plan catalogue. */
  async siteConfig(): Promise<SiteConfigView> {
    const [s, rows] = await Promise.all([
      this.settings.get(this.db),
      this.settings.plans(this.db),
    ]);
    const plans: Record<string, SitePlanView> = {};
    for (const p of rows)
      plans[p.id] = {
        priceMonthPkr: p.priceMonthPkr,
        priceYearPkr: p.priceYearPkr,
        maxMembers: p.maxMembers,
        maxMatchesMonth: p.maxMatchesMonth,
        maxActiveTournaments: p.maxActiveTournaments,
        maxTournamentTeams: p.maxTournamentTeams,
        trialDays: p.trialDays,
        liveStream: p.liveStream,
        playerStats: p.playerStats,
        brackets: p.brackets,
        exports: p.exports,
        fundGoals: p.fundGoals,
        autoReminders: p.autoReminders,
      };
    return {
      apkUrl: s.apkUrl,
      playUrl: s.playUrl,
      version: s.appVersion,
      apkSize: s.apkSize,
      updatedAt: s.updatedAt,
      plans,
    };
  }
}
