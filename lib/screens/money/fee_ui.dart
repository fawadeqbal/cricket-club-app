import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/fees.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'add_entry_screen.dart';
import '../../widgets/touch.dart' show withTick;

// ------------------------------------------------------------------ words

String feeDay(String lang, DateTime d) => DateFormat('EEE d MMM', lang).format(d);

/// "12 Dec", or "1 Aug 2025" when it is not this year.
String feeShortDay(String lang, DateTime d, [DateTime? today]) =>
    DateFormat(d.year == (today ?? DateTime.now()).year ? 'd MMM' : 'd MMM y', lang).format(d);
String feeMonth(String lang, DateTime d) => DateFormat.MMMM(lang).format(d);
String feeWeekday(String lang, DateTime d) => DateFormat.EEEE(lang).format(d);

/// "Monthly · PKR 1,000", "Weekly · PKR 300", "No fee".
String planLabel(String lang, FeePlan p) => switch (p.period) {
  FeePeriod.monthly => translate(lang, 'plan_monthly_amt', {'amt': pkr(p.amount)}),
  FeePeriod.weekly => translate(lang, 'plan_weekly_amt', {'amt': pkr(p.amount)}),
  FeePeriod.none => translate(lang, 'no_fee'),
};

/// "Monthly 1,000", "Weekly 300", "No fee", for lists.
String planShort(String lang, FeePlan p) => switch (p.period) {
  FeePeriod.monthly => translate(lang, 'plan_monthly_short', {'amt': pkr(p.amount)}),
  FeePeriod.weekly => translate(lang, 'plan_weekly_short', {'amt': pkr(p.amount)}),
  FeePeriod.none => translate(lang, 'no_fee'),
};

/// "November and December".
String monthsText(String lang, List<DateTime> months) {
  final names = [for (final m in months) feeMonth(lang, m)];
  if (names.length < 2) return names.join();
  return translate(lang, 'and_join', {'a': names.first, 'b': names.last});
}

/// After the plan on a member row: what they owe or until when they paid.
String feeLine(String lang, FeeStatus st) {
  if (st.owes) return translate(lang, 'owes', {'amt': pkr(st.owed)});
  final cur = st.current;
  if (!cur.paying) return '';
  if (cur.period == FeePeriod.weekly) {
    if (st.paidTill != null) return translate(lang, 'paid_till', {'date': feeShortDay(lang, st.paidTill!)});
    if (st.nextDue != null) return translate(lang, 'fee_starts_on', {'date': feeShortDay(lang, st.nextDue!)});
    return '';
  }
  if (st.paidThisMonth) {
    return translate(lang, 'paid_for', {'month': DateFormat.MMM(lang).format(st.today)});
  }
  final start = st.currentStart;
  if (start != null && start.isAfter(st.today)) {
    return translate(lang, 'fee_starts_on', {'date': feeShortDay(lang, start)});
  }
  return '';
}

/// What a member owes, for the Dues list: "Weekly · 900 · 3 weeks".
String duesLine(String lang, FeeStatus st) {
  final parts = <String>[
    if (st.admissionDue) translate(lang, 'dues_admission', {'amt': pkr(st.admissionOwed)}),
    if (st.weeksOwed > 0)
      translate(lang, 'dues_weekly', {
        'amt': pkr(st.weeklyOwed),
        'when': st.weeksOwed == 1 && st.weeksOwedSince == _weekStart(st)
            ? translate(lang, 'this_week')
            : translate(lang, 'n_weeks', {'n': st.weeksOwed}),
      }),
    if (st.monthsOwed > 0)
      translate(lang, 'dues_monthly', {
        'amt': pkr(st.monthlyOwed),
        'when': st.monthsOwed == 1
            ? feeMonth(lang, st.monthsUnpaid.single)
            : translate(lang, 'n_months', {'n': st.monthsOwed}),
      }),
  ];
  return parts.join(' + ');
}

/// The start of the week [st.today] is in, for the current weekly plan.
DateTime? _weekStart(FeeStatus st) {
  final next = st.nextWeekStart;
  return next == null ? null : addDays(next, -7);
}

