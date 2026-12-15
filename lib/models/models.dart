import '../scoring/engine.dart';
import '../tournament/schedule.dart' show MatchSchedule;

String _s(dynamic v) => v?.toString() ?? '';
int _i(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;
DateTime _d(dynamic v) =>
    v is DateTime ? v : DateTime.tryParse('$v') ?? DateTime.now();

enum Plan { free, pro }

enum Role { owner, admin, treasurer, scorer, member, supporter }

class Club {
  String id, name, city;
  Plan plan;
  DateTime? planExpiresAt, trialEndsAt, trialStartedAt;

  /// Club fees the owner sets on the Fees page. New members start with
  /// these; each member can then have their own plan and amount.
  int admissionFee;
  FeePeriod newMemberPeriod;
  int monthlyFee, weeklyFee;
  Club({
    required this.id,
    required this.name,
    this.city = '',
    this.plan = Plan.free,
    this.planExpiresAt,
    this.trialEndsAt,
    this.trialStartedAt,
    this.admissionFee = 0,
    this.newMemberPeriod = FeePeriod.monthly,
    this.monthlyFee = 1000,
    this.weeklyFee = 0,
  });

  /// Paid Pro that hasn't run out (no end date = until the admin ends it).
  bool get paidPro => plan == Plan.pro && (planExpiresAt == null || planExpiresAt!.isAfter(DateTime.now()));
  bool get inTrial => !paidPro && trialEndsAt != null && trialEndsAt!.isAfter(DateTime.now());
  bool get isPro => paidPro || inTrial;

  /// One free trial per club.
  bool get trialUsed => trialStartedAt != null || trialEndsAt != null;
  String get initials => initialsOf(name);

  /// The club amount for [p]: what a new member on that plan pays.
  int feeFor(FeePeriod p) => switch (p) {
        FeePeriod.monthly => monthlyFee,
        FeePeriod.weekly => weeklyFee,
        FeePeriod.none => 0,
      };

  /// The fee columns, as the server stores them.
  Map<String, dynamic> feesJson() => {
        'admission_fee_pkr': admissionFee,
        'default_fee_period': newMemberPeriod.name,
        'monthly_fee_pkr': monthlyFee,
        'weekly_fee_pkr': weeklyFee,
      };
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'city': city,
        'plan': plan.name,
        'plan_expires_at': planExpiresAt?.toIso8601String(),
        'trial_ends_at': trialEndsAt?.toIso8601String(),
        'trial_started_at': trialStartedAt?.toIso8601String(),
        ...feesJson(),
      };
  factory Club.fromJson(Map<String, dynamic> j) => Club(
        id: _s(j['id']),
        name: _s(j['name']),
        city: _s(j['city']),
        plan: j['plan'] == 'pro' ? Plan.pro : Plan.free,
        planExpiresAt: j['plan_expires_at'] == null ? null : _d(j['plan_expires_at']),
        trialEndsAt: j['trial_ends_at'] == null ? null : _d(j['trial_ends_at']),
        trialStartedAt: j['trial_started_at'] == null ? null : _d(j['trial_started_at']),
        admissionFee: _i(j['admission_fee_pkr']),
        newMemberPeriod: j['default_fee_period'] == 'weekly' ? FeePeriod.weekly : FeePeriod.monthly,
        monthlyFee: j.containsKey('monthly_fee_pkr') ? _i(j['monthly_fee_pkr']) : 1000,
        weeklyFee: _i(j['weekly_fee_pkr']),
      );
}

/// What a plan allows, from the plans table (edited in the admin panel).
/// Null limits are unlimited.
class PlanLimits {
  final String id;
  final int priceMonth, priceYear, trialDays;

  /// Days Pro keeps working after it ends (set in the admin panel).
  final int graceDays;
  final int? maxMembers, maxMatchesMonth, maxActiveTournaments, maxTournamentTeams;
  final bool exports, fundGoals, autoReminders, liveStream, playerStats, brackets;
  const PlanLimits({
    required this.id,
    this.priceMonth = 0,
    this.priceYear = 0,
    this.trialDays = 7,
    this.graceDays = 3,
    this.maxMembers,
    this.maxMatchesMonth,
    this.maxActiveTournaments,
    this.maxTournamentTeams,
    this.exports = false,
    this.fundGoals = false,
    this.autoReminders = false,
    this.liveStream = false,
    this.playerStats = false,
    this.brackets = false,
  });

  static const free = PlanLimits(
      id: 'free', maxMembers: 25, maxMatchesMonth: 4, maxActiveTournaments: 1, maxTournamentTeams: 8);
  static const pro = PlanLimits(
      id: 'pro',
      priceMonth: 999,
      priceYear: 9999,
      exports: true,
      fundGoals: true,
      autoReminders: true,
      liveStream: true,
      playerStats: true,
      brackets: true);

  /// A feature switch by its column name (live_stream, exports, ...).
  bool has(String feature) => switch (feature) {
        'exports' => exports,
        'fund_goals' => fundGoals,
        'auto_reminders' => autoReminders,
        'live_stream' => liveStream,
        'player_stats' => playerStats,
        'brackets' => brackets,
        _ => false,
      };

  static int? _n(dynamic v) => v == null ? null : _i(v);
  factory PlanLimits.fromJson(Map<String, dynamic> j) => PlanLimits(
        id: _s(j['id']),
        priceMonth: _i(j['price_month_pkr']),
        priceYear: _i(j['price_year_pkr']),
        trialDays: j['trial_days'] == null ? 7 : _i(j['trial_days']),
        graceDays: j['grace_days'] == null ? 3 : _i(j['grace_days']),
        maxMembers: _n(j['max_members']),
        maxMatchesMonth: _n(j['max_matches_month']),
        maxActiveTournaments: _n(j['max_active_tournaments']),
        maxTournamentTeams: _n(j['max_tournament_teams']),
        exports: j['exports'] == true,
        fundGoals: j['fund_goals'] == true,
        autoReminders: j['auto_reminders'] == true,
        liveStream: j['live_stream'] == true,
        playerStats: j['player_stats'] == true,
        brackets: j['brackets'] == true,
      );
  Map<String, dynamic> toJson() => {
        'id': id,
        'price_month_pkr': priceMonth,
        'price_year_pkr': priceYear,
        'trial_days': trialDays,
        'grace_days': graceDays,
        'max_members': maxMembers,
        'max_matches_month': maxMatchesMonth,
        'max_active_tournaments': maxActiveTournaments,
        'max_tournament_teams': maxTournamentTeams,
        'exports': exports,
        'fund_goals': fundGoals,
        'auto_reminders': autoReminders,
        'live_stream': liveStream,
        'player_stats': playerStats,
        'brackets': brackets,
      };
}

/// An account the club can pay into (admin panel › Settings › Payments).
class PayMethod {
  final String kind, title, accountName, accountNumber;
  const PayMethod({required this.kind, required this.title, this.accountName = '', this.accountNumber = ''});
  factory PayMethod.fromJson(Map<String, dynamic> j) => PayMethod(
        kind: _s(j['kind']),
        title: _s(j['title']),
        accountName: _s(j['account_name']),
        accountNumber: _s(j['account_number']),
      );
  Map<String, dynamic> toJson() =>
      {'kind': kind, 'title': title, 'account_name': accountName, 'account_number': accountNumber};
}

