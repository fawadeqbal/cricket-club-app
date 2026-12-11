import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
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
    final c = s.club;
    final items = _items(s);
    final ref = s.referrals;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('sub_title'))),
      body: RefreshIndicator(
        onRefresh: s.refreshBilling,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
          CurrentPlanCard(actions: [
            _CardButton(
              text: context.tr(c.paidPro ? 'sub_renew' : 'pw_choose_plan'),
              filled: true,
              onTap: s.pendingPayment != null
                  ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen()))
                  : () => startCheckout(context),
            ),
            if (!c.paidPro)
              _CardButton(
                text: context.tr('sub_see_pro'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen())),
              ),
          ]),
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