/// The WhatsApp reminder for what [st] owes.
String reminderFor(String lang, String club, FeeStatus st) {
  final name = st.member.name.split(' ').first;
  final args = <String, Object>{'name': name, 'club': club, 'amt': pkr(st.owed)};
  final kinds = [st.admissionDue, st.weeksOwed > 0, st.monthsOwed > 0].where((k) => k).length;
  if (kinds > 1) return translate(lang, 'reminder_fees', args);
  if (st.admissionDue) return translate(lang, 'reminder_admission', args);
  if (st.weeksOwed > 0) {
    if (st.weeksOwed == 1) return translate(lang, 'reminder_week', args);
    return translate(lang, 'reminder_weeks', {
      ...args,
      'n': st.weeksOwed,
      'date': feeShortDay(lang, st.weeksOwedSince!),
    });
  }
  return translate(lang, 'reminder_text', {...args, 'month': monthsText(lang, st.monthsUnpaid)});
}

/// The ledger category and amount to suggest when [st] pays now.
(String, int) suggestedPayment(FeeStatus st) {
  if (st.admissionDue) return (kAdmissionFee, st.admissionOwed);
  if (st.weeksOwed > 0) return (kWeeklyFee, st.weeklyOwed);
  if (st.monthsOwed > 0) return (kMonthlyFee, st.monthlyOwed ~/ st.monthsOwed);
  final cur = st.current;
  if (cur.period == FeePeriod.weekly) return (kWeeklyFee, cur.amount);
  return (kMonthlyFee, cur.period == FeePeriod.monthly ? cur.amount : 0);
}

/// Opens a new money-in entry for what [m] owes.
void recordPayment(BuildContext context, Member m, FeeStatus st) {
  final (category, amount) = suggestedPayment(st);
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => AddEntryScreen(
        direction: Direction.inflow,
        memberId: m.id,
        category: category,
        amount: amount > 0 ? amount : null,
      ),
    ),
  );
}

void remindOnWhatsApp(AppState s, FeeStatus st) =>
    ExportService.whatsapp(reminderFor(s.lang, s.club.name, st), phone: st.member.phone);

// ----------------------------------------------------------------- badges

/// The member's fee badge: ADMISSION DUE, OVERDUE, DUE, PAID or NO FEE.
Widget feeBadge(BuildContext context, Member m, FeeStatus st) {
  if (!m.active) return StatusBadge(context.tr('inactive').toUpperCase(), BadgeKind.voided);
  if (st.admissionDue) return StatusBadge(context.tr('admission_due_badge'), BadgeKind.due);
  if (st.owes) {
    return StatusBadge(context.tr(st.overdue ? 'overdue' : 'due'), st.overdue ? BadgeKind.over : BadgeKind.due);
  }
  if (!st.current.paying) return StatusBadge(context.tr('no_fee_badge'), BadgeKind.voided);
  return StatusBadge(context.tr('paid'), BadgeKind.paid);
}

// ------------------------------------------------------------ status card

/// The top card on a member's profile: do they owe anything?
class FeeStateCard extends StatelessWidget {
  final Member member;
  final FeeStatus status;
  const FeeStateCard({super.key, required this.member, required this.status});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final lang = s.lang, st = status;
    final cur = st.current;

