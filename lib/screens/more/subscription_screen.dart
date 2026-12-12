import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import 'invite_screen.dart';
import 'pro_screen.dart';

/// Subscription & billing: the club's plan now, then every trial, payment
/// (pending, approved, rejected), free days from a code and invite reward,
/// newest first.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});
  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

/// One line of the history: a payment or another plan event.
class _Item {
  final DateTime at;
  final PaymentRequest? pay;
  final BillingEvent? event;
  const _Item(this.at, {this.pay, this.event});
}

final _d = DateFormat('d MMM yyyy');

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  int filter = 0; // all, payments, trials & plans

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<AppState>().refreshBilling());
  }

  List<_Item> _items(AppState s) {
    final c = s.club;
    final events = [...s.billingHistory];
    // Without the server's history (offline, or the demo), the trial still
    // shows from the club's own dates.
    if (c.trialStartedAt != null && !events.any((e) => e.kind == 'trial_started')) {
      events.add(BillingEvent(kind: 'trial_started', at: c.trialStartedAt!, note: '${s.proPlan.trialDays} days'));
    }
    return [
      if (filter != 2) for (final p in s.payments) _Item(p.createdAt, pay: p),
      if (filter != 1) for (final e in events) _Item(e.at, event: e),
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final items = _items(s);
    final ref = s.referrals;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('sub_title'))),
      body: BallRefresh(
        onRefresh: s.refreshBilling,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
          CurrentPlanCard(actions: _actions(context, s)),
          if (s.pendingPayment != null) ...[
            const SizedBox(height: 10),
            AppCard(
              color: C.dueCardBg,
              borderColor: C.dueCardLine,
              padding: const EdgeInsets.all(12),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen())),
              child: Row(children: [
                const Icon(Icons.hourglass_top_rounded, color: C.dueFg, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.tr('pay_pending', {
                      'p': NumberFormat.decimalPattern('en').format(s.pendingPayment!.amount),
                      'd': _d.format(s.pendingPayment!.createdAt)
                    }),
                    style: T.inter(13, 500, C.dueFg),
                  ),
                ),
              ]),
            ),
          ],
          if (ref != null && ref.inviteDiscount && s.pendingPayment == null) ...[
            const SizedBox(height: 10),
            AppCard(
              color: C.paidBg,
              borderColor: C.paidBg,
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                const Icon(Icons.card_giftcard_rounded, color: C.paidFg, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(context.tr('sub_invite_saved', {'p': ref.discountPct, 'c': ref.invitedBy}),
                      style: T.inter(13, 500, C.paidFg)),
                ),
              ]),
            ),
          ],
          if (ref != null && ref.canAddInvite && s.pendingPayment == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => showAppSheet<void>(context, const AddInviteSheet()),
                icon: const Icon(Icons.card_giftcard_rounded, size: 18),
                label: Text(context.tr('su_have_invite')),
              ),
            ),
          const SizedBox(height: 10),
          AppCard(
            padding: const EdgeInsets.all(12),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const InviteScreen())),
            child: Row(children: [
              const IconCircle(Icons.card_giftcard_rounded, bg: Color(0xFFFFF1D6), fg: C.dueFg),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(context.tr('inv_title'), style: T.title),
                  Text(
                      ref != null && ref.daysEarned > 0
                          ? context.tr('inv_earned', {'n': ref.daysEarned})
                          : context.tr('inv_row_sub', {'n': ref?.rewardDays ?? 30}),
                      style: T.sub),
                ]),
              ),
              const Icon(Icons.chevron_right, color: C.muted),
            ]),
          ),
          const SizedBox(height: 18),
          Segmented(
            options: [context.tr('all'), context.tr('sub_payments'), context.tr('sub_plans')],
            index: filter,
            onChanged: (i) => setState(() => filter = i),
          ),
          const SizedBox(height: 4),
          if (items.isEmpty)
            EmptyState(
              icon: Icons.receipt_long_outlined,
              title: context.tr('sub_empty'),
              subtitle: context.tr('sub_empty_s'),
            )
          else
            for (final (i, it) in items.indexed)
              _Row(item: it, last: i == items.length - 1),
        ]),
      ),
    );
  }
}

