import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../screens/more/pro_screen.dart';
import '../theme/tokens.dart';
import 'ds.dart';

/// Returns true when the club's plan has [feature] (a plan column such as
/// live_stream or exports), or has Pro when no feature is named. Otherwise
/// shows a short sheet about that feature (or about the Free [limit] that
/// was reached: members, matches, tournaments, teams) with the trial and
/// the plans, and returns whether the club has it now.
Future<bool> requirePro(BuildContext context, [String? feature, String? limit]) async {
  final s = context.read<AppState>();
  bool ok() => feature == null ? s.isPro : s.can(feature);
  if (ok()) return true;
  await showAppSheet<void>(context, ProFeatureSheet(feature: feature, limit: limit));
  return ok();
}

/// Opens Pro: the plans, or the club's subscription once it pays.
Future<void> openPro(BuildContext context) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen()));

const _lockIcon = Icons.lock_rounded;

/// The Pro lock: the same small gold-on-green chip on every Pro button, row
/// and option while the club is on Free. During the free trial it turns
/// into a green TRIAL tag (the feature works); on paid Pro it is not shown.
/// [feature] is the plan column (live_stream, exports, ...); none means any
/// Pro.
class ProTag extends StatelessWidget {
  final String? feature;
  final bool dark;
  const ProTag({super.key, this.feature, this.dark = false});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final has = feature == null ? s.isPro : s.can(feature!);
    if (has && !s.club.inTrial) return const SizedBox.shrink();
    if (has) return const _Tag(text: 'TRIAL', bg: C.paidBg, fg: C.paidFg);
    return _Tag(text: 'PRO', bg: dark ? C.gold : C.g900, fg: dark ? C.g900 : C.gold, lock: true);
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color bg, fg;
  final bool lock;
  const _Tag({required this.text, required this.bg, required this.fg, this.lock = false});
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsetsDirectional.fromSTEB(lock ? 6 : 8, 3, 8, 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (lock) ...[Icon(_lockIcon, size: 11, color: fg), const SizedBox(width: 3)],
          Text(text, style: T.inter(10.5, 800, fg).copyWith(letterSpacing: 0.4, height: 1.2)),
        ]),
      );
}

/// [child] (a button) with the Pro lock pinned to its top corner.
class ProLocked extends StatelessWidget {
  final Widget child;
  final String? feature;
  const ProLocked.button({super.key, required this.child, this.feature});
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        child,
        PositionedDirectional(top: -9, end: 10, child: ProTag(feature: feature)),
      ]);
}

/// How much of a Free limit is used ("23 of 25 members"). Shows nothing on
/// Pro or when the plan has no limit. Turns amber near the end.
class LimitMeter extends StatelessWidget {
  final int used;
  final int? limit;
  final String label; // key with {a} used and {b} limit, e.g. lim_members
  final String? resets;
  final EdgeInsetsGeometry margin;
  const LimitMeter(
      {super.key, required this.used, required this.limit, required this.label, this.resets, this.margin = EdgeInsets.zero});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final lim = limit;
    if (lim == null || s.isPro) return const SizedBox.shrink();
    final full = used >= lim;
    final near = !full && used >= (lim * 0.8).ceil();
    final bar = full || near ? const Color(0xFFC98A1A) : C.g600;
    final left = (lim - used).clamp(0, lim);
    return Padding(padding: margin, child: Material(
      color: full ? C.dueCardBg : C.ground,
      borderRadius: BorderRadius.circular(R.card),
      child: InkWell(
        borderRadius: BorderRadius.circular(R.card),
        onTap: () => openPro(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(context.tr(label, {'a': used, 'b': lim}),
                    style: T.inter(13, 700, full ? C.dueFg : C.ink)),
              ),
              Text(context.tr('lim_free'), style: T.help),
            ]),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (used / lim).clamp(0, 1).toDouble(),
                minHeight: 6,
                backgroundColor: full ? C.dueCardLine : C.line,
                color: bar,
              ),
            ),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: full
                        ? (resets ?? context.tr('lim_full'))
                        : context.tr('lim_left', {'n': left}),
                    style: T.help.copyWith(color: full ? C.dueFg : C.muted)),
                const TextSpan(text: ' · '),
                TextSpan(text: context.tr('lim_unlimited'), style: T.inter(12, 700, C.g700)),
              ]),
            ),
          ]),
        ),
      ),
    ));
  }
}

/// What a Pro feature or a Free limit is about, for the lock sheet.
({IconData icon, String key}) _about(String? feature, String? limit) => switch (feature ?? limit) {
      'live_stream' => (icon: Icons.live_tv_rounded, key: 'live'),
      'exports' => (icon: Icons.picture_as_pdf_outlined, key: 'exports'),
      'fund_goals' => (icon: Icons.flag_outlined, key: 'goals'),
      'auto_reminders' => (icon: Icons.notifications_active_outlined, key: 'remind'),
      'player_stats' => (icon: Icons.insights_rounded, key: 'stats'),
      'brackets' => (icon: Icons.account_tree_outlined, key: 'brackets'),
      'members' => (icon: Icons.groups_outlined, key: 'members'),
      'matches' => (icon: Icons.sports_cricket, key: 'matches'),
      'tournaments' => (icon: Icons.emoji_events_outlined, key: 'tours'),
      'teams' => (icon: Icons.shield_outlined, key: 'teams'),
      _ => (icon: Icons.workspace_premium_outlined, key: 'any'),
    };

/// The sheet a lock opens: what this one feature does, then the free trial
/// (while it is unused) and the plans.
class ProFeatureSheet extends StatefulWidget {
  final String? feature, limit;
  const ProFeatureSheet({super.key, this.feature, this.limit});
  @override
  State<ProFeatureSheet> createState() => _ProFeatureSheetState();
}