    Widget card({
      required Color bg,
      required Color line,
      required Color ink,
      required String label,
      required Widget badge,
      String? big,
      String? sub,
      bool actions = false,
    }) => Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(R.card),
        border: Border.all(color: line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(label.toUpperCase(), style: T.inter(12, 600, ink).copyWith(letterSpacing: 0.6))),
              badge,
            ],
          ),
          if (big != null) ...[
            const SizedBox(height: 6),
            Text(big, style: T.grotesk(big.length > 14 ? 22 : 26, 700, C.ink)),
          ],
          if (sub != null && sub.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(sub, style: T.inter(13, 400, const Color(0xFF43534D))),
          ],
          if (actions) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    icon: const Icon(Icons.check_circle_outline, size: 20),
                    label: Text(context.tr('mark_paid'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    onPressed: () => recordPayment(context, member, st),
                  ),
                ),
                if (member.phone.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1B7F47),
                        minimumSize: const Size(0, 44),
                      ),
                      icon: const Icon(Icons.chat_outlined, size: 20),
                      label: Text(context.tr('remind'), maxLines: 1, overflow: TextOverflow.ellipsis),
                      onPressed: () => remindOnWhatsApp(s, st),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );

    if (!member.active) {
      return card(
        bg: C.voidBg,
        line: C.voidBg,
        ink: C.muted,
        label: context.tr('inactive'),
        badge: StatusBadge(context.tr('inactive').toUpperCase(), BadgeKind.voided),
        sub: context.tr('inactive_no_fees'),
      );
    }

    if (st.admissionDue) {
      return card(
        bg: C.dueCardBg,
        line: C.dueCardLine,
        ink: C.dueFg,
        label: context.tr('admission_fee_due'),
        badge: StatusBadge(context.tr('due'), BadgeKind.due),
        big: 'PKR ${pkr(st.admissionOwed)}',
        sub: switch (cur.period) {
          _ when !cur.paying => null,
          FeePeriod.weekly => context.tr('weekly_after_admission', {'amt': pkr(cur.amount)}),
          _ => context.tr('monthly_after_admission', {'amt': pkr(cur.amount)}),
        },
        actions: true,
      );
    }

    if (st.owes) {
      final lines = <String>[
        if (st.weeksOwed > 0)
          st.paidTill == null
              ? context.tr('weeks_unpaid_since', {'n': st.weeksOwed, 'date': feeShortDay(lang, st.weeksOwedSince!)})
              : st.weeksOwed == 1
              ? context.tr('paid_till_this_week', {'date': feeDay(lang, st.paidTill!)})
              : context.tr('paid_till_weeks', {'date': feeDay(lang, st.paidTill!), 'n': st.weeksOwed}),
        if (st.monthsOwed > 0) context.tr('not_paid_for', {'months': monthsText(lang, st.monthsUnpaid)}),
      ];
      return card(
        bg: st.overdue ? const Color(0xFFFFF4F3) : C.dueCardBg,
        line: st.overdue ? const Color(0xFFF0B4B1) : C.dueCardLine,
        ink: st.overdue ? C.overFg : C.dueFg,
        label: st.weeksOwed > 1
            ? context.tr('owes_n_weeks', {'n': st.weeksOwed})
            : st.monthsOwed > 1
            ? context.tr('owes_n_months', {'n': st.monthsOwed})
            : context.tr('owes_label'),
        badge: StatusBadge(context.tr(st.overdue ? 'overdue' : 'due'), st.overdue ? BadgeKind.over : BadgeKind.due),
        big: 'PKR ${pkr(st.owed)}',
        sub: lines.join(' '),
        actions: true,
      );
    }

    if (!cur.paying) {
      return card(
        bg: C.voidBg,
        line: C.voidBg,
        ink: C.muted,
        label: context.tr('no_fee'),
        badge: StatusBadge(context.tr('no_fee_badge'), BadgeKind.voided),
        sub: context.tr('no_fee_sub'),
      );
    }

    final start = st.currentStart;
    if (start != null && start.isAfter(st.today)) {
      return card(
        bg: C.paidBg,
        line: C.paidBg,
        ink: C.paidFg,
        label: context.tr('nothing_owed'),
        badge: StatusBadge(context.tr('paid'), BadgeKind.paid),
        sub: context.tr('fee_starts_sentence', {'plan': planLabel(lang, cur), 'date': feeDay(lang, start)}),
      );
    }

    if (cur.period == FeePeriod.weekly) {
      return card(
        bg: C.paidBg,
        line: C.paidBg,
        ink: C.paidFg,
        label: context.tr('all_paid'),
        badge: StatusBadge(context.tr('paid'), BadgeKind.paid),
        big: st.paidTill == null ? null : context.tr('paid_till_big', {'date': feeDay(lang, st.paidTill!)}),
        sub: st.nextDue == null
            ? null
            : context.tr('next_due', {'amt': pkr(cur.amount), 'date': feeDay(lang, st.nextDue!)}),
      );
    }

    return card(
      bg: C.paidBg,
      line: C.paidBg,
      ink: C.paidFg,
      label: context.tr('paid_for', {'month': feeMonth(lang, st.today)}),
      badge: StatusBadge(context.tr('paid'), BadgeKind.paid),
    );
  }
}