/// The buttons on the plan card, for the state the plan is in.
List<Widget> _actions(BuildContext context, AppState s) {
  final c = s.club;
  void openPro() => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen()));
  if (s.pendingPayment != null) {
    return [_CardButton(text: context.tr('sub_see_payment'), filled: true, onTap: openPro)];
  }
  final lastPeriod = s.payments.where((p) => p.approved).firstOrNull?.period ?? 'year';
  final alert = s.planAlert;
  if (c.paidPro) {
    if (alert?.kind == PlanAlertKind.proEnding) {
      return [
        _CardButton(text: context.tr('sub_renew_now'), filled: true, onTap: () => startCheckout(context, period: lastPeriod)),
        if (lastPeriod == 'month')
          _CardButton(text: context.tr('sub_switch_year'), onTap: () => startCheckout(context, period: 'year')),
      ];
    }
    return [
      _CardButton(
          text: context.tr('mp_title'),
          filled: true,
          onTap: () => showAppSheet<void>(context, ManagePlanSheet(period: lastPeriod))),
    ];
  }
  if (s.graceUntil != null) {
    return [_CardButton(text: context.tr('sub_pay_now'), filled: true, onTap: () => startCheckout(context, period: lastPeriod))];
  }
  if (c.inTrial) {
    return [_CardButton(text: context.tr('pw_choose_plan'), filled: true, onTap: () => startCheckout(context))];
  }
  if (c.planExpiresAt != null) {
    return [
      _CardButton(text: context.tr('sub_renew_pro'), filled: true, onTap: () => startCheckout(context, period: lastPeriod)),
      _CardButton(text: context.tr('sub_see_plans'), onTap: () => startCheckout(context)),
    ];
  }
  if (!c.trialUsed) {
    return [
      _CardButton(text: context.tr('sub_start_trial'), filled: true, onTap: () => _startTrial(context)),
      _CardButton(text: context.tr('sub_see_plans'), onTap: openPro),
    ];
  }
  return [
    _CardButton(text: context.tr('pw_choose_plan'), filled: true, onTap: () => startCheckout(context)),
    _CardButton(text: context.tr('sub_see_pro'), onTap: openPro),
  ];
}

Future<void> _startTrial(BuildContext context) async {
  final s = context.read<AppState>();
  try {
    await s.startTrial();
    if (context.mounted && s.isPro) toast(context, context.trr('trial_started'));
  } catch (e) {
    if (context.mounted) toast(context, context.trr('trial_failed', {'e': errorText(e)}));
  }
}

/// Manage plan: renew early, switch monthly/yearly, renewal reminders and
/// help. Payments are by hand, so nothing renews by itself and there is
/// nothing to cancel.
class ManagePlanSheet extends StatelessWidget {
  final String period;
  const ManagePlanSheet({super.key, required this.period});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final end = s.club.planExpiresAt;
    final other = period == 'year' ? 'month' : 'year';
    final wa = s.payInfo.whatsapp.replaceAll(RegExp(r'\D'), '');
    Widget row(String t, String sub, {VoidCallback? onTap, Widget? trailing}) => ListRow(
          title: t,
          subtitle: sub,
          trailing: trailing ?? const Icon(Icons.chevron_right, color: C.muted),
          onTap: onTap,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('mp_title'), style: T.h2),
        const SizedBox(height: 4),
        Text(
          [
            context.tr(period == 'year' ? 'ck_pro_year' : 'ck_pro_month'),
            if (end != null) context.tr('cp_until', {'d': _d.format(end)}),
          ].join(' · '),
          style: T.sub,
        ),
        Text(context.tr('mp_no_auto'), style: T.sub),
        const SizedBox(height: 12),
        ListGroup(children: [
          row(context.tr('mp_renew'),
              end == null ? '' : context.tr(period == 'year' ? 'mp_renew_year' : 'mp_renew_month', {'d': _d.format(end)}),
              onTap: () {
            Navigator.pop(context);
            startCheckout(context, period: period);
          }),
          row(context.tr(other == 'year' ? 'mp_switch_year' : 'mp_switch_month'), context.tr('mp_switch_sub'), onTap: () {
            Navigator.pop(context);
            startCheckout(context, period: other);
          }),
          row(context.tr('mp_reminders'), context.tr('mp_reminders_sub'),
              trailing: Switch(value: s.planReminders, onChanged: s.setPlanReminders),
              onTap: () => s.setPlanReminders(!s.planReminders)),
          if (wa.isNotEmpty)
            row(context.tr('mp_help'), context.tr('mp_help_sub'),
                onTap: () => launchUrl(Uri.parse('https://wa.me/$wa'), mode: LaunchMode.externalApplication)),
        ]),
      ]),
    );
  }
}

