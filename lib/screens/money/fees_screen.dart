import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'fee_ui.dart';

/// The club's fees: admission, and the weekly and monthly amounts new
/// members start with. Only the owner changes them.
class FeesScreen extends StatefulWidget {
  const FeesScreen({super.key});
  @override
  State<FeesScreen> createState() => _FeesScreenState();
}

class _FeesScreenState extends State<FeesScreen> {
  late final AppState s = context.read<AppState>();
  late final admission = TextEditingController(text: _text(s.club.admissionFee));
  late final monthly = TextEditingController(text: _text(s.club.monthlyFee));
  late final weekly = TextEditingController(text: _text(s.club.weeklyFee));
  late FeePeriod period = s.club.newMemberPeriod;
  bool tried = false;
  bool _saving = false;

  static String _text(int v) => v > 0 ? '$v' : '';
  static int _num(TextEditingController c) => int.tryParse(c.text.replaceAll(',', '').trim()) ?? 0;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final owner = s.canEditFees;
    final monthlyErr = tried && period == FeePeriod.monthly && _num(monthly) <= 0;
    final weeklyErr = tried && period == FeePeriod.weekly && _num(weekly) <= 0;

    Widget amountField(TextEditingController c, {String? label, String? help, String? error, Key? key}) {
      final field = TextField(
        key: key,
        controller: c,
        enabled: owner,
        keyboardType: TextInputType.number,
        style: T.grotesk(20, 700, owner ? C.ink : C.muted),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          prefixText: 'PKR ',
          hintText: '0',
          helperText: help,
          helperMaxLines: 3,
          errorText: error,
          errorMaxLines: 2,
          filled: true,
          fillColor: owner ? Colors.white : const Color(0xFFEEF2F0),
        ),
      );
      return label == null ? field : FieldBlock(label: label, child: field);
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('fees'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (!owner) ...[
          feeNote(context.tr('only_owner_fees')),
          const SizedBox(height: 12),
        ],
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionLabel(context.tr('admission_fee')),
            const SizedBox(height: 12),
            amountField(admission, key: const Key('club_admission'), help: context.tr('admission_help')),
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionLabel(context.tr('regular_fee')),
            const SizedBox(height: 12),
            Text(context.tr('new_members_pay'), style: T.inter(14, 600, C.ink)),
            const SizedBox(height: 6),
            IgnorePointer(
              ignoring: !owner,
              child: Opacity(
                opacity: owner ? 1 : 0.6,
                child: Segmented(
                  options: [context.tr('fee_monthly'), context.tr('fee_weekly')],
                  index: period == FeePeriod.weekly ? 1 : 0,
                  onChanged: (i) => setState(() => period = i == 1 ? FeePeriod.weekly : FeePeriod.monthly),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: amountField(monthly,
                    key: const Key('club_monthly'),
                    label: context.tr('monthly_fee_label'),
                    error: monthlyErr ? context.tr('enter_amount') : null),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: amountField(weekly,
                    key: const Key('club_weekly'),
                    label: context.tr('weekly_fee_label'),
                    error: weeklyErr ? context.tr('enter_amount') : null),
              ),
            ]),
            const SizedBox(height: 8),
            Text(context.tr('own_plan_help'), style: T.help),
          ]),
        ),
        if (owner) ...[
          const SizedBox(height: 16),
          FilledButton(key: const Key('save_fees'), onPressed: _save, child: Text(context.tr('save'))),
        ],
      ]),
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => tried = true);
    final m = _num(monthly), w = _num(weekly), a = _num(admission);
    if ((period == FeePeriod.monthly && m <= 0) || (period == FeePeriod.weekly && w <= 0)) return;
    final club = s.club;
    final onMonthly = s.membersOnClubFee(FeePeriod.monthly, club.monthlyFee, m);
    final onWeekly = s.membersOnClubFee(FeePeriod.weekly, club.weeklyFee, w);
    var move = false;
    if (onMonthly.isNotEmpty || onWeekly.isNotEmpty) {
      final own = (onMonthly.isNotEmpty ? s.membersWithOwnFee(FeePeriod.monthly, club.monthlyFee) : 0) +
          (onWeekly.isNotEmpty ? s.membersWithOwnFee(FeePeriod.weekly, club.weeklyFee) : 0);
      final choice = await showAppDialog<bool>(
        context,
        title: context.trr(onMonthly.isNotEmpty && onWeekly.isEmpty
            ? 'monthly_now_q'
            : onWeekly.isNotEmpty && onMonthly.isEmpty
                ? 'weekly_now_q'
                : 'fees_now_q', {'amt': pkr(onMonthly.isNotEmpty ? m : w)}),
        content: _MoveChoice(
          lines: [
            if (onMonthly.isNotEmpty)
              context.trr('n_on_old_monthly', {'n': onMonthly.length, 'old': pkr(club.monthlyFee), 'amt': pkr(m)}),
            if (onWeekly.isNotEmpty)
              context.trr('n_on_old_weekly', {'n': onWeekly.length, 'old': pkr(club.weeklyFee), 'amt': pkr(w)}),
          ],
          own: own,
        ),
        actions: [
          DialogAction(context.trr('also_current_members', {'n': onMonthly.length + onWeekly.length}), value: true),
          DialogAction(context.trr('only_new_members'), value: false, kind: DialogButton.secondary),
          DialogAction(context.trr('cancel'), kind: DialogButton.quiet),
        ],
      );
      if (choice == null || !mounted) return; // dismissed: nothing saved
      move = choice;
    }
    _saving = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await s.saveClubFees(admission: a, newMemberPeriod: period, monthly: m, weekly: w, moveMembers: move);
    nav.pop();
    messenger.showSnackBar(SnackBar(content: Text(translate(s.lang, 'fees_saved'))));
  }
}

class _MoveChoice extends StatelessWidget {
  final List<String> lines;
  final int own;
  const _MoveChoice({required this.lines, required this.own});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(l, style: T.inter(14, 400, const Color(0xFF43534D)).copyWith(height: 1.4)),
          ),
        Text(context.tr('move_when'), style: T.sub),
        if (own > 0) ...[
          const SizedBox(height: 10),
          feeNote(context.tr('own_amount_kept', {'n': own})),
        ],
      ]);
}

/// The line under Fees in More: "Admission 2,000 · Monthly 1,000 · Weekly 300".
String clubFeesLine(String lang, Club c) => [
      c.admissionFee > 0
          ? translate(lang, 'admission_short', {'amt': pkr(c.admissionFee)})
          : translate(lang, 'no_admission'),
      if (c.monthlyFee > 0) translate(lang, 'plan_monthly_short', {'amt': pkr(c.monthlyFee)}),
      if (c.weeklyFee > 0) translate(lang, 'plan_weekly_short', {'amt': pkr(c.weeklyFee)}),
    ].join(' · ');