// --------------------------------------------------------------- plan card

/// Admission and the regular fee, with Change for the owner, and a change
/// that is coming up.
class FeePlanCard extends StatelessWidget {
  final Member member;
  final FeeStatus status;
  const FeePlanCard({super.key, required this.member, required this.status});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final lang = s.lang, st = status, m = member;
    final owner = s.canEditFees;
    final cur = st.current, start = st.currentStart;
    final up = st.upcoming, upStart = st.upcomingStart;

    Widget row(String title, String sub, {Widget? trailing, VoidCallback? onTap}) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: T.title),
                  if (sub.isNotEmpty) Text(sub, style: T.sub),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );

    String planSub(FeePlan p, DateTime? from) {
      if (from == null) return context.tr('starts_when_admission_paid');
      final since = context.tr('since', {'date': feeShortDay(lang, from, st.today)});
      return switch (p.period) {
        _ when !p.paying => since,
        FeePeriod.weekly => '${context.tr('due_every', {'day': feeWeekday(lang, from)})} · $since',
        _ => '${context.tr('due_on_first')} · $since',
      };
    }

    // Admission can't be added once the fee has begun: it would pause it.
    final admissionRow = m.admissionFee <= 0
        ? row(context.tr('no_admission_fee'), '')
        : m.admissionWaived
        ? row(
            context.tr('admission_amt', {'amt': pkr(m.admissionFee)}),
            context.tr('admission_waived'),
            trailing: StatusBadge(context.tr('waived_badge'), BadgeKind.voided),
            onTap: owner ? () => showAppSheet(context, AdmissionSheet(member: m)) : null,
          )
        : st.admissionDue
        ? row(
            context.tr('admission_amt', {'amt': pkr(m.admissionFee)}),
            st.admissionPaid > 0
                ? context.tr('admission_part_paid', {'paid': pkr(st.admissionPaid), 'left': pkr(st.admissionOwed)})
                : context.tr('not_paid_yet'),
            trailing: StatusBadge(context.tr('due'), BadgeKind.due),
            onTap: owner ? () => showAppSheet(context, AdmissionSheet(member: m)) : null,
          )
        : row(
            context.tr('admission_amt', {'amt': pkr(m.admissionFee)}),
            context.tr('paid_on', {'date': feeShortDay(lang, st.admissionPaidOn ?? st.today)}),
            trailing: StatusBadge(context.tr('paid'), BadgeKind.paid),
          );

    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: SectionLabel(context.tr('fee_plan'))),
              if (owner && m.active)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () => showAppSheet(context, ChangeFeeSheet(member: m)),
                  child: Text(context.tr('change')),
                ),
            ],
          ),
          row(planLabel(lang, cur), planSub(cur, start)),
          if (up != null && upStart != null)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 4),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF3FD),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFC9D8F6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      context.tr('change_coming', {
                        'date': feeDay(lang, upStart),
                        'plan': planLabel(lang, up),
                        'every': up.period == FeePeriod.weekly && up.paying
                            ? context.tr('change_every', {'day': feeWeekday(lang, upStart)})
                            : '',
                      }),
                      style: T.inter(13, 500, const Color(0xFF1C3B7A)),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          up.setOn == null ? '' : context.tr('set_on', {'date': feeShortDay(lang, up.setOn!)}),
                          style: T.inter(12, 400, const Color(0xFF1C3B7A)),
                        ),
                      ),
                      if (owner)
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: const Color(0xFF1F4FA8),
                            minimumSize: const Size(48, 40),
                          ),
                          onPressed: () async {
                            final ok = await confirmDialog(
                              context,
                              title: context.trr('cancel_change_q'),
                              body: context.trr('cancel_change_body', {'plan': planLabel(lang, cur)}),
                              yes: context.trr('cancel_change'),
                              no: context.trr('keep_it'),
                            );
                            if (ok) await s.cancelFeeChange(m);
                          },
                          child: Text(context.tr('cancel_change')),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          const Divider(height: 1, color: C.line),
          admissionRow,
        ],
      ),
    );
  }
}