/// Add the invite code of the club that invited this one (until the first
/// payment).
class AddInviteSheet extends StatefulWidget {
  const AddInviteSheet({super.key});
  @override
  State<AddInviteSheet> createState() => _AddInviteSheetState();
}

class _AddInviteSheetState extends State<AddInviteSheet> {
  final code = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (code.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await context.read<AppState>().addInviteCode(code.text);
      if (!mounted) return;
      toast(context, context.trr('su_invited_by', {'c': r.club}));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = e is CodeError ? e.message : errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('su_invite_label'), style: T.h2),
          const SizedBox(height: 4),
          Text(context.tr('su_add_later_sub'), style: T.sub),
          const SizedBox(height: 12),
          TextField(
            controller: code,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            onSubmitted: (_) => _save(),
            style: T.grotesk(16, 600, C.ink).copyWith(letterSpacing: 1.2),
            decoration: InputDecoration(hintText: context.tr('su_invite_hint'), errorText: error, errorMaxLines: 3),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: busy ? null : _save, child: Text(context.tr('code_apply'))),
        ]),
      );
}

class _CardButton extends StatelessWidget {
  final String text;
  final bool filled;
  final VoidCallback onTap;
  const _CardButton({required this.text, required this.onTap, this.filled = false});
  @override
  Widget build(BuildContext context) => Material(
        color: filled ? Colors.white : Colors.transparent,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: filled ? Colors.white : const Color(0x59FFFFFF), width: 1.5)),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(text, style: T.inter(13, 600, filled ? C.g700 : Colors.white)),
          ),
        ),
      );
}

class _Row extends StatelessWidget {
  final _Item item;
  final bool last;
  const _Row({required this.item, required this.last});