class PayInfo {
  final List<PayMethod> methods;
  final String note, whatsapp;
  const PayInfo({this.methods = const [], this.note = '', this.whatsapp = ''});
  factory PayInfo.fromJson(Map<String, dynamic> j) => PayInfo(
        methods: [
          for (final m in (j['pay_methods'] as List? ?? const []))
            if (m is Map) PayMethod.fromJson(Map<String, dynamic>.from(m))
        ],
        note: _s(j['pay_note']),
        whatsapp: _s(j['pay_whatsapp']),
      );
  Map<String, dynamic> toJson() =>
      {'pay_methods': [for (final m in methods) m.toJson()], 'pay_note': note, 'pay_whatsapp': whatsapp};
}

/// A payment the club sent for the admin to check.
class PaymentRequest {
  final String id, period, status, method, payerName, rejectReason, code;
  final int amount, listPrice, discount;
  final DateTime createdAt;
  final DateTime? proUntil;
  const PaymentRequest({
    required this.id,
    required this.period,
    required this.status,
    required this.amount,
    required this.createdAt,
    this.method = '',
    this.payerName = '',
    this.rejectReason = '',
    this.proUntil,
    this.code = '',
    int? listPrice,
    this.discount = 0,
  }) : listPrice = listPrice ?? amount;
  bool get pending => status == 'pending';
  bool get approved => status == 'approved';
  bool get rejected => status == 'rejected';
  factory PaymentRequest.fromJson(Map<String, dynamic> j) => PaymentRequest(
        id: _s(j['id']),
        period: _s(j['period']),
        status: _s(j['status']),
        amount: _i(j['amount_pkr']),
        method: _s(j['method']),
        payerName: _s(j['payer_name']),
        rejectReason: _s(j['reject_reason']),
        createdAt: _d(j['created_at']),
        proUntil: j['pro_until'] == null ? null : _d(j['pro_until']),
        code: _s(j['code']),
        listPrice: j['list_price_pkr'] == null ? null : _i(j['list_price_pkr']),
        discount: _i(j['discount_pkr']),
      );
}

/// Why a promo or invite code can't be used, in words for the club.
class CodeError implements Exception {
  final String message;
  const CodeError(this.message);
  @override
  String toString() => message;
}

/// The price of Pro for one plan and code, as the server works it out.
/// [kind] is none, promo or referral; a promo of [promoKind] days gives
/// [days] of Pro with nothing to pay.
class ProQuote {
  final String period, code, kind, promoKind, label;

  /// Why the server picked another code than the one typed (an invited
  /// club's invite discount was bigger), or ''.
  final String note;
  final int list, discount, amount, days;
  const ProQuote({
    required this.period,
    required this.list,
    this.discount = 0,
    int? amount,
    this.code = '',
    this.kind = 'none',
    this.promoKind = '',
    this.days = 0,
    this.label = '',
    this.note = '',
  }) : amount = amount ?? list - discount;
  bool get freeDays => promoKind == 'days';
  bool get hasDiscount => discount > 0 && !freeDays;
  factory ProQuote.fromJson(Map<String, dynamic> j) => ProQuote(
        period: _s(j['period']),
        list: _i(j['list']),
        discount: _i(j['discount']),
        amount: _i(j['amount']),
        code: _s(j['code']),
        kind: _s(j['kind']).isEmpty ? 'none' : _s(j['kind']),
        promoKind: _s(j['promo_kind']),
        days: _i(j['days']),
        label: _s(j['label']),
        note: _s(j['note']),
      );
}

/// One line of the club's plan history that isn't a payment: the trial,
/// free days from a code, a referral reward, or a change by the admin.
class BillingEvent {
  final String kind, note;
  final int amount;
  final DateTime at;
  const BillingEvent({required this.kind, required this.at, this.note = '', this.amount = 0});
  factory BillingEvent.fromJson(Map<String, dynamic> j) =>
      BillingEvent(kind: _s(j['kind']), note: _s(j['note']), amount: _i(j['amount_pkr']), at: _d(j['at']));
}

/// A club invited with this club's code.
class InvitedClub {
  final String name;
  final DateTime at;
  final bool paid;
  final int days;
  const InvitedClub({required this.name, required this.at, this.paid = false, this.days = 0});
}

/// The club's invite code and what it earned.
class ReferralInfo {
  final String code;
  final bool on;
  final int rewardDays, discountPct, daysEarned;
  final List<InvitedClub> invited;

  /// The club that invited this one ('' if none).
  final String invitedBy;

  /// The invite discount is waiting for this club's first payment.
  final bool inviteDiscount;

  /// No invite saved and no payment yet: an invite code can still be added.
  final bool canAddInvite;

  /// Rewards this club can still earn this year (null: server didn't say).
  final int? rewardsLeft;
  const ReferralInfo({
    this.code = '',
    this.on = true,
    this.rewardDays = 30,
    this.discountPct = 10,
    this.daysEarned = 0,
    this.invited = const [],
    this.invitedBy = '',
    this.inviteDiscount = false,
    this.canAddInvite = false,
    this.rewardsLeft,
  });
  factory ReferralInfo.fromJson(Map<String, dynamic> j) => ReferralInfo(
        code: _s(j['code']),
        on: j['on'] != false,
        rewardDays: _i(j['reward_days']),
        discountPct: _i(j['discount_pct']),
        daysEarned: _i(j['days_earned']),
        invitedBy: _s(j['invited_by']),
        inviteDiscount: j['invite_discount'] == true,
        canAddInvite: j['can_add_invite'] == true,
        rewardsLeft: j['rewards_left'] == null ? null : _i(j['rewards_left']),
        invited: [
          for (final x in (j['invited'] as List? ?? const []))
            if (x is Map)
              InvitedClub(name: _s(x['name']), at: _d(x['at']), paid: x['paid'] == true, days: _i(x['days'])),
        ],
      );
}

/// What a code typed at sign-up is: an invite from another club
/// ([kind] referral), a promo code for checkout (promo), a code to join a
/// club (join). [club] names the club for referral and join.
class SignupCode {
  final String kind, code, club;
  final int discountPct;
  const SignupCode({required this.kind, required this.code, this.club = '', this.discountPct = 0});
  bool get referral => kind == 'referral';
  bool get promo => kind == 'promo';
  bool get join => kind == 'join';
  factory SignupCode.fromJson(Map<String, dynamic> j) => SignupCode(
        kind: _s(j['kind']),
        code: _s(j['code']),
        club: _s(j['club']),
        discountPct: _i(j['discount_pct']),
      );
}

/// The format name for a number of overs: 10 is T10, 20 is T20, 50 is
/// ODI 50, anything else is Custom.
String formatForOvers(int overs) => switch (overs) { 10 => 'T10', 20 => 'T20', 50 => 'ODI 50', _ => 'Custom' };

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  if (parts.length == 1) {
    return parts.first.substring(0, parts.first.length.clamp(1, 2)).toUpperCase();
  }
  return (parts.first[0] + parts.elementAt(1)[0]).toUpperCase();
}

/// How often a member pays the club. [none]: no regular fee.
enum FeePeriod { monthly, weekly, none }

