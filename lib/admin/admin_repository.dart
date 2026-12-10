import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart' show PayInfo, PayMethod;
import 'admin_models.dart';

abstract class AdminRepository {
  bool get isDemo;
  Future<List<AdminClub>> clubs();
  Future<List<PlanDef>> plans();
  Future<void> savePlan(PlanDef p);
  Future<List<BillingEvent>> billing();
  Future<void> recordPayment(String clubId, int amount, String note);
  Future<void> setPlan(String clubId, String plan, DateTime? expires, String note);
  Future<void> extendTrial(String clubId, int days);
  Future<void> setStatus(String clubId, String status, String? reason);
  Future<void> setNotes(String clubId, String notes);
  Future<List<Announcement>> announcements();
  Future<void> saveAnnouncement(Announcement a);
  Future<List<AuditRow>> audit();
  Future<SiteSettings> siteSettings();
  Future<void> saveSiteSettings(SiteSettings s);

  /// Payments clubs sent from the app, newest first.
  Future<List<AdminPayment>> payments();

  /// Approve (the club gets Pro for the period it paid) or reject with a reason.
  Future<void> decidePayment(String id, bool approve, String reason);

  /// A short-lived link to the receipt photo.
  Future<String?> receiptUrl(String path);

  /// The accounts clubs pay into, shown in the app's Pro screen.
  Future<PayInfo> payInfo();
  Future<void> savePayInfo(PayInfo p);
}

/// Generated tenants so the panel can be explored without a backend.
class DemoAdminRepository extends AdminRepository {
  final _rnd = Random(7);
  late final List<AdminClub> _clubs = _makeClubs();
  late final List<PlanDef> _plans = [
    PlanDef(id: 'free', name: 'Free', priceMonth: 0, priceYear: 0, maxMembers: 25, maxMatchesMonth: 4,
        maxActiveTournaments: 1, maxTournamentTeams: 8),
    PlanDef(id: 'pro', name: 'Pro', priceMonth: 999, priceYear: 9999, exports: true, fundGoals: true,
        autoReminders: true, liveStream: true, playerStats: true, brackets: true),
  ];

  PayInfo _pay = const PayInfo(
    methods: [
      PayMethod(kind: 'easypaisa', title: 'Easypaisa', accountName: 'Cricket Club Manager', accountNumber: '0300 1234567'),
      PayMethod(kind: 'bank', title: 'Meezan Bank', accountName: 'Cricket Club Manager', accountNumber: 'PK00 MEZN 0000 0000 0000 0000'),
    ],
    note: 'Use your club name as the payment reference.',
    whatsapp: '0300 1234567',
  );
  late final List<AdminPayment> _payments = [
    for (final (i, c) in _clubs.where((c) => !c.isPaying).take(3).indexed)
      AdminPayment(
        id: 'pay$i',
        clubId: c.id,
        clubName: c.name,
        period: i == 1 ? 'year' : 'month',
        amount: i == 1 ? 9999 : 999,
        method: i == 2 ? 'Meezan Bank' : 'Easypaisa',
        payerName: c.ownerName,
        payerNumber: '0301 55${i}1234',
        receiptPath: '',
        createdAt: DateTime.now().subtract(Duration(hours: 2 + i * 5)),
      ),
  ];

  @override
  Future<List<AdminPayment>> payments() async => _payments;

  @override
  Future<void> decidePayment(String id, bool approve, String reason) async {
    final p = _payments.firstWhere((p) => p.id == id);
    p
      ..status = approve ? 'approved' : 'rejected'
      ..rejectReason = reason
      ..decidedAt = DateTime.now();
    final c = _club(p.clubId);
    c.pendingPayments = 0;
    if (approve) {
      final base = c.isPaying && c.planExpiresAt != null ? c.planExpiresAt! : DateTime.now();
      final until = p.period == 'year' ? DateTime(base.year + 1, base.month, base.day) : DateTime(base.year, base.month + 1, base.day);
      p.proUntil = until;
      c
        ..plan = 'pro'
        ..planExpiresAt = until;
      _billing.insert(0, BillingEvent(c.id, c.name, 'payment', p.amount, 'Pro · ${p.method} · ${p.payerName}', DateTime.now()));
    }
  }