  @override
  Widget build(BuildContext context) {
    final num = NumberFormat.decimalPattern('en');
    final p = item.pay;
    final e = item.event;
    IconData icon;
    Color bg, fg;
    String title;
    final lines = <String>[];
    Widget? right;
    Widget pill(String t, Color b, Color f) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: b, borderRadius: BorderRadius.circular(10)),
          child: Text(t, style: T.inter(11, 700, f)),
        );
    if (p != null) {
      title = context.tr(p.period == 'year' ? 'ck_pro_year' : 'ck_pro_month');
      (icon, bg, fg) = switch (p.status) {
        'approved' => (Icons.check_rounded, C.paidBg, C.paidFg),
        'rejected' => (Icons.close_rounded, C.overBg, C.overFg),
        _ => (Icons.hourglass_top_rounded, C.dueBg, C.dueFg),
      };
      lines.add([
        context.tr(p.approved ? 'sub_paid_on' : 'sub_sent_on', {'d': _d.format(p.createdAt)}),
        if (p.method.isNotEmpty) p.method,
        if (p.payerName.isNotEmpty) p.payerName,
      ].join(' · '));
      if (p.code.isNotEmpty) {
        lines.add(context.tr('sub_code_line', {'c': p.code, 'p': num.format(p.discount)}));
      }
      if (p.approved && p.proUntil != null) lines.add(context.tr('pro_until', {'d': _d.format(p.proUntil!)}));
      if (p.rejected && p.rejectReason.isNotEmpty) lines.add(p.rejectReason);
      right = Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('PKR ${num.format(p.amount)}', style: T.inter(13.5, 700, C.ink)),
        const SizedBox(height: 3),
        switch (p.status) {
          'approved' => pill(context.tr('st_approved'), C.paidBg, C.paidFg),
          'rejected' => pill(context.tr('st_rejected'), C.overBg, C.overFg),
          _ => pill(context.tr('st_pending'), C.dueBg, C.dueFg),
        },
      ]);
    } else {
      final ev = e!;
      switch (ev.kind) {
        case 'trial_started':
          icon = Icons.redeem_rounded;
          (bg, fg) = (C.g50, C.g700);
          title = context.tr('sub_ev_trial');
          final days = int.tryParse(RegExp(r'\d+').firstMatch(ev.note)?.group(0) ?? '') ?? 7;
          final end = ev.at.add(Duration(days: days));
          lines.add('${DateFormat('d MMM').format(ev.at)} – ${_d.format(end)} · ${context.tr('code_days_n', {'n': days})}');
          right = end.isAfter(DateTime.now())
              ? pill(context.tr('st_active'), C.paidBg, C.paidFg)
              : pill(context.tr('st_ended'), C.voidBg, C.muted);
        case 'promo_days':
          icon = Icons.local_offer_outlined;
          (bg, fg) = (C.paidBg, C.paidFg);
          title = context.tr('sub_ev_promo');
          lines.add('${_d.format(ev.at)} · ${ev.note}');
          right = pill(context.tr('st_free'), C.paidBg, C.paidFg);
        case 'referral_reward':
          icon = Icons.card_giftcard_rounded;
          (bg, fg) = (C.dueBg, C.dueFg);
          title = context.tr('sub_ev_reward');
          lines.add('${_d.format(ev.at)} · ${ev.note}');
          right = pill(context.tr('st_free'), C.paidBg, C.paidFg);
        default:
          icon = Icons.tune_rounded;
          (bg, fg) = (C.ground, C.muted);
          title = context.tr('sub_ev_admin');
          lines.add([_d.format(ev.at), if (ev.note.isNotEmpty) ev.note].join(' · '));
      }
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: C.line))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          child: Icon(icon, size: 18, color: fg),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: T.inter(14, 600, C.ink)),
            for (final l in lines) Text(l, style: T.help),
          ]),
        ),
        if (right != null) ...[const SizedBox(width: 8), right],
      ]),
    );
  }
}

/// A card on Home when the plan needs something: the trial or Pro ends
/// soon, Pro is in its grace days, or it ended in the last two weeks. Only
/// for the people who pay (owner, admin, treasurer), and only while renewal
/// reminders are on. Opens Subscription.
class PlanAlertBanner extends StatelessWidget {
  const PlanAlertBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final a = s.planAlert;
    if (a == null || !s.planReminders || !const ['owner', 'admin', 'treasurer'].contains(s.myRole)) {
      return const SizedBox.shrink();
    }
    final d = DateFormat('d MMM').format(a.at);
    final (text, red) = switch (a.kind) {
      PlanAlertKind.trialEnding => (context.tr('pa_trial', {'n': a.days, 'd': d}), false),
      PlanAlertKind.proEnding => (context.tr('pa_pro', {'n': a.days, 'd': d}), false),
      PlanAlertKind.grace => (context.tr('pa_grace', {'d': d}), true),
      PlanAlertKind.ended => (context.tr('pa_ended', {'d': d}), false),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        color: red ? C.overBg : C.dueCardBg,
        borderColor: red ? const Color(0xFFF2B8B5) : C.dueCardLine,
        padding: const EdgeInsets.all(12),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
        child: Row(children: [
          Icon(red ? Icons.error_outline_rounded : Icons.workspace_premium_outlined,
              color: red ? C.overFg : C.dueFg, size: 22),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: T.inter(13, 600, red ? C.overFg : C.dueFg))),
          Text(context.tr(a.kind == PlanAlertKind.ended ? 'sub_renew_pro' : 'sub_renew_now'),
              style: T.inter(13, 700, red ? C.overFg : C.dueFg)),
        ]),
      ),
    );
  }
}