/// One step in a member's fee timeline: from [from] on, they pay [amount]
/// every [period]. The first plan's [from] is null: it starts on the day
/// their fees begin (admission paid, or the day they joined when there is no
/// admission fee).
class FeePlan {
  FeePeriod period;
  int amount;
  DateTime? from;

  /// When the owner made this change.
  DateTime? setOn;
  FeePlan(this.period, this.amount, {this.from, this.setOn});

  /// Pays something: a monthly or weekly plan with an amount.
  bool get paying => period != FeePeriod.none && amount > 0;

  Map<String, dynamic> toJson() => {
        'period': period.name,
        'amount': amount,
        if (from != null) 'from': _day(from!),
        if (setOn != null) 'set_on': _day(setOn!),
      };
  factory FeePlan.fromJson(Map<String, dynamic> j) => FeePlan(
        FeePeriod.values.asNameMap()[j['period']] ?? FeePeriod.monthly,
        _i(j['amount']),
        from: j['from'] == null ? null : _d(j['from']),
        setOn: j['set_on'] == null ? null : _d(j['set_on']),
      );
}

String _day(DateTime d) => d.toIso8601String().substring(0, 10);

class Member {
  String id, name, phone;
  Role role;
  bool active;
  DateTime joinedOn;

  /// Fee timeline, oldest first. Never empty.
  List<FeePlan> plans;

  /// Paid once when joining; 0 means no admission fee.
  int admissionFee;
  bool admissionWaived;
  Member({
    required this.id,
    required this.name,
    this.phone = '',
    this.role = Role.member,
    int monthlyFee = 1000,
    List<FeePlan>? plans,
    this.admissionFee = 0,
    this.admissionWaived = false,
    this.active = true,
    DateTime? joinedOn,
  })  : plans = plans == null || plans.isEmpty
            ? [FeePlan(monthlyFee > 0 ? FeePeriod.monthly : FeePeriod.none, monthlyFee)]
            : plans,
        joinedOn = joinedOn ?? DateTime(2026, 1, 1);
  String get initials => initialsOf(name);

  /// Columns added by the member_fees migration.
  static const feeColumns = {'fee_period', 'fee_plans', 'admission_fee', 'admission_waived'};

  /// The newest plan, which may start later (a change the owner scheduled).
  FeePlan get latestPlan => plans.last;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'role': role.name,
        // fee_period and monthly_fee mirror the newest plan, for older
        // versions of the app; fee_plans is the whole timeline.
        'fee_period': latestPlan.period.name,
        'monthly_fee': latestPlan.period == FeePeriod.none ? 0 : latestPlan.amount,
        'fee_plans': [for (final p in plans) p.toJson()],
        'admission_fee': admissionFee,
        'admission_waived': admissionWaived,
        'status': active ? 'active' : 'inactive',
        'joined_on': _day(joinedOn),
      };
  factory Member.fromJson(Map<String, dynamic> j) {
    final amount = _i(j['monthly_fee'] ?? 1000);
    final saved = j['fee_plans'];
    final period = FeePeriod.values.asNameMap()[j['fee_period']] ??
        (amount > 0 ? FeePeriod.monthly : FeePeriod.none);
    return Member(
      id: _s(j['id']),
      name: _s(j['name']),
      phone: _s(j['phone']),
      role: Role.values.asNameMap()[j['role']] ?? Role.member,
      plans: saved is List && saved.isNotEmpty
          ? [for (final p in saved) FeePlan.fromJson(Map<String, dynamic>.from(p as Map))]
          : [FeePlan(period, amount)],
      admissionFee: _i(j['admission_fee']),
      admissionWaived: j['admission_waived'] == true,
      active: j['status'] != 'inactive',
      joinedOn: _d(j['joined_on']),
    );
  }
}

enum Direction { inflow, outflow }

enum PartyType { member, donor, sponsor, vendor, team, other }

const incomeCategories = [
  'Monthly fee',
  'Weekly fee',
  'Admission fee',
  'Match fee',
  'Donation',
  'Sponsorship',
  'Entry fee',
  'Other income',
];
const expenseCategories = [
  'Ground rent',
  'Balls and equipment',
  'Kits',
  'Ground improvement',
  'Travel',
  'Food',
  'Tournament fees',
  'Other',
];
const paymentMethods = ['Cash', 'JazzCash', 'Easypaisa', 'Bank'];

class MoneyEntry {
  String id;
  Direction direction;
  int amount; // whole PKR
  PartyType partyType;
  String? memberId;
  String partyName;
  String category;
  String method;
  String note;
  DateTime date;
  String? fundGoalId;
  bool voided;
  String? voidReason;
  MoneyEntry({
    required this.id,
    required this.direction,
    required this.amount,
    required this.partyType,
    this.memberId,
    required this.partyName,
    required this.category,
    this.method = 'Cash',
    this.note = '',
    required this.date,
    this.fundGoalId,
    this.voided = false,
    this.voidReason,
  });
  bool get isIn => direction == Direction.inflow;
  int get signed => voided ? 0 : (isIn ? amount : -amount);
  Map<String, dynamic> toJson() => {
        'id': id,
        'direction': isIn ? 'in' : 'out',
        'amount_pkr': amount,
        'party_type': partyType.name,
        'member_id': memberId,
        'party_name': partyName,
        'category': category,
        'method': method,
        'note': note,
        'date': date.toIso8601String().substring(0, 10),
        'fund_goal_id': fundGoalId,
        'status': voided ? 'void' : 'active',
        'void_reason': voidReason,
      };
  factory MoneyEntry.fromJson(Map<String, dynamic> j) => MoneyEntry(
        id: _s(j['id']),
        direction: j['direction'] == 'out' ? Direction.outflow : Direction.inflow,
        amount: _i(j['amount_pkr']),
        partyType: PartyType.values.asNameMap()[j['party_type']] ?? PartyType.other,
        memberId: j['member_id'] as String?,
        partyName: _s(j['party_name']),
        category: _s(j['category']),
        method: _s(j['method']).isEmpty ? 'Cash' : _s(j['method']),
        note: _s(j['note']),
        date: _d(j['date']),
        fundGoalId: j['fund_goal_id'] as String?,
        voided: j['status'] == 'void',
        voidReason: j['void_reason'] as String?,
      );
}

class FundGoal {
  String id, title;
  int target;
  DateTime? deadline;
  FundGoal({required this.id, required this.title, required this.target, this.deadline});
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'target_pkr': target,
        'deadline': deadline?.toIso8601String().substring(0, 10),
      };
  factory FundGoal.fromJson(Map<String, dynamic> j) => FundGoal(
        id: _s(j['id']),
        title: _s(j['title']),
        target: _i(j['target_pkr']),
        deadline: j['deadline'] == null ? null : _d(j['deadline']),
      );
}

/// A player in one match's XI. [id] is the club player id when the player is
/// saved to a squad. A substitute fielder ([sub]) can field but not bat or bowl.
class Player {
  final String id;
  String name;
  final String? memberId;
  final bool sub;

