import { Injectable } from '@nestjs/common';
import { Errors } from '../../common/errors/app.exception.js';
import { InjectDb } from '../../database/database.module.js';
import type { Db, DbOrTx } from '../../database/database.types.js';
import type { AuthUser, ClubAccess } from '../access/auth-user.js';
import type { ClubRole } from '../access/permissions.js';
import { type ClubChanges, ClubsRepository } from './clubs.repository.js';
import {
  type ClubView,
  type JoinResultView,
  type MyClubView,
  type PublicInviteView,
  toClubView,
} from './clubs.views.js';
import type {
  CreateClubDto,
  JoinClubDto,
  UpdateClubDto,
} from './dto/clubs.dto.js';
import { type MemberLink, MembersService } from './members.service.js';
import { MembersRepository } from './members.repository.js';
import { ReferralCodeService } from './referral-code.service.js';

const INVITE_CODE = /^[A-Z0-9]{6,12}$/;

/**
 * Clubs: making one, joining one with its invite code, the person's club
 * list, the club's own settings, and the website's invite page (legacy
 * create_club, join_club, public_invite, clubs_guard_billing,
 * clubs_referral_code, clubs_share_people and the clubs policies).
 */
@Injectable()
export class ClubsService {
  constructor(
    @InjectDb() private readonly db: Db,
    private readonly clubs: ClubsRepository,
    private readonly memberRows: MembersRepository,
    private readonly members: MembersService,
    private readonly referralCodes: ReferralCodeService,
  ) {}

  /**
   * Makes a club with the caller as its owner (legacy create_club). A new
   * club starts on the Free plan, active, with no trial and its own invite
   * code (legacy clubs_guard_billing and clubs_referral_code).
   */
  async create(user: AuthUser, dto: CreateClubDto): Promise<ClubView> {
    const { club, owner } = await this.db.transaction(async (tx) => {
      const club = await this.clubs.insert(tx, {
        name: dto.name,
        city: dto.city ?? '',
        createdBy: user.id,
        referralCode: await this.referralCodes.generate(tx, dto.name),
      });
      const owner = await this.members.insertMember(tx, user.id, {
        clubId: club.id,
        profileId: user.id,
        name: dto.ownerName || 'Owner',
        role: 'owner',
      });
      return { club, owner: owner! };
    });
    this.members.announceLinks([{ row: owner, previousProfileId: null }]);
    return toClubView(
      club,
      { memberId: owner.id, role: 'owner' },
      user.platformRole !== null,
    );
  }

  /**
   * Joins the club with this invite code (legacy join_club). Already in the
   * club (any status): nothing changes. Otherwise a row without a sign-in
   * that has exactly this phone becomes theirs, or they are added as a
   * member on the club's fees (the plan's member limit applies).
   */
  async join(user: AuthUser, dto: JoinClubDto): Promise<JoinResultView> {
    const code = dto.code.trim().toUpperCase();
    const phone = dto.phone ?? '';
    const name = dto.name ?? '';
    const club = code
      ? await this.clubs.findByInviteCode(this.db, code)
      : undefined;
    if (!club)
      throw Errors.notFound('Invite code not found', 'INVITE_CODE_NOT_FOUND');

    const links: MemberLink[] = [];
    const result = await this.db.transaction(
      async (tx): Promise<JoinResultView> => {
        // One join at a time per club: a double tap finds the first row.
        await this.memberRows.lockNewMembers(tx, club.id);
        const mine = await this.memberRows.findByProfile(tx, club.id, user.id);
        if (mine)
          return { clubId: club.id, memberId: mine.id, result: 'member' };
        if (phone) {
          const unlinked = await this.memberRows.findUnlinkedByPhone(
            tx,
            club.id,
            phone,
          );
          if (unlinked) {
            const { row, previousProfileId } = await this.members.updateMember(
              tx,
              user.id,
              unlinked.id,
              { profileId: user.id },
            );
            links.push({ row, previousProfileId });
            return { clubId: club.id, memberId: row.id, result: 'linked' };
          }
        }
        const row = await this.members.insertMember(tx, user.id, {
          clubId: club.id,
          profileId: user.id,
          name: name || 'Member',
          phone,
          role: 'member',
          feePeriod: club.defaultFeePeriod,
          monthlyFee:
            club.defaultFeePeriod === 'weekly'
              ? club.weeklyFeePkr
              : club.monthlyFeePkr,
          admissionFee: club.admissionFeePkr,
        });
        links.push({ row: row!, previousProfileId: null });
        return { clubId: club.id, memberId: row!.id, result: 'joined' };
      },
    );
    this.members.announceLinks(links);
    return result;
  }

