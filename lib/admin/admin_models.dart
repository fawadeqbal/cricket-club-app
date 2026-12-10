/// Data the SaaS admin panel works with.
class AdminClub {
  final String id, name, city, ownerName, ownerEmail, notes;
  String plan, status;
  DateTime? trialEndsAt, planExpiresAt, trialStartedAt;
  final DateTime createdAt, lastActivity;
  final int members, transactions, moneyIn, moneyOut, matches, matchesThisMonth, tournaments;
  int pendingPayments;

  AdminClub({
    required this.id,
    required this.name,
    required this.city,
    required this.plan,
    required this.status,
    this.trialEndsAt,
    this.planExpiresAt,
    required this.createdAt,
    required this.ownerName,
    required this.ownerEmail,
    required this.members,
    required this.transactions,
    required this.moneyIn,
    required this.moneyOut,
    required this.matches,
    required this.matchesThisMonth,
    required this.tournaments,
    required this.lastActivity,
    this.notes = '',
    this.trialStartedAt,
    this.pendingPayments = 0,
  });

  bool get inTrial => !isPaying && trialEndsAt != null && trialEndsAt!.isAfter(DateTime.now());
  bool get trialUsed => trialStartedAt != null || trialEndsAt != null;
  bool get isPaying => plan == 'pro' && (planExpiresAt == null || planExpiresAt!.isAfter(DateTime.now()));
  bool get activeRecently => DateTime.now().difference(lastActivity).inDays <= 30;
  String get planLabel => isPaying ? 'Pro' : inTrial ? 'Trial' : 'Free';