  /// Bats left-handed: shot directions are named for a left-hander (the
  /// field is the mirror image). Null when the scorer never said.
  bool? leftHanded;
  Player(this.id, this.name, {this.memberId, this.sub = false, this.leftHanded});
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'member_id': memberId,
        if (sub) 'sub': true,
        if (leftHanded != null) 'lh': leftHanded,
      };
  factory Player.fromJson(Map<String, dynamic> j) => Player(_s(j['id']), _s(j['name']),
      memberId: j['member_id'] as String?, sub: j['sub'] as bool? ?? false, leftHanded: j['lh'] as bool?);
}

/// A side the club plays as or against. Opponent teams can exist with no players.
/// Badge colours handed out to new teams in turn.
const teamColors = [0xFF0F5C46, 0xFF1F5FD1, 0xFFC2570C, 0xFF5B3FA6, 0xFFB3261E, 0xFF0B3D2E, 0xFF6B4E16, 0xFF0E7490];

class Team {
  String id, name, shortName;
  int color;
  bool isOwn;
  DateTime createdAt;
  Team({
    required this.id,
    required this.name,
    String? shortName,
    this.color = 0xFF0F5C46,
    this.isOwn = false,
    DateTime? createdAt,
  })  : shortName = shortName ?? shortNameOf(name),
        createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'short_name': shortName,
        'color': color,
        'is_own': isOwn,
        'created_at': createdAt.toIso8601String(),
      };
  factory Team.fromJson(Map<String, dynamic> j) => Team(
        id: _s(j['id']),
        name: _s(j['name']),
        shortName: _s(j['short_name']),
        color: _i(j['color'] ?? 0xFF0F5C46),
        isOwn: j['is_own'] as bool? ?? false,
        createdAt: _d(j['created_at']),
      );
}

/// "Eagles Gulberg" -> "EG", "Lions" -> "LIO".
String shortNameOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '';
  if (parts.length == 1) {
    final w = parts.first;
    return w.substring(0, w.length.clamp(1, 3)).toUpperCase();
  }
  return parts.take(4).map((p) => p[0]).join().toUpperCase();
}

enum PlayerRole { none, batter, bowler, allrounder, keeper }

extension PlayerRoleX on PlayerRole {
  String get db => this == PlayerRole.none ? '' : name;
  static PlayerRole parse(dynamic v) => PlayerRole.values.asNameMap()['$v'] ?? PlayerRole.none;
}