/// Every plan the member has been on, newest first.
class FeeHistoryCard extends StatelessWidget {
  final Member member;
  final FeeStatus status;
  const FeeHistoryCard({super.key, required this.member, required this.status});

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    final st = status;
    final rows = <(String, String)>[];
    final ci = st.currentIndex;
    for (var i = ci; i >= 0; i--) {
      final s = st.starts[i];
      if (s == null) continue;
      DateTime? next;
      for (var j = i + 1; j < st.starts.length; j++) {
        if (st.starts[j] != null) {
          next = st.starts[j];
          break;
        }
      }
      if (next != null && !next.isAfter(s)) continue; // replaced on the day it started
      final range = i == ci
          ? context.tr('range_now', {'from': feeShortDay(lang, s, st.today)})
          : context.tr('range', {
              'from': feeShortDay(lang, s, st.today),
              'to': feeShortDay(lang, addDays(next!, -1), st.today),
            });
      rows.add((planLabel(lang, member.plans[i]), range));
    }
    if (rows.length < 2) return const SizedBox.shrink();
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.history, size: 16, color: C.muted),
              const SizedBox(width: 6),
              SectionLabel(context.tr('fee_history')),
            ],
          ),
          for (final (title, sub) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: T.inter(15, 500, C.ink)),
                  Text(sub, style: T.sub),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ change sheet

enum _Start { usual, today, picked }

/// The owner changes what a member pays and from when. The note at the
/// bottom says what will happen, in words.
class ChangeFeeSheet extends StatefulWidget {
  final Member member;
  const ChangeFeeSheet({super.key, required this.member});
  @override
  State<ChangeFeeSheet> createState() => _ChangeFeeSheetState();
}

class _ChangeFeeSheetState extends State<ChangeFeeSheet> {
  late final AppState s = context.read<AppState>();
  late final FeeStatus st = s.feeStatusOf(widget.member);
  late FeePeriod period = (st.upcoming ?? st.current).period;
  late final amount = TextEditingController(text: _amountFor(period));
  _Start start = _Start.usual;
  DateTime? picked;
  bool tried = false;

  String _amountFor(FeePeriod p) {
    final now = st.upcoming ?? st.current;
    final v = p == now.period ? now.amount : s.club.feeFor(p);
    return v > 0 ? '$v' : '';
  }

  int get _amount => int.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0;
  bool get _begun => st.feesBegin != null;
  DateTime get _usual => defaultChangeStart(st, period);
  DateTime get _from => switch (start) {
    _Start.usual => _usual,
    _Start.today => st.today,
    _Start.picked => picked ?? _usual,
  };