  /** The caller's clubs: active memberships, with the club's name and their role. */
  myClubs(user: AuthUser): Promise<MyClubView[]> {
    return this.clubs.myClubs(this.db, user.id);
  }

  async get(user: AuthUser, access: ClubAccess): Promise<ClubView> {
    const club = await this.clubs.findById(this.db, access.clubId);
    if (!club) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
    return toClubView(
      club,
      membershipOf(access),
      access.viaPlatform || user.platformRole !== null,
    );
  }

  /**
   * The club's own settings: name, city, logo and the fees new members
   * start on (legacy "owner updates club"; platform owner/support too).
   * Plan, trial, status, notes and referral fields are not accepted here
   * (legacy clubs_guard_billing): billing and the admin panel change them.
   */
  async update(
    user: AuthUser,
    access: ClubAccess,
    dto: UpdateClubDto,
  ): Promise<ClubView> {
    const set: ClubChanges = {};
    if (dto.name !== undefined) set.name = dto.name;
    if (dto.city !== undefined) set.city = dto.city;
    if (dto.logoUrl !== undefined) set.logoUrl = dto.logoUrl;
    if (dto.admissionFeePkr !== undefined)
      set.admissionFeePkr = dto.admissionFeePkr;
    if (dto.defaultFeePeriod !== undefined)
      set.defaultFeePeriod = dto.defaultFeePeriod;
    if (dto.monthlyFeePkr !== undefined) set.monthlyFeePkr = dto.monthlyFeePkr;
    if (dto.weeklyFeePkr !== undefined) set.weeklyFeePkr = dto.weeklyFeePkr;
    const club = Object.keys(set).length
      ? await this.clubs.update(this.db, access.clubId, set)
      : await this.clubs.findById(this.db, access.clubId);
    if (!club) throw Errors.notFound('Club not found', 'CLUB_NOT_FOUND');
    return toClubView(
      club,
      membershipOf(access),
      access.viaPlatform || user.platformRole !== null,
    );
  }

  /**
   * The website's invite page (legacy public_invite): which club sent the
   * code and the discount the new club gets. Nothing for a code that
   * doesn't look like one, an unknown or paused club, or while invites are
   * switched off. The logo only when it has an https address.
   */
  async publicInvite(raw: string): Promise<PublicInviteView> {
    const code = (raw ?? '').replace(/\s/g, '').toUpperCase();
    const none = () =>
      Errors.notFound('Invite code not found', 'INVITE_NOT_FOUND');
    if (!INVITE_CODE.test(code)) throw none();
    const settings = await this.clubs.referralSettings(this.db);
    if (settings && !settings.referralsOn) throw none();
    const club = await this.clubs.findByReferralCode(this.db, code);
    if (!club || club.status !== 'active') throw none();
    return {
      code: club.referralCode!,
      club: club.name,
      city: club.city,
      logo: club.logoUrl?.startsWith('https://') ? club.logoUrl : null,
      discountPct: settings?.referralDiscountPct ?? 0,
    };
  }

  /**
   * Do two clubs share a manager (same sign-in or same phone number)? For
   * billing's referral rules (legacy clubs_share_people in pro_quote and
   * admin_decide_payment).
   */
  sharePeople(a: string, b: string, db: DbOrTx = this.db): Promise<boolean> {
    return this.clubs.sharePeople(db, a, b);
  }
}

function membershipOf(
  access: ClubAccess,
): { memberId: string; role: ClubRole } | null {
  return access.memberId && access.role
    ? { memberId: access.memberId, role: access.role }
    : null;
}