/// A player saved to a team squad. Only a name is required; a player without a
/// member link is a guest.
class ClubPlayer {
  String id, teamId, name;
  PlayerRole role;
  String? memberId, phone;
  bool active;
  String? mergedInto;
  DateTime? mergedAt;
  String? addedInMatch;
  DateTime createdAt;
  ClubPlayer({
    required this.id,
    required this.teamId,
    required this.name,
    this.role = PlayerRole.none,
    this.memberId,
    this.phone,
    this.active = true,
    this.mergedInto,
    this.mergedAt,
    this.addedInMatch,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isGuest => memberId == null;
  bool get isMerged => mergedInto != null;
  String get initials => initialsOf(name);

  Map<String, dynamic> toJson() => {
        'id': id,
        'team_id': teamId,
        'name': name,
        'role': role.db,
        'member_id': memberId,
        'phone': phone,
        'status': isMerged ? 'merged' : (active ? 'active' : 'inactive'),
        'merged_into': mergedInto,
        'merged_at': mergedAt?.toIso8601String(),
        'added_in_match': addedInMatch,
        'created_at': createdAt.toIso8601String(),
      };
  factory ClubPlayer.fromJson(Map<String, dynamic> j) => ClubPlayer(
        id: _s(j['id']),
        teamId: _s(j['team_id']),
        name: _s(j['name']),
        role: PlayerRoleX.parse(j['role']),
        memberId: j['member_id'] as String?,
        phone: j['phone'] as String?,
        active: j['status'] != 'inactive',
        mergedInto: j['merged_into'] as String?,
        mergedAt: j['merged_at'] == null ? null : _d(j['merged_at']),
        addedInMatch: j['added_in_match'] as String?,
        createdAt: _d(j['created_at']),
      );
}

/// Names that probably belong to the same person: equal ignoring case and
/// spaces, or one is the first word of the other ("Ali" and "Ali Khan").
bool namesLookSame(String a, String b) {
  String n(String x) => x.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff ]'), '').trim();
  final x = n(a), y = n(b);
  if (x.isEmpty || y.isEmpty) return false;
  if (x.replaceAll(' ', '') == y.replaceAll(' ', '')) return true;
  final xs = x.split(RegExp(r'\s+')), ys = y.split(RegExp(r'\s+'));
  return (xs.length == 1 && ys.first == xs.first) || (ys.length == 1 && xs.first == ys.first);
}

/// One parsed line of a pasted squad list.
class PastedPlayer {
  final String name;
  final bool captain, keeper;
  const PastedPlayer(this.name, {this.captain = false, this.keeper = false});
}

/// Parses a list pasted from WhatsApp: one name per line, numbering removed,
/// "(c)" marks the captain and "wk" the keeper. Repeated names are kept once.
({List<PastedPlayer> players, List<String> repeats}) parsePlayerList(String text) {
  final out = <PastedPlayer>[];
  final repeats = <String>[];
  for (var line in text.split(RegExp(r'[\n,]'))) {
    line = line.trim();
    if (line.isEmpty) continue;
    line = line.replaceFirst(RegExp(r'^\s*\d+\s*[.)\-:]*\s*'), '');
    line = line.replaceFirst(RegExp(r'^[\-\*•]+\s*'), '');
    var captain = false, keeper = false;
    if (RegExp(r'\((c|capt|captain)\)|\bcapt(ain)?\b|\s\(?c\)?$', caseSensitive: false).hasMatch(line)) {
      captain = true;
    }
    if (RegExp(r'\(?\b(wk|keeper|w/k)\b\)?', caseSensitive: false).hasMatch(line)) keeper = true;
    line = line
        .replaceAll(RegExp(r'\((c|capt|captain|wk|w/k|keeper)\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\b(capt(ain)?|wk|w/k|keeper)\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s\(?c\)?$', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\u{1F300}-\u{1FAFF}\u2600-\u27BF]', unicode: true), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (line.isEmpty) continue;
    final i = out.indexWhere((p) => p.name.toLowerCase() == line.toLowerCase());
    if (i >= 0) {
      repeats.add(line);
      if (captain || keeper) {
        out[i] = PastedPlayer(out[i].name, captain: out[i].captain || captain, keeper: out[i].keeper || keeper);
      }
      continue;
    }
    out.add(PastedPlayer(line, captain: captain, keeper: keeper));
  }
  return (players: out, repeats: repeats);
}

enum MatchStatus { upcoming, live, completed }

class MatchRecord {
  String id;
  String teamA, teamB;
  String format; // T10, T20, ODI, Custom
  int overs, ballsPerOver;
  String ballType; // tape, hard
  String ground;
  DateTime startsAt;
  MatchStatus status;
  List<Player> squadA, squadB;
  String? tossWinner; // 'A' | 'B'
  String? tossDecision; // 'bat' | 'bowl'
  String? battingFirst; // 'A' | 'B'
  bool freeHit, lastManBats;
  List<List<ScoreEvent>> innings; // up to 2
  String result;
  String? tournamentId, fixtureId;
  bool isPublic;
  bool scoredByUs;
  Map<String, String> availability; // memberId -> yes/no/maybe
  String kind; // match, practice
  String? teamAId, teamBId; // saved teams
  String? captainA, keeperA, captainB, keeperB; // player ids
  /// Awards: 'pom', 'best_batter', 'best_bowler', 'best_catch' or a custom
  /// title, each mapped to a player id.
  Map<String, String> awards;
  /// Planned XI size when not every player is named yet (players can be
  /// added when they arrive). Null means the named squad is the XI.
  int? xiSizeA, xiSizeB;
  /// Ready-made public scorecard for the shared web page (see lib/public).
  Map<String, dynamic>? publicCard;
  /// Sections hidden on the public page: 'commentary', 'squads'.
  List<String> publicHide;
  /// Score typed in after a match played without ball-by-ball scoring
  /// ("enter result only"): a_runs, a_wkts, a_balls, b_runs, b_wkts,
  /// b_balls, winner ('A', 'B', 'tie', 'nr'). Null for scored matches.
  Map<String, dynamic>? manualScore;
  /// Optional match-day details: umpires, scorer, notes, reporting time.
  Map<String, String> details;
  /// Fans' comments from the match's Facebook live that the commentary
  /// shows between the balls (picked on the scorer's phone).
  List<FanNote> fanNotes;

  MatchRecord({
    required this.id,
    required this.teamA,
    required this.teamB,
    this.format = 'T20',
    this.overs = 20,
    this.ballsPerOver = 6,
    this.ballType = 'tape',
    this.ground = '',
    required this.startsAt,
    this.status = MatchStatus.upcoming,
    List<Player>? squadA,
    List<Player>? squadB,
    this.tossWinner,
    this.tossDecision,
    this.battingFirst,
    this.freeHit = true,
    this.lastManBats = false,
    List<List<ScoreEvent>>? innings,
    this.result = '',
    this.tournamentId,
    this.fixtureId,
    this.isPublic = true,
    this.scoredByUs = true,
    Map<String, String>? availability,
    this.kind = 'match',
    this.teamAId,
    this.teamBId,
    this.captainA,
    this.keeperA,
    this.captainB,
    this.keeperB,
    Map<String, String>? awards,
    this.xiSizeA,
    this.xiSizeB,
    this.publicCard,
    List<String>? publicHide,
    this.manualScore,
    Map<String, String>? details,
    List<FanNote>? fanNotes,
  })  : awards = awards ?? {},
        details = details ?? {},
        fanNotes = fanNotes ?? [],
        publicHide = publicHide ?? [],
        squadA = squadA ?? [],
        squadB = squadB ?? [],
        innings = innings ?? [],
        availability = availability ?? {};

  String team(String side) => side == 'A' ? teamA : teamB;
  String other(String side) => side == 'A' ? 'B' : 'A';
  List<Player> squad(String side) => side == 'A' ? squadA : squadB;
  String? teamId(String side) => side == 'A' ? teamAId : teamBId;
  String? captain(String side) => side == 'A' ? captainA : captainB;
  String? keeper(String side) => side == 'A' ? keeperA : keeperB;

  /// Players in the XI for the all-out rule: the planned size or the named players.
  int xiSize(String side) {
    final named = eleven(side).length;
    final planned = side == 'A' ? xiSizeA : xiSizeB;
    final n = planned == null ? named : (named > planned ? named : planned);
    return n < 2 ? 11 : n;
  }

  /// Players who can bat and bowl (substitute fielders excluded).
  List<Player> eleven(String side) => squad(side).where((p) => !p.sub).toList();

  /// Side ('A' or 'B') a player is listed in, or null.
  String? sideOf(String playerId) {
    if (squadA.any((p) => p.id == playerId)) return 'A';
    if (squadB.any((p) => p.id == playerId)) return 'B';
    return null;
  }

  Player? player(String id) {
    for (final p in [...squadA, ...squadB]) {
      if (p.id == id) return p;
    }
    return null;
  }

  // ------------------------------------------------------------ super over
  // A tied match can be decided by a Super Over (ICC playing conditions):
  // innings 0 and 1 are the match, 2 and 3 the first Super Over, 4 and 5 the
  // next one if that is tied too, and so on. One over a side, two wickets end
  // it, and the side that batted second bats first.

  /// True for an innings of a Super Over.
  static bool isSuperOver(int n) => n >= 2;

  /// The Super Over an innings belongs to, from 1; 0 for the match itself.
  static int superOverOf(int n) => n < 2 ? 0 : n ~/ 2;

  /// Super Overs started so far.
  int get superOvers => innings.length <= 2 ? 0 : (innings.length - 1) ~/ 2;

  /// The innings of the match itself, without any Super Over.
  int get mainInnings => innings.length < 2 ? innings.length : 2;

  /// Winner of a pair of innings (the match, or one Super Over): 'A', 'B',
  /// 'tie', or null while the second is still going.
  String? _pairWinner(int first) {
    if (innings.length < first + 2) return null;
    final a = inningsAt(first), b = inningsAt(first + 1);
    if (!b.isComplete) return null;
    if (b.score > a.score) return battingSide(first + 1);
    if (b.score < a.score) return battingSide(first);
    return 'tie';
  }

  /// True when the match itself ended level, so a Super Over can decide it.
  bool get scoresLevel => _pairWinner(0) == 'tie';

  /// Players who can't bat in Super Over [k]: anyone dismissed in an
  /// earlier one.
  Set<String> superOverBarredBatters(int k) => {
        for (var n = 2; n < 2 * k && n < innings.length; n++)
          for (final c in inningsAt(n).batters.values)
            if (c.isOut) c.id,
      };

  /// Players who can't bowl in Super Over [k]: anyone who bowled in the one
  /// before it.
  Set<String> superOverBarredBowlers(int k) => k < 2
      ? const {}
      : {
          for (var n = 2 * (k - 1); n < 2 * k && n < innings.length; n++) ...inningsAt(n).bowlers.keys,
        };

  /// 'A', 'B', 'tie' or null when the match has no result yet. A tie
  /// decided by a Super Over goes to the side that won it.
  String? get winnerSide {
    final main = _pairWinner(0);
    if (main != 'tie' || innings.length <= 2) return main;
    // The last Super Over decides; an unfinished one is no result yet.
    final last = 2 * superOvers;
    return _pairWinner(last);
  }

  /// Side batting in innings [n] (0-based). In a Super Over the side that
  /// batted second bats first, and in the next one the side that batted
  /// second in the last.
  String battingSide(int n) {
    final first = battingFirst ?? 'A';
    return (n ~/ 2 + n % 2).isEven ? first : other(first);
  }

  String playerName(String id) {
    for (final p in [...squadA, ...squadB]) {
      if (p.id == id) return p.name;
    }
    return id;
  }

  Player? playerById(String id) {
    for (final p in [...squadA, ...squadB]) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Whether [id] bats left-handed: what the scorer said in this match,
  /// else in the latest of [others] where they said, else right-handed.
  bool leftHanded(String id, [Iterable<MatchRecord> others = const []]) {
    final here = playerById(id)?.leftHanded;
    if (here != null) return here;
    MatchRecord? best;
    bool? hand;
    for (final o in others) {
      if (o.id == this.id) continue;
      final h = o.playerById(id)?.leftHanded;
      if (h != null && (best == null || o.startsAt.isAfter(best.startsAt))) {
        best = o;
        hand = h;
      }
    }
    return hand ?? false;
  }

  InningsRules rulesFor(int n) {
    int? target;
    if (n.isOdd && innings.length >= n) {
      target = Innings(rulesFor(n - 1), List.of(innings[n - 1])).score + 1;
    }
    if (isSuperOver(n)) {
      // One over, and two wickets end it (three batters).
      return InningsRules(
        overs: 1,
        ballsPerOver: ballsPerOver,
        players: 3,
        freeHit: freeHit,
        lastManBats: false,
        target: target,
      );
    }
    final side = battingSide(n);
    return InningsRules(
      overs: overs,
      ballsPerOver: ballsPerOver,
      players: xiSize(side),
      freeHit: freeHit,
      lastManBats: lastManBats,
      target: target,
    );
  }

  Innings inningsAt(int n) =>
      Innings(rulesFor(n), n < innings.length ? innings[n] : []);

  String get yourSideSummary {
    if (innings.isEmpty) return '';
    final i = inningsAt(innings.length - 1);
    return '${i.score}/${i.wickets} (${i.oversText})';
  }

  /// Result text such as "Lions won by 34 runs" or "by 5 wickets (8 balls left)".
  String computeResult() {
    if (innings.length < 2) return '';
    final a = inningsAt(0), b = inningsAt(1);
    if (!b.isComplete) return '';
    final first = team(battingSide(0)), second = team(battingSide(1));
    if (b.score > a.score) {
      final wl = b.wicketLimit - b.wickets;
      final left = b.ballsLeft;
      return '$second won by $wl wicket${wl == 1 ? '' : 's'}'
          '${left != null && left > 0 ? ' ($left balls left)' : ''}';
    }
    if (b.score < a.score) {
      final d = a.score - b.score;
      return '$first won by $d run${d == 1 ? '' : 's'}';
    }
    if (superOvers > 0) {
      final w = winnerSide;
      if (w == null) return '';
      final k = superOvers;
      if (w == 'tie') return 'Match tied (${k == 1 ? 'Super Over' : '${_nth(k)} Super Over'} tied)';
      return 'Match tied (${team(w)} won the ${k == 1 ? '' : '${_nth(k)} '}Super Over)';
    }
    return 'Match tied';
  }

  static String _nth(int k) => '$k${k % 100 >= 11 && k % 100 <= 13 ? 'th' : switch (k % 10) {
        1 => 'st',
        2 => 'nd',
        3 => 'rd',
        _ => 'th',
      }}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'team_a': teamA,
        'team_b': teamB,
        'format': format,
        'overs': overs,
        'balls_per_over': ballsPerOver,
        'ball_type': ballType,
        'venue': ground,
        'starts_at': startsAt.toIso8601String(),
        'status': status.name,
        'squad_a': squadA.map((p) => p.toJson()).toList(),
        'squad_b': squadB.map((p) => p.toJson()).toList(),
        'toss_winner': tossWinner,
        'toss_decision': tossDecision,
        'batting_first': battingFirst,
        'free_hit': freeHit,
        'last_man_bats': lastManBats,
        'innings': innings
            .map((evs) => evs.map((e) => e.toJson()).toList())
            .toList(),
        'result': result,
        'tournament_id': tournamentId,
        'fixture_id': fixtureId,
        'is_public': isPublic,
        'scored_by_us': scoredByUs,
        'availability': availability,
        'kind': kind,
        'team_a_id': teamAId,
        'team_b_id': teamBId,
        'captain_a': captainA,
        'keeper_a': keeperA,
        'captain_b': captainB,
        'keeper_b': keeperB,
        'awards': awards,
        'xi_size_a': xiSizeA,
        'xi_size_b': xiSizeB,
        'public_card': publicCard,
        'public_hide': publicHide,
        'manual_score': manualScore,
        'details': details,
        'fan_notes': fanNotes.isEmpty ? null : [for (final f in fanNotes) f.toJson()],
      };

