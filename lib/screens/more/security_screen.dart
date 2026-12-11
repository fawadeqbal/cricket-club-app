import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/account_security.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/touch.dart' show withTick;

// ------------------------------------------------------------------ words

String deviceTitle(BuildContext context, DeviceSession d) {
  if (d.deviceName.isNotEmpty) return d.deviceName;
  final os = ThisDevice.osFromUserAgent(d.userAgent);
  final ua = d.userAgent.toLowerCase();
  final browser = ua.contains('edg/')
      ? 'Edge'
      : ua.contains('chrome/')
          ? 'Chrome'
          : ua.contains('firefox/')
              ? 'Firefox'
              : ua.contains('safari/')
                  ? 'Safari'
                  : '';
  if (browser.isNotEmpty) return os.isEmpty ? browser : '$browser on $os';
  return context.tr('sec_unknown_device');
}

String placeText(BuildContext context, {required String city, required String country, required String ip}) {
  final parts = [city, country].where((p) => p.isNotEmpty).toList();
  if (parts.isNotEmpty) return parts.join(', ');
  if (ip.isNotEmpty) return ip;
  return context.tr('sec_place_unknown');
}

String agoText(BuildContext context, DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final d = n.difference(t);
  if (d.inMinutes < 2) return context.tr('sec_active_now');
  if (d.inMinutes < 60) return context.tr('sec_min_ago', {'n': d.inMinutes});
  if (d.inHours < 2) return context.tr('sec_hour_ago');
  if (d.inHours < 24) return context.tr('sec_hours_ago', {'n': d.inHours});
  if (d.inDays < 2) return context.tr('sec_yesterday_ago');
  return context.tr('sec_days_ago', {'n': d.inDays});
}

String methodText(BuildContext context, String m) =>
    context.tr(m == 'facebook' ? 'sec_method_facebook' : 'sec_method_email');

String appText(BuildContext context, DeviceSession d) {
  final app = switch (d.platform) {
    'android' => context.tr('sec_app_android'),
    'ios' => context.tr('sec_app_ios'),
    'web' => context.tr('sec_app_web'),
    'windows' || 'macos' || 'linux' => context.tr('sec_app_desktop'),
    _ => '',
  };
  return [app, d.os, if (d.appVersion.isNotEmpty && d.platform != 'web') 'v${d.appVersion}']
      .where((p) => p.isNotEmpty)
      .join(' · ');
}

IconData deviceIcon(String platform, {String os = ''}) =>
    (platform == 'web' && os.toLowerCase().contains('android')) || platform == 'android' || platform == 'ios'
        ? Icons.smartphone
        : platform.isEmpty
            ? Icons.devices_other
            : Icons.laptop;

String _when(BuildContext context, DateTime t) {
  final lang = context.read<AppState>().lang;
  final now = DateTime.now();
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final time = clockText(lang, t);
  if (day == today) return '${context.tr('sec_today')}, $time';
  if (today.difference(day).inDays == 1) return '${context.tr('sec_yesterday')}, $time';
  return '${DateFormat('d MMM', lang).format(t)}, $time';
}

// ------------------------------------------------------------------ devices