  @override
  Widget build(BuildContext context) {
    final lang = s.lang;
    final m = widget.member;
    final first = m.name.split(' ').first;
    final usual = _usual;
    final showUsual = usual.isAfter(st.today);
    final amountErr = tried && period != FeePeriod.none && _amount <= 0;
    if (!showUsual && start == _Start.usual) start = _Start.today;

    String usualSmall() {
      final cur = st.current;
      if (usual.day == 1 && cur.period == FeePeriod.monthly) {
        return context.tr('after_month', {'month': feeMonth(lang, addDays(usual, -1))});
      }
      if (usual.day == 1 && period == FeePeriod.monthly) return context.tr('next_month');
      return context.tr('after_this_week');
    }

    String usualBig() => usual.day == 1 && period == FeePeriod.monthly ? feeMonth(lang, usual) : feeDay(lang, usual);

    Widget startChip(_Start v, String big, String small, {Widget? icon, VoidCallback? onTap}) {
      final on = start == v;
      return Material(
        color: on ? C.g700 : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: on ? C.g700 : C.inputBorder),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap ?? () => setState(() => start = v),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[icon, const SizedBox(width: 4)],
                    Text(big, style: T.inter(14, 600, on ? Colors.white : C.ink)),
                  ],
                ),
                Text(small, style: T.inter(12, 400, on ? C.tabInactive : C.muted)),
              ],
            ),
          ),
        ),
      );
    }

    // What will happen, in words.
    final from = _from;
    final lines = <String>[];
    var warn = false;
    final amt = pkr(_amount);
    if (!_begun) {
      lines.add(switch (period) {
        FeePeriod.weekly => context.tr('pv_weekly_after_admission', {'amt': amt}),
        FeePeriod.monthly => context.tr('pv_monthly_after_admission', {'amt': amt}),
        FeePeriod.none => context.tr('pv_none_after_admission', {'name': first}),
      });
    } else {
      final cur = st.current;
      if (cur.period == FeePeriod.monthly &&
          cur.paying &&
          period != FeePeriod.monthly &&
          !from.isBefore(monthOf(st.today)) &&
          from.isBefore(nextMonthOf(st.today))) {
        if (st.paidThisMonth && period == FeePeriod.weekly) {
          warn = true;
          lines.add(
            context.tr('pv_overlap_month', {'name': first, 'amt': pkr(cur.amount), 'month': feeMonth(lang, st.today)}),
          );
        } else if (!st.paidThisMonth) {
          lines.add(context.tr('pv_month_dropped', {'month': feeMonth(lang, st.today)}));
        }
      }
      if (cur.period == FeePeriod.weekly &&
          cur.paying &&
          period == FeePeriod.monthly &&
          st.paidTill != null &&
          !st.paidTill!.isBefore(from)) {
        warn = true;
        lines.add(context.tr('pv_overlap_weeks', {'name': first, 'date': feeShortDay(lang, st.paidTill!)}));
      }
      if (usual.day == 1 &&
          cur.period == FeePeriod.monthly &&
          !from.isBefore(usual) &&
          cur.paying &&
          period != FeePeriod.monthly) {
        lines.add(
          context.tr(st.paidThisMonth ? 'pv_month_stays_paid' : 'pv_month_stays', {'month': feeMonth(lang, st.today)}),
        );
      }
      lines.add(switch (period) {
        FeePeriod.weekly => context.tr('pv_weekly', {
          'amt': amt,
          'date': feeDay(lang, from),
          'day': feeWeekday(lang, from),
        }),
        FeePeriod.monthly =>
          from.day == 1
              ? context.tr('pv_monthly_month', {'name': first, 'amt': amt, 'month': feeMonth(lang, from)})
              : context.tr('pv_monthly_date', {'name': first, 'amt': amt, 'date': feeDay(lang, from)}),
        FeePeriod.none => context.tr('pv_none', {'name': first, 'date': feeDay(lang, from)}),
      });
      final regular = st.weeklyOwed + st.monthlyOwed;
      if (regular > 0) lines.add(context.tr('pv_owed_stays', {'amt': pkr(regular)}));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(context.tr('change_fee_of', {'name': first}), style: T.h2),
          const SizedBox(height: 12),
          Segmented(
            options: [context.tr('fee_monthly'), context.tr('fee_weekly'), context.tr('no_fee')],
            index: period.index,
            onChanged: (i) => setState(() {
              period = FeePeriod.values[i];
              amount.text = _amountFor(period);
            }),
          ),
          if (period != FeePeriod.none) ...[
            const SizedBox(height: 12),
            FieldBlock(
              label: context.tr('amount'),
              child: TextField(
                key: const Key('fee_amount'),
                controller: amount,
                keyboardType: TextInputType.number,
                style: T.grotesk(20, 700, C.ink),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixText: 'PKR ',
                  suffixText: context.tr(period == FeePeriod.weekly ? 'per_week' : 'per_month'),
                  errorText: amountErr
                      ? context.tr(period == FeePeriod.weekly ? 'weekly_fee_error' : 'monthly_fee_error')
                      : null,
                ),
              ),
            ),
          ],
          if (_begun) ...[
            const SizedBox(height: 12),
            Text(context.tr('starts'), style: T.inter(14, 600, C.ink)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (showUsual) startChip(_Start.usual, usualBig(), usualSmall()),
                startChip(_Start.today, context.tr('today'), feeDay(lang, st.today)),
                startChip(
                  _Start.picked,
                  picked == null ? context.tr('pick_date') : feeDay(lang, picked!),
                  picked == null ? '' : context.tr('picked'),
                  icon: Icon(Icons.calendar_today, size: 16, color: start == _Start.picked ? Colors.white : C.ink),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: picked ?? usual,
                      firstDate: DateTime(st.today.year, st.today.month - 1, 1),
                      lastDate: DateTime(st.today.year + 1, st.today.month, st.today.day),
                    );
                    if (d != null) {
                      setState(() {
                        picked = d;
                        start = _Start.picked;
                      });
                    }
                  },
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          _Note(text: lines.join(' '), warn: warn),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              setState(() => tried = true);
              if (period != FeePeriod.none && _amount <= 0) return;
              final nav = Navigator.of(context);
              await s.changeFeePlan(
                m,
                FeePlan(
                  period,
                  period == FeePeriod.none ? 0 : _amount,
                  from: _begun ? _from : null,
                  setOn: DateTime.now(),
                ),
              );
              nav.pop();
            },
            child: Text(context.tr('save_change')),
          ),
        ],
      ),
    );
  }
}