  /// True for a match whose result was typed in, not scored ball by ball.
  bool get isManual => manualScore != null;

  /// "142/6 (20)" for one side of a typed-in result.
  String manualLine(String side) {
    final ms = manualScore;
    if (ms == null) return '';
    final k = side == 'A' ? 'a' : 'b';
    final r = (ms['${k}_runs'] as num?)?.toInt() ?? 0, w = (ms['${k}_wkts'] as num?)?.toInt() ?? 0;
    final b = (ms['${k}_balls'] as num?)?.toInt() ?? 0;
    final bpo = ballsPerOver <= 0 ? 6 : ballsPerOver;
    final ov = '${b ~/ bpo}${b % bpo == 0 ? '' : '.${b % bpo}'}';
    return b == 0 ? '$r/$w' : '$r/$w ($ov)';
  }

  factory MatchRecord.fromJson(Map<String, dynamic> j) => MatchRecord(
        id: _s(j['id']),
        teamA: _s(j['team_a']),
        teamB: _s(j['team_b']),
        format: _s(j['format']),
        overs: _i(j['overs']),
        ballsPerOver: _i(j['balls_per_over'] ?? 6),
        ballType: _s(j['ball_type'] ?? 'tape'),
        ground: _s(j['venue']),
        startsAt: _d(j['starts_at']),
        status: MatchStatus.values.asNameMap()[j['status']] ?? MatchStatus.upcoming,
        squadA: ((j['squad_a'] as List?) ?? [])
            .map((e) => Player.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        squadB: ((j['squad_b'] as List?) ?? [])
            .map((e) => Player.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        tossWinner: j['toss_winner'] as String?,
        tossDecision: j['toss_decision'] as String?,
        battingFirst: j['batting_first'] as String?,
        freeHit: j['free_hit'] as bool? ?? true,
        lastManBats: j['last_man_bats'] as bool? ?? false,
        innings: ((j['innings'] as List?) ?? [])
            .map((inn) => (inn as List)
                .map((e) => ScoreEvent.fromJson(Map<String, dynamic>.from(e)))
                .toList())
            .toList(),
        result: _s(j['result']),
        tournamentId: j['tournament_id'] as String?,
        fixtureId: j['fixture_id'] as String?,
        isPublic: j['is_public'] as bool? ?? true,
        scoredByUs: j['scored_by_us'] as bool? ?? true,
        availability: Map<String, String>.from(j['availability'] as Map? ?? {}),
        kind: _s(j['kind'] ?? 'match'),
        teamAId: j['team_a_id'] as String?,
        teamBId: j['team_b_id'] as String?,
        captainA: j['captain_a'] as String?,
        keeperA: j['keeper_a'] as String?,
        captainB: j['captain_b'] as String?,
        keeperB: j['keeper_b'] as String?,
        awards: Map<String, String>.from(j['awards'] as Map? ?? {}),
        xiSizeA: j['xi_size_a'] as int?,
        xiSizeB: j['xi_size_b'] as int?,
        publicCard: j['public_card'] == null ? null : Map<String, dynamic>.from(j['public_card'] as Map),
        publicHide: List<String>.from(j['public_hide'] as List? ?? []),
        manualScore: j['manual_score'] == null ? null : Map<String, dynamic>.from(j['manual_score'] as Map),
        details: {
          for (final e in (j['details'] as Map? ?? {}).entries)
            if (e.value != null) '${e.key}': '${e.value}'
        },
        fanNotes: [
          for (final f in (j['fan_notes'] is List ? j['fan_notes'] as List : const [])) ?FanNote.fromJson(f),
        ],
      );
}

/// A fan's comment from the match's Facebook live, shown in the commentary
/// after the ball it came in on (and on the public match page).
class FanNote {
  final String id; // the Facebook comment
  final String name; // as shown: "Ahsan R." or the full name
  final String text;
  final DateTime? at;
  final int inn; // innings index
  final int after; // index into that innings' ball log; -1 before the first ball

  /// Why it's in: pinned (the scorer added it), question, liked or replied
  /// (by the club), popular (liked by several fans).
  String why;
  int likes;
  String? reply; // the club's answer to it, if any

  /// Taken out by the scorer, or hidden on Facebook. Kept so the phone
  /// doesn't pick it again.
  bool out;

  FanNote({
    required this.id,
    required this.name,
    required this.text,
    this.at,
    required this.inn,
    required this.after,
    required this.why,
    this.likes = 0,
    this.reply,
    this.out = false,
  });

  bool get pinned => why == 'pinned';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'text': text,
        if (at != null) 'at': at!.toUtc().millisecondsSinceEpoch ~/ 1000,
        'inn': inn,
        'after': after,
        'why': why,
        if (likes > 0) 'likes': likes,
        if (reply != null) 'reply': reply,
        if (out) 'out': true,
      };

  static FanNote? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}', text = '${j['text'] ?? ''}';
    if (id.isEmpty || text.isEmpty) return null;
    final at = j['at'];
    return FanNote(
      id: id,
      name: '${j['name'] ?? ''}',
      text: text,
      at: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt() * 1000, isUtc: true) : null,
      inn: (j['inn'] as num?)?.toInt() ?? 0,
      after: (j['after'] as num?)?.toInt() ?? -1,
      why: '${j['why'] ?? 'pinned'}',
      likes: (j['likes'] as num?)?.toInt() ?? 0,
      reply: j['reply'] is String && (j['reply'] as String).isNotEmpty ? j['reply'] as String : null,
      out: j['out'] == true,
    );
  }
}