class _ProFeatureSheetState extends State<ProFeatureSheet> {
  bool busy = false;

  Future<void> _trial() async {
    final s = context.read<AppState>();
    setState(() => busy = true);
    try {
      await s.startTrial();
      if (!mounted) return;
      if (s.isPro) {
        toast(context, context.trr('trial_started'));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) toast(context, context.trr('trial_failed', {'e': errorText(e)}));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _plans() async {
    final nav = Navigator.of(context);
    await openPro(context);
    if (mounted && nav.canPop()) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final a = _about(widget.feature, widget.limit);
    final k = a.key;
    final pro = s.proPlan;
    final perMonth = pro.priceYear > 0 ? (pro.priceYear / 12).round() : pro.priceMonth;
    final canTrial = !s.club.trialUsed && !s.isPro;
    Widget bullet(String key) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.check_rounded, size: 18, color: C.g600),
            const SizedBox(width: 10),
            Expanded(child: Text(context.tr(key), style: T.inter(14, 400, C.ink))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(14)),
            child: Icon(a.icon, color: C.gold, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Tag(
                  text: widget.limit != null ? context.tr('pfs_limit_tag') : context.tr('pfs_tag'),
                  bg: C.g900,
                  fg: C.gold,
                  lock: true),
              const SizedBox(height: 4),
              Text(context.tr('pfs_${k}_t'), style: T.grotesk(19, 700, C.ink)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Text(context.tr('pfs_${k}_b', {'n': _limitOf(s, widget.limit)}), style: T.sub.copyWith(fontSize: 14)),
        const SizedBox(height: 8),
        bullet('pfs_${k}_1'),
        bullet('pfs_${k}_2'),
        bullet('pfs_${k}_3'),
        const SizedBox(height: 16),
        if (canTrial) ...[
          FilledButton(
            onPressed: busy ? null : _trial,
            child: Text(context.tr('start_trial_n', {'n': pro.trialDays})),
          ),
          TextButton(
            onPressed: busy ? null : _plans,
            child: Text(context.tr('pfs_see_plans', {'p': NumberFormat.decimalPattern('en').format(perMonth)})),
          ),
          Text(context.tr('pfs_trial_note'), style: T.help, textAlign: TextAlign.center),
        ] else ...[
          FilledButton(onPressed: _plans, child: Text(context.tr('pfs_get_pro'))),
          const SizedBox(height: 6),
          Text(context.tr('pfs_from', {'p': NumberFormat.decimalPattern('en').format(perMonth)}),
              style: T.help, textAlign: TextAlign.center),
        ],
      ]),
    );
  }
}

int _limitOf(AppState s, String? limit) => switch (limit) {
      'members' => s.plan.maxMembers ?? 0,
      'matches' => s.plan.maxMatchesMonth ?? 0,
      'tournaments' => s.plan.maxActiveTournaments ?? 0,
      'teams' => s.plan.maxTournamentTeams ?? 0,
      _ => 0,
    };

/// Stands in for a Pro screen or tab on the Free plan: a blurred preview of
/// what is there, a lock and the way to unlock it.
class ProLockedPanel extends StatelessWidget {
  final String? feature;
  final String? title, body;
  const ProLockedPanel({super.key, this.feature, this.title, this.body});

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        // A made-up chart, blurred: there is something here to unlock.
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
          child: Opacity(opacity: 0.55, child: CustomPaint(painter: _FakeChart())),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x33FFFFFF), Color(0xE6FFFFFF)],
            ),
          ),
        ),
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(color: C.g900, shape: BoxShape.circle),
                child: const Icon(_lockIcon, color: C.gold, size: 26),
              ),
              const SizedBox(height: 12),
              Text(title ?? context.tr('pro_locked_title'), style: T.h2, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(body ?? context.tr('pro_locked_body'), style: T.sub, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                icon: const Icon(_lockIcon, size: 18),
                onPressed: () => requirePro(context, feature),
                label: Text(context.tr('pro_unlock')),
              ),
            ]),
          ),
        ),
      ]);
}

class _FakeChart extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    const bars = [0.3, 0.5, 0.2, 0.6, 0.4, 0.7, 0.35, 0.55, 0.45, 0.65, 0.5, 0.75];
    final bw = w / (bars.length * 1.6);
    final barPaint = Paint()..color = C.g100;
    for (var i = 0; i < bars.length; i++) {
      final x = 24 + i * (w - 48) / bars.length;
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, h * 0.7 - h * 0.45 * bars[i], bw, h * 0.45 * bars[i]),
              const Radius.circular(4)),
          barPaint);
    }
    final line = Path();
    for (var i = 0; i < bars.length; i++) {
      final x = 24 + i * (w - 48) / bars.length + bw / 2;
      final y = h * 0.6 - h * 0.4 * bars[(i + 3) % bars.length];
      i == 0 ? line.moveTo(x, y) : line.lineTo(x, y);
    }
    canvas.drawPath(
        line,
        Paint()
          ..color = C.g600
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// An app-bar icon for a Pro screen, with a small gold lock while the club
/// is on Free.
class ProIcon extends StatelessWidget {
  final IconData icon;
  final String? feature;
  const ProIcon(this.icon, {super.key, this.feature});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final has = feature == null ? s.isPro : s.can(feature!);
    return Badge(
      isLabelVisible: !has,
      backgroundColor: C.gold,
      padding: const EdgeInsets.all(2),
      offset: const Offset(6, -4),
      label: const Icon(_lockIcon, size: 10, color: C.g900),
      child: Icon(icon),
    );
  }
}
