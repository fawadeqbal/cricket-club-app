import { Injectable } from '@nestjs/common';
import { and, eq, inArray, isNotNull, ne, sql } from 'drizzle-orm';
import { Errors } from '../../common/errors/app.exception.js';
import type { RequestMeta } from '../../common/decorators/request-meta.decorator.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db } from '../../database/database.types.js';
import {
  auditLog,
  ballEvents,
  clubMembers,
  clubs,
  fbOauthStates,
  fbPages,
  liveCameras,
  liveDestinations,
  matches,
  profiles,
  transactions,
  users,
} from '../../database/schema/index.js';
import { DomainEvents } from '../../infra/events/domain-events.service.js';
import { MailService } from '../../infra/mail/mail.service.js';
import type { AuthUser } from '../access/auth-user.js';
import type {
  ExchangeSupabaseDto,
  RequestCodeDto,
  UpdateProfileDto,
  VerifyCodeDto,
  PasswordSignInDto,
  TokenPairDto,
} from './dto/auth.dto.js';
import { type DeviceInfo, toDeviceInfo } from './dto/device.dto.js';
import { IpPlaceService } from './ip-place.service.js';
import { OtpService } from './otp.service.js';
import { PasswordService } from './password.service.js';
import { SessionService } from './session.service.js';
import { SupabaseExchangeService } from './supabase-exchange.service.js';
import { TokenService } from './token.service.js';

type UserRow = typeof users.$inferSelect;

export interface MeView {
  id: string;
  email: string | null;
  name: string;
  phone: string | null;
  language: string;
  platformRole: string | null;
  createdAt: Date;
}