/// "Security & devices": every device signed in to this account, with this
/// one first, and a way to sign any of them out.
class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});
  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  List<DeviceSession>? list;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().security;
    if (api == null) return;
    try {
      final l = await api.sessions();
      if (!mounted) return;
      setState(() {
        list = l;
        failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _endOne(DeviceSession d) async {
    final name = deviceTitle(context, d);
    final ok = await confirmDialog(
      context,
      icon: Icons.logout,
      danger: true,
      title: context.tr('sec_out_one_title', {'d': name}),
      body: context.tr('sec_out_one_body'),
      yes: context.tr('sec_sign_out'),
    );
    if (!ok || !mounted) return;
    final s = context.read<AppState>();
    try {
      await s.security!.endSession(d.id);
      s.dropAlert(d.id);
      if (mounted) toast(context, context.tr('sec_done_one', {'d': name}));
    } catch (_) {
      if (mounted) toast(context, context.tr('sec_error'));
    }
    await _load();
  }

  Future<void> _endOthers(List<DeviceSession> others) async {
    final names = others.map((d) => deviceTitle(context, d)).toList();
    final ok = await confirmDialog(
      context,
      icon: Icons.logout,
      danger: true,
      title: others.length == 1
          ? context.tr('sec_out_other_title')
          : context.tr('sec_out_others_title', {'n': others.length}),
      body: context.tr('sec_out_others_body', {'list': _joinNames(names)}),
      yes: context.tr('sec_sign_out'),
    );
    if (!ok || !mounted) return;
    final s = context.read<AppState>();
    try {
      final n = await s.security!.endOtherSessions();
      for (final d in others) {
        s.dropAlert(d.id);
      }
      if (mounted) {
        toast(context, n == 1 ? context.tr('sec_done_other') : context.tr('sec_done_others', {'n': n}));
      }
    } catch (_) {
      if (mounted) toast(context, context.tr('sec_error'));
    }
    await _load();
  }

  String _joinNames(List<String> n) {
    if (n.length <= 3) return n.join(', ');
    return '${n.take(3).join(', ')} +${n.length - 3}';
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final l = list;
    final current = l?.where((d) => d.current).toList() ?? const [];
    final others = l?.where((d) => !d.current).toList() ?? const [];
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('sec_title'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (l == null && !failed)
            Column(children: [Skeleton.card(height: 92), SizedBox(height: 12), Skeleton.card(height: 92), SizedBox(height: 12), Skeleton.card(height: 92)])
          else if (l == null)
            EmptyState(
              icon: Icons.wifi_off,
              title: context.tr('sec_load_error'),
              subtitle: '',
              action: OutlinedButton(onPressed: _load, child: Text(context.tr('sec_retry'))),
            )
          else ...[
            _Hero(count: l.length),
            if (current.isNotEmpty) ...[
              _Label(context.tr('sec_this_device')),
              ListGroup(children: [for (final d in current) _DeviceRow(d, onTap: () => _open(d))]),
            ],
            if (others.isNotEmpty) ...[
              _Label(context.tr('sec_other_devices')),
              ListGroup(children: [for (final d in others) _DeviceRow(d, onTap: () => _open(d))]),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: C.danger,
                  side: const BorderSide(color: C.danger, width: 1.5),
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => _endOthers(others),
                icon: const Icon(Icons.logout, size: 18),
                label: Text(context.tr('sec_sign_out_others')),
              ),
            ],
          ],
          const SizedBox(height: 14),
          ListGroup(children: [
            ListRow(
              leading: const IconCircle(Icons.history),
              title: context.tr('sec_history'),
              subtitle: context.tr('sec_history_sub'),
              trailing: const Icon(Icons.chevron_right, color: C.muted),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SignInHistoryScreen())),
            ),
            ListRow(
              leading: const IconCircle(Icons.notifications_outlined),
              title: context.tr('sec_alerts'),
              subtitle: context.tr('sec_alerts_sub'),
              trailing: Switch(value: s.signInAlertsOn, onChanged: withTick(s.setSignInAlerts)),
              onTap: () => s.setSignInAlerts(!s.signInAlertsOn),
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _open(DeviceSession d) async {
    final s = context.read<AppState>();
    final r = await showAppSheet<String>(context, DeviceSheet(d));
    if (!mounted) return;
    if (r == 'out') await _endOne(d);
    if (r == 'mine') {
      try {
        await s.answerAlert(d, itWasMe: true);
      } catch (_) {}
      await _load();
    }
  }
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
        child: SectionLabel(text),
      );
}

class _Hero extends StatelessWidget {
  final int count;
  const _Hero({required this.count});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(R.card)),
        child: Row(children: [
          const IconCircle(Icons.verified_user, bg: Color(0x1FFFFFFF), fg: C.gold),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(count <= 1 ? context.tr('sec_hero_one') : context.tr('sec_hero', {'n': count}),
                  style: T.inter(15, 600, Colors.white)),
              Text(count <= 1 ? context.tr('sec_hero_sub_one') : context.tr('sec_hero_sub'),
                  style: T.inter(13, 400, C.tabInactive)),
            ]),
          ),
        ]),
      );
}