/// A tinted line that explains: green-grey for information, amber to warn.
class _Note extends StatelessWidget {
  final String text;
  final bool warn;
  const _Note({required this.text, this.warn = false});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    decoration: BoxDecoration(color: warn ? C.dueBg : C.g50, borderRadius: BorderRadius.circular(10)),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          warn ? Icons.warning_amber_rounded : Icons.info_outline,
          size: 18,
          color: warn ? const Color(0xFF5C3600) : C.g900,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: T.inter(13, 400, warn ? const Color(0xFF5C3600) : C.g900).copyWith(height: 1.35)),
        ),
      ],
    ),
  );
}

/// A note shown on fee screens.
Widget feeNote(String text, {bool warn = false}) => _Note(text: text, warn: warn);

// --------------------------------------------------------- admission sheet

/// The owner changes a member's admission fee before it is paid, or
/// waives it.
class AdmissionSheet extends StatefulWidget {
  final Member member;
  const AdmissionSheet({super.key, required this.member});
  @override
  State<AdmissionSheet> createState() => _AdmissionSheetState();
}

class _AdmissionSheetState extends State<AdmissionSheet> {
  late final AppState s = context.read<AppState>();
  late final amount = TextEditingController(
    text: '${widget.member.admissionFee > 0 ? widget.member.admissionFee : s.club.admissionFee}',
  );
  late bool waived = widget.member.admissionWaived;

  int get _amount => int.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0;

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final first = m.name.split(' ').first;
    final st = s.feeStatusOf(m);
    final cur = st.current;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(context.tr('admission_of', {'name': first}), style: T.h2),
          const SizedBox(height: 12),
          FieldBlock(
            label: context.tr('amount'),
            child: TextField(
              key: const Key('admission_amount'),
              controller: amount,
              enabled: !waived,
              keyboardType: TextInputType.number,
              style: T.grotesk(20, 700, waived ? C.muted : C.ink),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixText: 'PKR ',
                helperText: s.club.admissionFee > 0 && _amount != s.club.admissionFee
                    ? context.tr('club_admission_is', {'amt': pkr(s.club.admissionFee)})
                    : null,
                helperMaxLines: 2,
              ),
            ),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('waive_admission'), style: T.title),
            subtitle: Text(context.tr('waive_sub', {'name': first}), style: T.sub),
            value: waived,
            onChanged: withTick((v) => setState(() => waived = v)),
          ),
          const SizedBox(height: 8),
          _Note(
            text: !cur.paying
                ? context.tr('admission_note_no_fee')
                : context.tr(cur.period == FeePeriod.weekly ? 'admission_note_weekly' : 'admission_note_monthly', {
                    'amt': pkr(cur.amount),
                  }),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () async {
              final nav = Navigator.of(context);
              await s.setAdmission(m, waived ? m.admissionFee : _amount, waived);
              nav.pop();
            },
            child: Text(context.tr('save')),
          ),
        ],
      ),
    );
  }
}