  @override
  Future<String?> receiptUrl(String path) async => null;
  @override
  Future<PayInfo> payInfo() async => _pay;
  @override
  Future<void> savePayInfo(PayInfo p) async => _pay = p;
  late final List<BillingEvent> _billing = _makeBilling();
  final List<Announcement> _ann = [
    Announcement(
        id: 'a1',
        title: 'Urdu statements are here',
        body: 'Statements and reminders now work fully in Urdu.',
        published: true,
        createdAt: DateTime.now().subtract(const Duration(days: 9))),
  ];

  @override
  bool get isDemo => true;

  SiteSettings _site = SiteSettings(apkUrl: SiteSettings.defaultApk);
  @override
  Future<SiteSettings> siteSettings() async => _site;
  @override
  Future<void> saveSiteSettings(SiteSettings s) async => _site = s;

  List<AdminClub> _makeClubs() {
    const names = [
      'Lions', 'Eagles', 'Falcons', 'Tigers', 'Hawks', 'Kings', 'Panthers', 'Rhinos', 'Strikers', 'Warriors',
      'Shaheens', 'Qalandars', 'Gladiators', 'Zalmi', 'United', 'Stallions', 'Titans', 'Knights', 'Sultans',
      'Challengers', 'Royals', 'Blasters', 'Thunder', 'Spartans', 'Mavericks', 'Cobras', 'Leopards', 'Bulls',
      'Sixers', 'Rangers', 'Dolphins', 'Wolves', 'Jaguars', 'Chargers', 'Riders', 'Scorchers', 'Hurricanes',
      'Stars', 'Heat', 'Renegades'
    ];
    const cities = ['Lahore', 'Karachi', 'Islamabad', 'Rawalpindi', 'Faisalabad', 'Multan', 'Peshawar', 'Sialkot'];
    const owners = ['Fawad Iqbal', 'Ali Khan', 'Usman Mir', 'Hamza Zafar', 'Bilal Ahmed', 'Saad Usman', 'Zain Raza',
        'Kamran Ali', 'Owais Butt', 'Danish Malik'];
    final now = DateTime.now();
    return [
      for (var i = 0; i < names.length; i++)
        () {
          final created = now.subtract(Duration(days: 3 + _rnd.nextInt(300)));
          final pro = _rnd.nextDouble() < .3;
          final trial = !pro && now.difference(created).inDays < 7;
          final members = 8 + _rnd.nextInt(pro ? 60 : 18);
          final inflow = members * (800 + _rnd.nextInt(1500)) * (1 + _rnd.nextInt(6));
          return AdminClub(
            id: const Uuid().v4(),
            name: '${names[i]} Cricket Club',
            city: cities[_rnd.nextInt(cities.length)],
            plan: pro ? 'pro' : 'free',
            status: i == 17 ? 'suspended' : 'active',
            trialStartedAt: created,
            trialEndsAt: created.add(const Duration(days: 7)),
            planExpiresAt: pro ? now.add(Duration(days: 5 + _rnd.nextInt(300))) : null,
            createdAt: created,
            ownerName: owners[_rnd.nextInt(owners.length)],
            ownerEmail: '${names[i].toLowerCase()}.club@example.com',
            members: members,
            transactions: members * (2 + _rnd.nextInt(8)),
            moneyIn: inflow,
            moneyOut: (inflow * (.4 + _rnd.nextDouble() * .5)).round(),
            matches: _rnd.nextInt(60),
            matchesThisMonth: _rnd.nextInt(pro ? 14 : 5),
            tournaments: _rnd.nextInt(4),
            lastActivity: now.subtract(Duration(days: _rnd.nextInt(trial ? 3 : 60), hours: _rnd.nextInt(20))),
          );
        }()
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  List<BillingEvent> _makeBilling() {
    final out = <BillingEvent>[];
    final now = DateTime.now();
    for (final c in _clubs.where((c) => c.plan == 'pro')) {
      final months = max(1, now.difference(c.createdAt).inDays ~/ 30);
      final yearly = _rnd.nextBool();
      if (yearly) {
        out.add(BillingEvent(c.id, c.name, 'payment', 9999, 'Pro yearly · Google Play', c.createdAt.add(const Duration(days: 14))));
      } else {
        for (var m = 0; m < months; m++) {
          out.add(BillingEvent(c.id, c.name, 'payment', 999, 'Pro monthly · Google Play',
              c.createdAt.add(Duration(days: 14 + m * 30))));
        }
      }
    }
    out.removeWhere((e) => e.at.isAfter(now));
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  AdminClub _club(String id) => _clubs.firstWhere((c) => c.id == id);

  @override
  Future<List<AdminClub>> clubs() async {
    for (final c in _clubs) {
      c.pendingPayments = _payments.where((p) => p.clubId == c.id && p.pending).length;
    }
    return _clubs;
  }
  @override
  Future<List<PlanDef>> plans() async => _plans;
  @override
  Future<void> savePlan(PlanDef p) async {}
  @override
  Future<List<BillingEvent>> billing() async => _billing;
  @override
  Future<void> recordPayment(String clubId, int amount, String note) async =>
      _billing.insert(0, BillingEvent(clubId, _club(clubId).name, 'payment', amount, note, DateTime.now()));
  @override
  Future<void> setPlan(String clubId, String plan, DateTime? expires, String note) async {
    _club(clubId)
      ..plan = plan
      ..planExpiresAt = expires;
    _billing.insert(0, BillingEvent(clubId, _club(clubId).name, 'plan_changed', 0, '$plan $note', DateTime.now()));
  }

  @override
  Future<void> extendTrial(String clubId, int days) async {
    final c = _club(clubId);
    final base = c.trialEndsAt != null && c.trialEndsAt!.isAfter(DateTime.now()) ? c.trialEndsAt! : DateTime.now();
    c.trialEndsAt = base.add(Duration(days: days));
    _billing.insert(0, BillingEvent(clubId, c.name, 'trial_extended', 0, '$days days', DateTime.now()));
  }

  @override
  Future<void> setStatus(String clubId, String status, String? reason) async => _club(clubId).status = status;
  @override
  Future<void> setNotes(String clubId, String notes) async {}
  @override
  Future<List<Announcement>> announcements() async => _ann;
  @override
  Future<void> saveAnnouncement(Announcement a) async {
    if (!_ann.contains(a)) _ann.insert(0, a);
  }

  @override
  Future<List<AuditRow>> audit() async {
    final now = DateTime.now();
    return [
      for (var i = 0; i < 30; i++)
        () {
          final c = _clubs[_rnd.nextInt(_clubs.length)];
          final kind = _rnd.nextInt(3);
          return AuditRow(
            kind == 2 ? 'club_members' : 'transactions',
            kind == 0 ? 'INSERT' : 'UPDATE',
            c.ownerName,
            c.name,
            kind == 0
                ? 'Money in PKR ${1000 * (1 + _rnd.nextInt(5))} · Monthly fee'
                : kind == 1
                    ? 'Entry voided · duplicate'
                    : 'Member role changed to treasurer',
            now.subtract(Duration(minutes: i * 47 + _rnd.nextInt(40))),
          );
        }()
    ];
  }
}

/// Reads and writes through the admin RPCs in the platform_admin migration.
class SupabaseAdminRepository extends AdminRepository {
  SupabaseClient get db => Supabase.instance.client;

  @override
  bool get isDemo => false;

  @override
  Future<SiteSettings> siteSettings() async {
    try {
      final row = await db.from('app_settings').select().eq('id', 1).maybeSingle();
      return row == null ? SiteSettings.missing() : SiteSettings.fromJson(row);
    } on PostgrestException {
      // Table not created yet (migration 20261208050000_app_settings.sql).
      return SiteSettings.missing();
    }
  }

  @override
  Future<void> saveSiteSettings(SiteSettings s) async {
    final rows = await db.from('app_settings').update(s.toJson()).eq('id', 1).select();
    if (rows.isEmpty) throw Exception('Only an admin with the owner role can change the download link.');
  }

  static Future<bool> isAdmin() async {
    final r = await Supabase.instance.client.rpc('is_platform_admin');
    return r == true;
  }

  @override
  Future<List<AdminClub>> clubs() async {
    final rows = await db.rpc('admin_clubs') as List;
    return rows.map((r) => AdminClub.fromJson(Map<String, dynamic>.from(r))).toList();
  }

  @override
  Future<List<PlanDef>> plans() async {
    final rows = await db.from('plans').select().order('price_month_pkr');
    return rows.map(PlanDef.fromJson).toList();
  }

  @override
  Future<void> savePlan(PlanDef p) => db.from('plans').update(p.toJson()).eq('id', p.id);

  @override
  Future<List<BillingEvent>> billing() async {
    final rows = await db.from('billing_events').select('*, clubs(name)').order('at', ascending: false).limit(500);
    return [
      for (final r in rows)
        BillingEvent(r['club_id'], (r['clubs'] as Map?)?['name'] ?? '', r['kind'], r['amount_pkr'] ?? 0,
            r['note'] ?? '', DateTime.parse(r['at']))
    ];
  }

  @override
  Future<List<AdminPayment>> payments() async {
    final rows = await db
        .from('payment_requests')
        .select('*, clubs(name)')
        .order('created_at', ascending: false)
        .limit(300);
    return rows.map(AdminPayment.fromJson).toList();
  }

  @override
  Future<void> decidePayment(String id, bool approve, String reason) =>
      db.rpc('admin_decide_payment', params: {'p_id': id, 'p_approve': approve, 'p_reason': reason});

  @override
  Future<String?> receiptUrl(String path) async {
    if (path.isEmpty) return null;
    return db.storage.from('payment-receipts').createSignedUrl(path, 600);
  }

  @override
  Future<PayInfo> payInfo() async {
    try {
      final r = await db.from('app_settings').select('pay_methods, pay_note, pay_whatsapp').eq('id', 1).maybeSingle();
      return r == null ? const PayInfo() : PayInfo.fromJson(r);
    } on PostgrestException {
      return const PayInfo(); // migration 20261225000000_pro_plans.sql not run yet
    }
  }

  @override
  Future<void> savePayInfo(PayInfo p) async {
    final rows = await db.from('app_settings').update(p.toJson()).eq('id', 1).select();
    if (rows.isEmpty) throw Exception('Only an admin with the owner role can change payment accounts.');
  }

  @override
  Future<void> recordPayment(String clubId, int amount, String note) =>
      db.from('billing_events').insert({'club_id': clubId, 'kind': 'payment', 'amount_pkr': amount, 'note': note});

  @override
  Future<void> setPlan(String clubId, String plan, DateTime? expires, String note) => db.rpc('admin_set_plan',
      params: {'p_club': clubId, 'p_plan': plan, 'p_expires': expires?.toIso8601String(), 'p_note': note});

  @override
  Future<void> extendTrial(String clubId, int days) =>
      db.rpc('admin_extend_trial', params: {'p_club': clubId, 'p_days': days});

  @override
  Future<void> setStatus(String clubId, String status, String? reason) =>
      db.rpc('admin_set_status', params: {'p_club': clubId, 'p_status': status, 'p_reason': reason});

  @override
  Future<void> setNotes(String clubId, String notes) =>
      db.rpc('admin_set_notes', params: {'p_club': clubId, 'p_notes': notes});

  @override
  Future<List<Announcement>> announcements() async {
    final rows = await db.from('announcements').select().order('created_at', ascending: false);
    return [
      for (final r in rows)
        Announcement(
          id: r['id'],
          title: r['title'],
          body: r['body'],
          audience: r['audience'],
          published: r['published'],
          createdAt: DateTime.parse(r['created_at']),
        )
    ];
  }

  @override
  Future<void> saveAnnouncement(Announcement a) => db.from('announcements').upsert({
        'id': a.id,
        'title': a.title,
        'body': a.body,
        'audience': a.audience,
        'published': a.published,
      });

  @override
  Future<List<AuditRow>> audit() async {
    final rows = await db.from('audit_log').select().order('at', ascending: false).limit(300);
    return [
      for (final r in rows)
        AuditRow(
          r['table_name'],
          r['action'],
          '${r['actor'] ?? ''}',
          '${r['club_id'] ?? ''}',
          _summary(r),
          DateTime.parse(r['at']),
        )
    ];
  }

  String _summary(Map<String, dynamic> r) {
    final after = r['after'] as Map?;
    if (r['table_name'] == 'transactions' && after != null) {
      return '${after['direction'] == 'in' ? 'Money in' : 'Money out'} PKR ${after['amount_pkr']} · '
          '${after['category']}${after['status'] == 'void' ? ' · void' : ''}';
    }
    if (after != null) return '${after['name'] ?? ''} ${after['role'] ?? ''}'.trim();
    return '';
  }
}