class TournamentTeam {
  String id, name, group;
  bool entryPaid;
  TournamentTeam({required this.id, required this.name, this.group = 'A', this.entryPaid = false});
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'group_name': group, 'entry_paid': entryPaid};
  factory TournamentTeam.fromJson(Map<String, dynamic> j) => TournamentTeam(
        id: _s(j['id']),
        name: _s(j['name']),
        group: _s(j['group_name'] ?? 'A'),
        entryPaid: j['entry_paid'] as bool? ?? false,
      );
}

class Fixture {
  String id, teamA, teamB; // TournamentTeam ids
  DateTime startsAt;
  String ground, stage, group; // stage: group, r32, r16, quarter, semi, final
  String status; // scheduled, live, done
  int aRuns, aWkts, aBalls, bRuns, bWkts, bBalls;
  bool aAllOut, bAllOut;
  String? winner; // team id, 'tie', 'nr'
  String? matchId;
  /// Knockout only: where each team comes from (see lib/tournament/bracket.dart).
  String srcA, srcB;
  /// Name of the stage this match belongs to, as the organiser calls it:
  /// "Qualifier 1", "Eliminator", "Pre semi", "Losers round 2". Empty for
  /// older fixtures, whose name comes from [stage].
  String round;
  /// The date is not fixed yet (postponed, or planned without a date).
  bool noDate;
  Fixture({
    required this.id,
    required this.teamA,
    required this.teamB,
    required this.startsAt,
    this.ground = '',
    this.stage = 'group',
    this.group = 'A',
    this.status = 'scheduled',
    this.aRuns = 0,
    this.aWkts = 0,
    this.aBalls = 0,
    this.bRuns = 0,
    this.bWkts = 0,
    this.bBalls = 0,
    this.aAllOut = false,
    this.bAllOut = false,
    this.winner,
    this.matchId,
    this.srcA = '',
    this.srcB = '',
    this.round = '',
    this.noDate = false,
  });
  Map<String, dynamic> toJson() => {
        'id': id,
        'team_a': teamA,
        'team_b': teamB,
        'starts_at': startsAt.toIso8601String(),
        'ground': ground,
        'stage': stage,
        'group_name': group,
        'status': status,
        'a_runs': aRuns,
        'a_wkts': aWkts,
        'a_balls': aBalls,
        'b_runs': bRuns,
        'b_wkts': bWkts,
        'b_balls': bBalls,
        'a_all_out': aAllOut,
        'b_all_out': bAllOut,
        'winner': winner,
        'match_id': matchId,
        'src_a': srcA,
        'src_b': srcB,
        'round': round,
        'no_date': noDate,
      };
  factory Fixture.fromJson(Map<String, dynamic> j) => Fixture(
        id: _s(j['id']),
        teamA: _s(j['team_a']),
        teamB: _s(j['team_b']),
        startsAt: _d(j['starts_at']),
        ground: _s(j['ground']),
        stage: _s(j['stage'] ?? 'group'),
        group: _s(j['group_name'] ?? 'A'),
        status: _s(j['status'] ?? 'scheduled'),
        aRuns: _i(j['a_runs']),
        aWkts: _i(j['a_wkts']),
        aBalls: _i(j['a_balls']),
        bRuns: _i(j['b_runs']),
        bWkts: _i(j['b_wkts']),
        bBalls: _i(j['b_balls']),
        aAllOut: j['a_all_out'] as bool? ?? false,
        bAllOut: j['b_all_out'] as bool? ?? false,
        winner: j['winner'] as String?,
        matchId: j['match_id'] as String?,
        srcA: _s(j['src_a'] ?? ''),
        srcB: _s(j['src_b'] ?? ''),
        round: _s(j['round'] ?? ''),
        noDate: j['no_date'] as bool? ?? false,
      );

  Fixture copy() => Fixture.fromJson(toJson());
}

class Tournament {
  /// league, double_league, groups_knockout, knockout, double_knockout,
  /// ipl (league + Qualifier 1, Eliminator, Qualifier 2, Final), super
  /// (groups, a Super league, final) or custom (stages added by hand).
  String id, name, format;
  int overs;
  String ballType;
  DateTime startsOn;
  bool organiser;
  String organiserName;
  int entryFee;
  bool isPublic;
  /// Groups in the group stage (groups_knockout).
  int groupCount;
  /// Teams that go through to the knockouts: per group, or the top N of a
  /// league (0 = no knockouts).
  int qualify;
  List<TournamentTeam> teams;
  List<Fixture> fixtures;
  /// Organiser overrides for awards ('pot', 'top_runs', 'top_wickets',
  /// 'best_bowling', 'most_sixes') mapped to player ids.
  Map<String, String> awards;
  bool awardsPublished;
  /// Ready-made public page data (see lib/public).
  Map<String, dynamic>? publicCard;
  /// Built as it goes ("Start now"): matches are added one at a time, so
  /// having every match played doesn't end it. It ends when its final is
  /// played or the organiser marks it finished (which clears this).
  bool open;
  /// Matches a day, their start times and days off (null: not set, as in
  /// tournaments made before match days could be chosen).
  MatchSchedule? schedule;
  Tournament({
    required this.id,
    required this.name,
    this.format = 'groups_knockout',
    this.overs = 20,
    this.ballType = 'tape',
    required this.startsOn,
    this.organiser = true,
    this.organiserName = '',
    this.entryFee = 0,
    this.isPublic = false,
    this.groupCount = 2,
    this.qualify = 2,
    List<TournamentTeam>? teams,
    List<Fixture>? fixtures,
    Map<String, String>? awards,
    this.awardsPublished = false,
    this.publicCard,
    this.open = false,
    this.schedule,
  })  : teams = teams ?? [],
        fixtures = fixtures ?? [],
        awards = awards ?? {};