class _DeviceRow extends StatelessWidget {
  final DeviceSession d;
  final VoidCallback onTap;
  const _DeviceRow(this.d, {required this.onTap});
  @override
  Widget build(BuildContext context) {
    final unreviewed = d.isNewDevice && !d.reviewed && !d.current;
    final ago = agoText(context, d.lastSeenAt);
    final active = d.current || ago == context.tr('sec_active_now');
    final place = placeText(context, city: d.city, country: d.country, ip: d.ip);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          IconCircle(deviceIcon(d.platform, os: d.os),
              bg: unreviewed ? C.dueBg : C.g100, fg: unreviewed ? C.dueFg : C.g700),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                    child: Text(deviceTitle(context, d),
                        style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (unreviewed) ...[const SizedBox(width: 6), _Badge(context.tr('sec_new'), C.dueBg, C.dueFg)],
              ]),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '$place · '),
                  if (active) ...[
                    const WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(end: 4),
                        child: CircleAvatar(radius: 3.5, backgroundColor: C.success),
                      ),
                    ),
                    TextSpan(
                        text: context.tr('sec_active_now'),
                        style: T.inter(13, 600, C.success)),
                  ] else
                    TextSpan(text: ago),
                ]),
                style: T.sub,
                maxLines: 2,
              ),
              if (!d.current) Text(methodText(context, d.method), style: T.sub),
            ]),
          ),
          if (!d.current) const Icon(Icons.chevron_right, color: C.muted),
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color bg, fg;
  const _Badge(this.text, this.bg, this.fg);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(9)),
        child: Text(text, style: T.inter(10.5, 700, fg)),
      );
}

/// Everything about one device. Pops 'out' to sign it out, 'mine' for "Yes,
/// this was me".
class DeviceSheet extends StatelessWidget {
  final DeviceSession d;
  const DeviceSheet(this.d, {super.key});
  @override
  Widget build(BuildContext context) {
    final unreviewed = d.isNewDevice && !d.reviewed && !d.current;
    final where = [d.city, d.region].where((p) => p.isNotEmpty).join(', ');
    final rows = <(String, String)>[
      (context.tr('sec_last_active'), d.current ? context.tr('sec_active_now') : _when(context, d.lastSeenAt)),
      (context.tr('sec_first_signed_in'), _when(context, d.createdAt)),
      (context.tr('sec_signed_in_with'), methodText(context, d.method)),
      if (d.ip.isNotEmpty) (context.tr('sec_ip'), d.ip),
      if (d.network.isNotEmpty) (context.tr('sec_network'), d.network),
      if (appText(context, d).isNotEmpty) (context.tr('sec_app'), appText(context, d)),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: unreviewed ? C.dueBg : C.g100, shape: BoxShape.circle),
              child: Icon(deviceIcon(d.platform, os: d.os), color: unreviewed ? C.dueFg : C.g700),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(deviceTitle(context, d), style: T.inter(17, 700, C.ink)),
                if (d.isNewDevice) Text(context.tr('sec_first_time'), style: T.sub)
                else if (d.current) Text(context.tr('sec_this_device'), style: T.sub),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          PlacePanel(
              label: where.isEmpty
                  ? placeText(context, city: d.city, country: d.country, ip: d.ip)
                  : context.tr('sec_near', {'p': where}),
              warn: unreviewed),
          const SizedBox(height: 4),
          for (final (k, v) in rows) _Kv(k, v),
          if (!d.current) ...[
            const SizedBox(height: 14),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: C.danger, minimumSize: const Size.fromHeight(48)),
              onPressed: () => Navigator.pop(context, 'out'),
              icon: const Icon(Icons.logout, size: 18),
              label: Text(context.tr('sec_sign_out_this')),
            ),
            if (unreviewed)
              TextButton(
                onPressed: () => Navigator.pop(context, 'mine'),
                child: Text(context.tr('sec_yes_this_was_me')),
              ),
          ],
        ]),
      ),
    );
  }
}

class _Kv extends StatelessWidget {
  final String k, v;
  const _Kv(this.k, this.v);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEEF2F0)))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: T.inter(14, 400, C.muted)),
          const SizedBox(width: 12),
          Expanded(child: Text(v, style: T.inter(14, 600, C.ink), textAlign: TextAlign.end)),
        ]),
      );
}

/// A soft map-like panel with a pin and the approximate place. It is a
/// picture, not a map: the place is only known to the town.
class PlacePanel extends StatelessWidget {
  final String label;
  final bool warn;
  const PlacePanel({super.key, required this.label, this.warn = false});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(R.card),
        child: SizedBox(
          height: 92,
          child: CustomPaint(
            painter: _MapPainter(warn ? C.danger : C.g700),
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              child: Container(
                margin: const EdgeInsets.all(8),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                child: Text(label, style: T.inter(12, 700, C.g900)),
              ),
            ),
          ),
        ),
      );
}