  static int _i(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;
  static DateTime? _d(dynamic v) => v == null ? null : DateTime.tryParse('$v');

  factory AdminClub.fromJson(Map<String, dynamic> j) => AdminClub(
        id: '${j['id']}',
        name: '${j['name'] ?? ''}',
        city: '${j['city'] ?? ''}',
        plan: '${j['plan'] ?? 'free'}',
        status: '${j['status'] ?? 'active'}',
        trialEndsAt: _d(j['trial_ends_at']),
        planExpiresAt: _d(j['plan_expires_at']),
        createdAt: _d(j['created_at']) ?? DateTime.now(),
        ownerName: '${j['owner_name'] ?? ''}',
        ownerEmail: '${j['owner_email'] ?? ''}',
        members: _i(j['members']),
        transactions: _i(j['transactions']),
        moneyIn: _i(j['money_in']),
        moneyOut: _i(j['money_out']),
        matches: _i(j['matches']),
        matchesThisMonth: _i(j['matches_this_month']),
        tournaments: _i(j['tournaments']),
        lastActivity: _d(j['last_activity']) ?? DateTime.now(),
        notes: '${j['notes'] ?? ''}',
        trialStartedAt: _d(j['trial_started_at']),
        pendingPayments: _i(j['pending_payments']),
      );
}

/// A payment a club sent from the app (receipt photo, who paid), waiting
/// for the admin to approve or reject it.
class AdminPayment {
  final String id, clubId, clubName, period, method, payerName, payerNumber, receiptPath;
  final int amount;
  String status, rejectReason;
  final DateTime createdAt;
  DateTime? decidedAt, proUntil;
  AdminPayment({
    required this.id,
    required this.clubId,
    required this.clubName,
    required this.period,
    required this.amount,
    required this.payerName,
    required this.receiptPath,
    required this.createdAt,
    this.method = '',
    this.payerNumber = '',
    this.status = 'pending',
    this.rejectReason = '',
    this.decidedAt,
    this.proUntil,
  });
  bool get pending => status == 'pending';
  static DateTime? _d(dynamic v) => v == null ? null : DateTime.tryParse('$v');
  factory AdminPayment.fromJson(Map<String, dynamic> j) => AdminPayment(
        id: '${j['id']}',
        clubId: '${j['club_id']}',
        clubName: '${(j['clubs'] as Map?)?['name'] ?? ''}',
        period: '${j['period']}',
        amount: j['amount_pkr'] is int ? j['amount_pkr'] : int.tryParse('${j['amount_pkr']}') ?? 0,
        method: '${j['method'] ?? ''}',
        payerName: '${j['payer_name'] ?? ''}',
        payerNumber: '${j['payer_number'] ?? ''}',
        receiptPath: '${j['receipt_path'] ?? ''}',
        status: '${j['status'] ?? 'pending'}',
        rejectReason: '${j['reject_reason'] ?? ''}',
        createdAt: _d(j['created_at']) ?? DateTime.now(),
        decidedAt: _d(j['decided_at']),
        proUntil: _d(j['pro_until']),
      );
}

class PlanDef {
  final String id;
  String name;
  int priceMonth, priceYear;
  int? maxMembers, maxMatchesMonth, maxActiveTournaments, maxTournamentTeams;
  int trialDays;
  bool exports, fundGoals, autoReminders, liveStream, playerStats, brackets;
  PlanDef({
    required this.id,
    required this.name,
    required this.priceMonth,
    required this.priceYear,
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
    this.trialDays = 7,
  });
  factory PlanDef.fromJson(Map<String, dynamic> j) => PlanDef(
        id: j['id'],
        name: j['name'],
        priceMonth: j['price_month_pkr'] ?? 0,
        priceYear: j['price_year_pkr'] ?? 0,
        maxMembers: j['max_members'],
        maxMatchesMonth: j['max_matches_month'],
        maxActiveTournaments: j['max_active_tournaments'],
        maxTournamentTeams: j['max_tournament_teams'],
        exports: j['exports'] ?? false,
        fundGoals: j['fund_goals'] ?? false,
        autoReminders: j['auto_reminders'] ?? false,
        liveStream: j['live_stream'] ?? false,
        playerStats: j['player_stats'] ?? false,
        brackets: j['brackets'] ?? false,
        trialDays: j['trial_days'] ?? 7,
      );
  Map<String, dynamic> toJson() => {
        'name': name,
        'price_month_pkr': priceMonth,
        'price_year_pkr': priceYear,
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
        'trial_days': trialDays,
      };
}

class BillingEvent {
  final String clubId, clubName, kind, note;
  final int amount;
  final DateTime at;
  BillingEvent(this.clubId, this.clubName, this.kind, this.amount, this.note, this.at);
}

class Announcement {
  final String id;
  String title, body, audience;
  bool published;
  final DateTime createdAt;
  Announcement({
    required this.id,
    required this.title,
    required this.body,
    this.audience = 'all',
    this.published = false,
    required this.createdAt,
  });
}

class AuditRow {
  final String table, action, actor, club, summary;
  final DateTime at;
  AuditRow(this.table, this.action, this.actor, this.club, this.summary, this.at);
}

/// Website settings (Supabase `app_settings`, one row): the APK link and the
/// labels the marketing site and the public pages show next to it.
class SiteSettings {
  String apkUrl, playUrl, version, apkSize;
  final DateTime? updatedAt;

  /// False when the backend has no app_settings table yet.
  final bool available;

  SiteSettings({
    required this.apkUrl,
    this.playUrl = '',
    this.version = '',
    this.apkSize = '',
    this.updatedAt,
    this.available = true,
  });

  static const defaultApk =
      'https://github.com/fawadeqbal/cricket-club-app/releases/latest/download/cricket-club-manager.apk';

  factory SiteSettings.missing() => SiteSettings(apkUrl: defaultApk, available: false);

  factory SiteSettings.fromJson(Map<String, dynamic> j) => SiteSettings(
        apkUrl: '${j['apk_url'] ?? defaultApk}',
        playUrl: '${j['play_url'] ?? ''}',
        version: '${j['app_version'] ?? ''}',
        apkSize: '${j['apk_size'] ?? ''}',
        updatedAt: j['updated_at'] == null ? null : DateTime.tryParse('${j['updated_at']}'),
      );

  Map<String, dynamic> toJson() => {
        'apk_url': apkUrl,
        'play_url': playUrl,
        'app_version': version,
        'apk_size': apkSize,
      };

  /// Null when valid, else the reason.
  static String? checkUrl(String v, {bool optional = false}) {
    final s = v.trim();
    if (s.isEmpty) return optional ? null : 'Enter the download link';
    final u = Uri.tryParse(s);
    if (u == null || u.scheme != 'https' || u.host.isEmpty) return 'Must be a full link starting with https://';
    return null;
  }
}