  String status(DateTime now) {
    if (fixtures.isNotEmpty &&
        fixtures.every((f) => f.status == 'done') &&
        (!open || fixtures.any((f) => f.stage == 'final'))) {
      return 'past';
    }
    if (startsOn.isAfter(now)) return 'upcoming';
    return 'active';
  }

  String teamName(String id) =>
      teams.firstWhere((t) => t.id == id, orElse: () => TournamentTeam(id: id, name: 'TBD')).name;

  List<String> get groups =>
      (teams.map((t) => t.group).toSet().toList()..sort());

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'format': format,
        'overs': overs,
        'ball_type': ballType,
        'start_date': startsOn.toIso8601String().substring(0, 10),
        'organiser': organiser,
        'organiser_name': organiserName,
        'entry_fee_pkr': entryFee,
        'is_public': isPublic,
        'group_count': groupCount,
        'qualify': qualify,
        'teams': teams.map((t) => t.toJson()).toList(),
        'fixtures': fixtures.map((f) => f.toJson()).toList(),
        'awards': awards,
        'awards_published': awardsPublished,
        'public_card': publicCard,
        'open': open,
        'schedule': schedule?.toJson(),
      };
  factory Tournament.fromJson(Map<String, dynamic> j) => Tournament(
        id: _s(j['id']),
        name: _s(j['name']),
        format: _s(j['format']),
        overs: _i(j['overs']),
        ballType: _s(j['ball_type'] ?? 'tape'),
        startsOn: _d(j['start_date']),
        organiser: j['organiser'] as bool? ?? true,
        organiserName: _s(j['organiser_name']),
        entryFee: _i(j['entry_fee_pkr']),
        isPublic: j['is_public'] as bool? ?? false,
        groupCount: j['group_count'] == null ? 2 : _i(j['group_count']),
        qualify: j['qualify'] == null ? (_s(j['format']) == 'league' ? 0 : 2) : _i(j['qualify']),
        teams: ((j['teams'] as List?) ?? [])
            .map((e) => TournamentTeam.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        fixtures: ((j['fixtures'] as List?) ?? [])
            .map((e) => Fixture.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        awards: Map<String, String>.from(j['awards'] as Map? ?? {}),
        awardsPublished: j['awards_published'] as bool? ?? false,
        publicCard: j['public_card'] == null ? null : Map<String, dynamic>.from(j['public_card'] as Map),
        open: j['open'] as bool? ?? false,
        schedule: MatchSchedule.fromJson(j['schedule']),
      );
}

/// Short code used in public links: the first 8 hex digits of the id, the
/// same as the `short_id` column in Supabase.
String shortCode(String id) {
  final hex = id.replaceAll('-', '').toLowerCase();
  return hex.length <= 8 ? hex : hex.substring(0, 8);
}

class StandingRow {
  final TournamentTeam team;
  int p = 0, w = 0, l = 0, nr = 0, t = 0;
  final NrrTally tally = NrrTally();
  StandingRow(this.team);
  int get pts => w * 2 + t + nr;
}

/// Points table for one group, ICC method: 2 for a win, 1 for tie or no
/// result, ordered by points then net run rate. A side bowled out is
/// treated as having faced its full quota of overs.
List<StandingRow> standings(Tournament t, String group, {int bpo = 6}) {
  final rows = {
    for (final tm in t.teams.where((x) => x.group == group)) tm.id: StandingRow(tm)
  };
  // A second-stage league (Super 4, Super 6) has no teams of its own: its
  // teams are the ones playing its matches.
  if (rows.isEmpty) {
    for (final f in t.fixtures.where((f) => f.stage == 'super' && f.group == group)) {
      for (final id in [f.teamA, f.teamB]) {
        final tm = t.teams.where((x) => x.id == id).firstOrNull;
        if (tm != null) rows.putIfAbsent(id, () => StandingRow(tm));
      }
    }
  }
  final quota = t.overs * bpo;
  for (final f in t.fixtures.where((f) => (f.stage == 'group' || f.stage == 'super') && f.group == group && f.status == 'done')) {
    final a = rows[f.teamA], b = rows[f.teamB];
    if (a == null || b == null) continue;
    a.p++;
    b.p++;
    if (f.winner == 'nr') {
      a.nr++;
      b.nr++;
      continue;
    }
    if (f.winner == 'tie') {
      a.t++;
      b.t++;
    } else if (f.winner == f.teamA) {
      a.w++;
      b.l++;
    } else {
      b.w++;
      a.l++;
    }
    final aBalls = f.aAllOut ? quota : f.aBalls;
    final bBalls = f.bAllOut ? quota : f.bBalls;
    a.tally
      ..runsFor += f.aRuns
      ..ballsFaced += aBalls
      ..runsAgainst += f.bRuns
      ..ballsBowled += bBalls;
    b.tally
      ..runsFor += f.bRuns
      ..ballsFaced += bBalls
      ..runsAgainst += f.aRuns
      ..ballsBowled += aBalls;
  }
  final list = rows.values.toList()
    ..sort((x, y) {
      final c = y.pts.compareTo(x.pts);
      return c != 0 ? c : y.tally.nrr.compareTo(x.tally.nrr);
    });
  return list;
}

/// Round-robin fixtures (circle method) for the teams of each group.
List<Fixture> roundRobin(Tournament t, DateTime first, List<String> grounds,
    {required String Function() newId}) {
  final out = <Fixture>[];
  var day = first;
  for (final g in t.groups) {
    final ids = t.teams.where((x) => x.group == g).map((x) => x.id).toList();
    if (ids.length.isOdd) ids.add('BYE');
    final n = ids.length;
    for (var round = 0; round < n - 1; round++) {
      for (var k = 0; k < n ~/ 2; k++) {
        final a = ids[k], b = ids[n - 1 - k];
        if (a == 'BYE' || b == 'BYE') continue;
        final slot = out.length;
        out.add(Fixture(
          id: newId(),
          teamA: a,
          teamB: b,
          startsAt: DateTime(day.year, day.month, day.day, slot.isEven ? 9 : 13, slot.isEven ? 0 : 30),
          ground: grounds.isEmpty ? '' : grounds[slot % grounds.length],
          group: g,
        ));
        if (slot.isOdd) day = day.add(const Duration(days: 1));
      }
      ids.insert(1, ids.removeLast());
    }
  }
  return out;
}