class _MapPainter extends CustomPainter {
  final Color pin;
  _MapPainter(this.pin);
  @override
  void paint(Canvas c, Size s) {
    c.drawRect(Offset.zero & s, Paint()..color = C.g100);
    final line = Paint()
      ..color = C.g700.withValues(alpha: 0.08)
      ..strokeWidth = 2;
    for (double x = -s.height; x < s.width + s.height; x += 24) {
      c.drawLine(Offset(x, s.height), Offset(x + s.height * 0.7, 0), line);
    }
    for (double x = -s.height; x < s.width + s.height; x += 32) {
      c.drawLine(Offset(x, 0), Offset(x + s.height * 1.4, s.height), line);
    }
    final o = Offset(s.width / 2, s.height / 2);
    c.drawCircle(o, 30, Paint()..color = pin.withValues(alpha: 0.14));
    c.drawCircle(
        o,
        30,
        Paint()
          ..color = pin.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    c.drawCircle(o, 5, Paint()..color = pin);
  }

  @override
  bool shouldRepaint(_MapPainter o) => o.pin != pin;
}

// ------------------------------------------------------------------ history

enum _Filter { all, fresh, failed }

class SignInHistoryScreen extends StatefulWidget {
  const SignInHistoryScreen({super.key});
  @override
  State<SignInHistoryScreen> createState() => _SignInHistoryScreenState();
}

class _SignInHistoryScreenState extends State<SignInHistoryScreen> {
  List<SignInEvent>? list;
  bool failed = false;
  _Filter filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<AppState>().security;
    if (api == null) return;
    try {
      final l = await api.history();
      if (mounted) setState(() => list = l);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    final all = list;
    final shown = all
        ?.where((e) => switch (filter) {
              _Filter.all => true,
              _Filter.fresh => e.isNewDevice,
              _Filter.failed => e.failed || e.kind == SignInEventKind.notMe,
            })
        .toList();
    final days = <DateTime, List<SignInEvent>>{};
    for (final e in shown ?? const <SignInEvent>[]) {
      days.putIfAbsent(DateTime(e.at.year, e.at.month, e.at.day), () => []).add(e);
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String dayLabel(DateTime d) => d == today
        ? context.tr('sec_today')
        : today.difference(d).inDays == 1
            ? context.tr('sec_yesterday')
            : DateFormat('d MMM', lang).format(d);

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('sec_history'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
          Wrap(spacing: 8, children: [
            for (final (f, k) in [
              (_Filter.all, 'sec_all'),
              (_Filter.fresh, 'sec_filter_new'),
              (_Filter.failed, 'sec_filter_failed'),
            ])
              AppChip(label: context.tr(k), selected: filter == f, onTap: () => setState(() => filter = f)),
          ]),
          if (all == null && !failed)
            Column(children: [Skeleton.card(height: 92), SizedBox(height: 12), Skeleton.card(height: 92), SizedBox(height: 12), Skeleton.card(height: 92)])
          else if (all == null)
            EmptyState(
              icon: Icons.wifi_off,
              title: context.tr('sec_load_error'),
              subtitle: '',
              action: OutlinedButton(onPressed: _load, child: Text(context.tr('sec_retry'))),
            )
          else if (days.isEmpty)
            EmptyState(icon: Icons.history, title: context.tr('sec_history_empty'), subtitle: '')
          else ...[
            for (final MapEntry(key: day, value: items) in days.entries) ...[
              _Label(dayLabel(day)),
              ListGroup(children: [for (final e in items) _EventRow(e)]),
            ],
            const SizedBox(height: 14),
            Text(context.tr('sec_history_foot'), style: T.help, textAlign: TextAlign.center),
          ],
        ]),
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  final SignInEvent e;
  const _EventRow(this.e);
  @override
  Widget build(BuildContext context) {
    final lang = context.read<AppState>().lang;
    final bad = e.failed || e.kind == SignInEventKind.notMe;
    final title = switch (e.kind) {
      SignInEventKind.signedIn => context.tr('ev_signed_in'),
      SignInEventKind.signedOut => context.tr('ev_signed_out'),
      SignInEventKind.signedOutRemote => e.byDevice == 'admin'
          ? context.tr('ev_signed_out_admin')
          : context.tr('ev_signed_out_from', {'d': e.byDevice}),
      SignInEventKind.notMe => context.tr('ev_not_me'),
      SignInEventKind.codeSent => context.tr('ev_code_sent'),
      SignInEventKind.wrongCode =>
        e.times > 1 ? context.tr('ev_wrong_codes', {'n': e.times}) : context.tr('ev_wrong_code'),
    };
    final device = e.deviceName.isNotEmpty ? e.deviceName : context.tr('sec_unknown_device');
    final place = e.city.isNotEmpty ? e.city : e.ip;
    final sub = [
      device,
      if (place.isNotEmpty) place,
      if (e.kind == SignInEventKind.signedIn && e.method.isNotEmpty) methodText(context, e.method),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 62,
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(clockText(lang, e.at), style: T.inter(12, 400, C.muted)),
          ),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 2, children: [
              Text(title, style: T.inter(14, 600, bad ? C.overFg : C.ink)),
              if (e.thisDevice && e.kind == SignInEventKind.signedIn)
                _Badge(context.tr('sec_badge_this'), C.paidBg, C.paidFg),
              if (e.isNewDevice) _Badge(context.tr('sec_badge_new'), C.dueBg, C.dueFg),
            ]),
            Text(sub, style: T.sub),
          ]),
        ),
        if (bad)
          Container(
            width: 28,
            height: 28,
            decoration: const BoxDecoration(color: C.overBg, shape: BoxShape.circle),
            child: const Icon(Icons.warning_amber_rounded, size: 16, color: C.overFg),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ alert

/// "Was this you?" about a device that signed in for the first time.
class WasThisYouSheet extends StatelessWidget {
  final DeviceSession d;
  const WasThisYouSheet(this.d, {super.key});
  @override
  Widget build(BuildContext context) {
    final where = [d.city, d.region].where((p) => p.isNotEmpty).join(', ');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(
            child: Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(color: C.dueBg, shape: BoxShape.circle),
              child: Icon(deviceIcon(d.platform, os: d.os), color: C.dueFg, size: 26),
            ),
          ),
          const SizedBox(height: 10),
          Text(context.tr('sec_was_you'), style: T.inter(18, 700, C.ink), textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(context.tr('sec_was_you_sub'), style: T.sub, textAlign: TextAlign.center),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            decoration: BoxDecoration(
                border: Border.all(color: C.line), borderRadius: BorderRadius.circular(R.card)),
            child: Column(children: [
              _KvPlain(context.tr('sec_device'), deviceTitle(context, d), first: true),
              _KvPlain(
                  context.tr('sec_where'),
                  where.isEmpty
                      ? placeText(context, city: d.city, country: d.country, ip: d.ip)
                      : context.tr('sec_near', {'p': where})),
              _KvPlain(context.tr('sec_when'), _when(context, d.createdAt)),
              _KvPlain(context.tr('sec_with'), methodText(context, d.method)),
            ]),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    foregroundColor: C.danger, side: const BorderSide(color: C.danger, width: 1.5)),
                onPressed: () => Navigator.pop(context, false),
                child: Text(context.tr('sec_no_sign_out'), textAlign: TextAlign.center),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.tr('sec_yes_me'), textAlign: TextAlign.center),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _KvPlain extends StatelessWidget {
  final String k, v;
  final bool first;
  const _KvPlain(this.k, this.v, {this.first = false});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: first
            ? null
            : const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEEF2F0)))),
        child: Row(children: [
          Text(k, style: T.inter(14, 400, C.muted)),
          const SizedBox(width: 12),
          Expanded(child: Text(v, style: T.inter(14, 600, C.ink), textAlign: TextAlign.end)),
        ]),
      );
}

/// Asks "Was this you?" and acts on the answer. Null when dismissed.
Future<void> askWasThisYou(BuildContext context, DeviceSession d) async {
  final s = context.read<AppState>();
  final mine = await showAppSheet<bool>(context, WasThisYouSheet(d));
  if (mine == null || !context.mounted) return;
  try {
    await s.answerAlert(d, itWasMe: mine);
    if (!mine && context.mounted) {
      toast(context, context.tr('sec_secured', {'d': deviceTitle(context, d)}));
    }
  } catch (_) {
    if (context.mounted) toast(context, context.tr('sec_error'));
  }
}