/** Sign-in with emailed codes or a password, token refresh, sign-out, the profile, account deletion. */
@Injectable()
export class AuthService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly otp: OtpService,
    private readonly passwords: PasswordService,
    private readonly sessions: SessionService,
    private readonly tokens: TokenService,
    private readonly mail: MailService,
    private readonly events: DomainEvents,
    private readonly places: IpPlaceService,
    private readonly supabase: SupabaseExchangeService,
  ) {}

  /**
   * Emails a sign-in code. Answers the same whether or not the email has an
   * account, so the answer doesn't tell anyone which emails are registered.
   */
  async requestCode(dto: RequestCodeDto, meta: RequestMeta): Promise<void> {
    const device = toDeviceInfo(dto.device);
    if (dto.createUser === false && !(await this.findByEmail(dto.email)))
      return;
    const code = await this.otp.issue(dto.email, meta.ip);
    await this.mail.send({
      to: dto.email,
      subject: `Your sign-in code: ${code}`,
      text:
        `Your Cricket Club Manager sign-in code is ${code}.\n\n` +
        `It works once and expires soon. If you didn't ask for it, you can ignore this email.\n\n` +
        `آپ کا سائن اِن کوڈ ${code} ہے۔`,
      html:
        `<p>Your Cricket Club Manager sign-in code is</p><p style="font-size:28px;font-weight:700;letter-spacing:6px">${code}</p>` +
        `<p>It works once and expires soon. If you didn't ask for it, you can ignore this email.</p>` +
        `<p dir="rtl">آپ کا سائن اِن کوڈ <b>${code}</b> ہے۔</p>`,
    });
    await this.sessions.noteCodeEvent(dto.email, 'code_sent', device, meta.ip);
  }

  /** Checks the code; signs in, making the account on first sign-in. */
  async verifyCode(
    dto: VerifyCodeDto,
    meta: RequestMeta,
  ): Promise<TokenPairDto> {
    const device = toDeviceInfo(dto.device);
    if (!(await this.otp.verify(dto.email, dto.code))) {
      await this.sessions.noteCodeEvent(
        dto.email,
        'wrong_code',
        device,
        meta.ip,
      );
      throw Errors.badRequest(
        'That code is wrong or has expired. Ask for a new one.',
        'OTP_INVALID',
      );
    }
    const user =
      (await this.findByEmail(dto.email)) ?? (await this.createUser(dto.email));
    if (!user.emailConfirmedAt) {
      await this.db
        .update(users)
        .set({ emailConfirmedAt: new Date() })
        .where(eq(users.id, user.id));
    }
    return this.signIn(user, 'email', device, meta);
  }

  /** Password sign-in (the Play Store reviewer account, staff with passwords). */
  async passwordSignIn(
    dto: PasswordSignInDto,
    meta: RequestMeta,
  ): Promise<TokenPairDto> {
    const user = await this.findByEmail(dto.email);
    const ok = await this.passwords.verify(dto.password, user?.passwordHash);
    if (!user || !ok)
      throw Errors.badRequest('Wrong email or password', 'INVALID_CREDENTIALS');
    if (user.passwordHash && this.passwords.needsRehash(user.passwordHash)) {
      await this.db
        .update(users)
        .set({ passwordHash: await this.passwords.hash(dto.password) })
        .where(eq(users.id, user.id));
    }
    return this.signIn(user, 'password', toDeviceInfo(dto.device), meta);
  }

  /**
   * A phone that moves here from Supabase keeps its sign-in: its Supabase
   * access token (checked with the project's keys) for a session on the same
   * account, which the data copy brought over with its id.
   */
  async exchangeSupabase(
    dto: ExchangeSupabaseDto,
    meta: RequestMeta,
  ): Promise<TokenPairDto> {
    if (!this.supabase.enabled)
      throw Errors.notFound(
        'This server does not take Supabase sign-ins.',
        'SUPABASE_EXCHANGE_OFF',
      );
    const id = await this.supabase.userIdOf(dto.accessToken);
    const [user] = id
      ? await this.db.select().from(users).where(eq(users.id, id)).limit(1)
      : [];
    if (!user)
      throw Errors.unauthorized('Sign in again', 'SUPABASE_TOKEN_INVALID');
    return this.signIn(user, 'supabase', toDeviceInfo(dto.device), meta);
  }

  async refresh(
    refreshToken: string,
    meta: RequestMeta,
  ): Promise<TokenPairDto> {
    const r = await this.sessions.refresh(refreshToken, meta);
    if (!r.ok) {
      const message =
        r.code === 'REFRESH_TOKEN_REUSED'
          ? 'This sign-in was used on another device, so it was ended. Sign in again.'
          : 'Sign in again';
      throw Errors.unauthorized(message, r.code);
    }
    const access = await this.tokens.signAccess(r.userId, r.sessionId);
    return {
      accessToken: access.token,
      refreshToken: r.refreshToken,
      tokenType: 'Bearer',
      expiresIn: access.expiresIn,
      sessionId: r.sessionId,
      user: { id: r.userId, email: r.email },
    };
  }

  async me(user: AuthUser): Promise<MeView> {
    const [row] = await this.db
      .select({
        id: users.id,
        email: users.email,
        createdAt: users.createdAt,
        name: profiles.name,
        phone: profiles.phone,
        language: profiles.language,
      })
      .from(users)
      .leftJoin(profiles, eq(profiles.id, users.id))
      .where(eq(users.id, user.id))
      .limit(1);
    if (!row) throw Errors.unauthorized();
    return {
      id: row.id,
      email: row.email,
      name: row.name ?? '',
      phone: row.phone ?? null,
      language: row.language ?? 'en',
      platformRole: user.platformRole,
      createdAt: row.createdAt,
    };
  }

  async updateProfile(user: AuthUser, dto: UpdateProfileDto): Promise<MeView> {
    const set = {
      ...(dto.name !== undefined ? { name: dto.name.trim() } : {}),
      ...(dto.phone !== undefined ? { phone: dto.phone.trim() || null } : {}),
      ...(dto.language !== undefined ? { language: dto.language } : {}),
    };
    await this.db
      .insert(profiles)
      .values({ id: user.id, ...set })
      .onConflictDoUpdate({
        target: profiles.id,
        set: Object.keys(set).length ? set : { name: sql`${profiles.name}` },
      });
    return this.me(user);
  }

  /**
   * Deletes the account, and every club where this person is the only owner
   * with a sign-in (legacy delete_my_account). Records they made in clubs that
   * stay are kept without their name.
   */
  async deleteAccount(user: AuthUser): Promise<void> {
    const uid = user.id;
    await this.db.transaction(async (tx) => {
      const owned = await tx
        .select({ clubId: clubMembers.clubId })
        .from(clubMembers)
        .where(
          and(
            eq(clubMembers.profileId, uid),
            eq(clubMembers.role, 'owner'),
            eq(clubMembers.status, 'active'),
          ),
        );
      const gone: string[] = [];
      for (const { clubId } of owned) {
        const [other] = await tx
          .select({ id: clubMembers.id })
          .from(clubMembers)
          .where(
            and(
              eq(clubMembers.clubId, clubId),
              eq(clubMembers.role, 'owner'),
              eq(clubMembers.status, 'active'),
              isNotNull(clubMembers.profileId),
              ne(clubMembers.profileId, uid),
            ),
          )
          .limit(1);
        if (!other && !gone.includes(clubId)) gone.push(clubId);
      }
      if (gone.length) {
        await tx.delete(clubs).where(inArray(clubs.id, gone));
        await tx.delete(auditLog).where(inArray(auditLog.clubId, gone));
      }
      const profileDestinations = await tx
        .select({
          clubId: liveDestinations.clubId,
          pageId: liveDestinations.fbPageId,
        })
        .from(liveDestinations)
        .where(
          and(
            eq(liveDestinations.createdBy, uid),
            eq(liveDestinations.kind, 'profile'),
          ),
        );
      for (const d of profileDestinations) {
        if (d.pageId)
          await tx
            .delete(fbPages)
            .where(
              and(eq(fbPages.clubId, d.clubId), eq(fbPages.pageId, d.pageId)),
            );
      }
      await tx
        .delete(liveDestinations)
        .where(
          and(
            eq(liveDestinations.createdBy, uid),
            eq(liveDestinations.kind, 'profile'),
          ),
        );
      await tx.delete(fbOauthStates).where(eq(fbOauthStates.userId, uid));
      await tx
        .update(clubs)
        .set({ createdBy: null })
        .where(eq(clubs.createdBy, uid));
      await tx
        .update(transactions)
        .set({ createdBy: null })
        .where(eq(transactions.createdBy, uid));
      await tx
        .update(matches)
        .set({ scorerId: null })
        .where(eq(matches.scorerId, uid));
      await tx
        .update(ballEvents)
        .set({ createdBy: null })
        .where(eq(ballEvents.createdBy, uid));
      await tx
        .update(liveDestinations)
        .set({ createdBy: null })
        .where(eq(liveDestinations.createdBy, uid));
      await tx
        .update(liveCameras)
        .set({ createdBy: null })
        .where(eq(liveCameras.createdBy, uid));
      await tx.delete(users).where(eq(users.id, uid));
    });
    this.events.emit('auth.session.ended', {
      userId: uid,
      sessionId: user.sessionId,
      reason: 'deleted',
    });
    this.events.emit('auth.user.deleted', { userId: uid });
  }

  private async signIn(
    user: UserRow,
    method: string,
    device: DeviceInfo,
    meta: RequestMeta,
  ): Promise<TokenPairDto> {
    if (user.bannedUntil && user.bannedUntil.getTime() > Date.now()) {
      throw Errors.forbidden(
        'This account is blocked. Contact support.',
        'USER_BANNED',
      );
    }
    const { sessionId, refreshToken } = await this.db.transaction(
      async (tx) => {
        const s = await this.sessions.start(tx, {
          userId: user.id,
          ip: meta.ip,
          userAgent: meta.userAgent,
          device,
          method,
        });
        await tx
          .update(users)
          .set({ lastSignInAt: new Date() })
          .where(eq(users.id, user.id));
        return s;
      },
    );
    this.places.lookUpLater(meta.ip);
    const access = await this.tokens.signAccess(user.id, sessionId);
    return {
      accessToken: access.token,
      refreshToken,
      tokenType: 'Bearer',
      expiresIn: access.expiresIn,
      sessionId,
      user: { id: user.id, email: user.email },
    };
  }

  private async findByEmail(email: string): Promise<UserRow | undefined> {
    const [row] = await this.db
      .select()
      .from(users)
      .where(eq(users.email, email.trim().toLowerCase()))
      .limit(1);
    return row;
  }

  /** New account plus its profile row (legacy handle_new_user trigger). */
  private async createUser(email: string): Promise<UserRow> {
    const user = await this.db.transaction(async (tx) => {
      const [u] = await tx
        .insert(users)
        .values({
          email: email.trim().toLowerCase(),
          emailConfirmedAt: new Date(),
        })
        .onConflictDoNothing({ target: users.email })
        .returning();
      if (!u) {
        const [existing] = await tx
          .select()
          .from(users)
          .where(eq(users.email, email.trim().toLowerCase()))
          .limit(1);
        return { user: existing!, created: false };
      }
      await tx
        .insert(profiles)
        .values({ id: u.id, name: '' })
        .onConflictDoNothing();
      return { user: u, created: true };
    });
    if (user.created)
      this.events.emit('auth.user.created', {
        userId: user.user.id,
        email: user.user.email,
      });
    return user.user;
  }
}
