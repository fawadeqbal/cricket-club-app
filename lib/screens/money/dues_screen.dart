import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import 'fee_ui.dart';
import 'members_screen.dart';
import '../../widgets/touch.dart' show withTick;

class DuesScreen extends StatefulWidget {
  const DuesScreen({super.key});
  @override
  State<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends State<DuesScreen> {
  final Set<String> unselected = {};
  int filter = 0;
  late DateTime month;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    month = DateTime(n.year, n.month, 1);
  }

  Future<void> _remind(AppState s, List<DueRow> rows) async {
    // WhatsApp opens one chat at a time, so step through the list.
    await showAppSheet(
        context, _ReminderSheet(rows: rows, textFor: (d) => reminderFor(s.lang, s.club.name, d.status)));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final dues = s.duesFor(month);
    final payers = s.payingMembers(month);
    final paid = (payers - dues.length).clamp(0, payers);
    final collected = s.collectedFees(month);
    final owed = dues.fold<int>(0, (a, d) => a + d.owed);
    final monthName = DateFormat.MMMM(s.lang).format(month);
    final monthly = dues.where((d) => d.status.monthsOwed > 0).toList();
    final weekly = dues.where((d) => d.status.weeksOwed > 0).toList();
    final admission = dues.where((d) => d.status.admissionDue).toList();
    final shown = switch (filter) {
      1 => monthly,
      2 => weekly,
      3 => admission,
      _ => dues,
    };
    final selected = shown.where((d) => !unselected.contains(d.member.id)).toList();

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('dues'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: SectionLabel(context.tr('collected_in', {'month': monthName}))),
              Text(context.tr('paid_count', {'a': paid, 'b': payers}), style: T.sub),
            ]),
            const SizedBox(height: 8),
            Text('PKR ${pkr(collected)}', style: T.big),
            const SizedBox(height: 8),
            ProgressBar(collected + owed == 0 ? 0 : collected / (collected + owed)),
            const SizedBox(height: 8),
            Text(
              dues.isEmpty
                  ? context.tr('nothing_owed_now')
                  : context.tr('still_owed', {'amt': pkr(owed), 'n': dues.length}),
              style: T.sub,
            ),
          ]),
        ),
        const SizedBox(height: 12),
        if (dues.isNotEmpty) ...[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final (i, label, n) in [
                (0, context.tr('all'), dues.length),
                (1, context.tr('fee_monthly'), monthly.length),
                (2, context.tr('fee_weekly'), weekly.length),
                (3, context.tr('admission'), admission.length),
              ])
                if (i == 0 || n > 0)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: AppChip(label: '$label $n', selected: filter == i, onTap: () => setState(() => filter = i)),
                  ),
            ]),
          ),
          const SizedBox(height: 12),
        ],
        if (shown.isNotEmpty)
          ListGroup(children: [
            for (final d in shown)
              ListRow(
                leading: Checkbox(
                  value: !unselected.contains(d.member.id),
                  onChanged: withTick((v) => setState(() =>
                      v == true ? unselected.remove(d.member.id) : unselected.add(d.member.id))),
                ),
                title: d.member.name,
                subtitle: duesLine(s.lang, d.status),
                onTap: () => Navigator.push(
                    context, MaterialPageRoute(builder: (_) => MemberProfileScreen(memberId: d.member.id))),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  d.status.admissionDue
                      ? StatusBadge(context.tr('admission_badge'), BadgeKind.due)
                      : StatusBadge(context.tr(d.overdue ? 'overdue' : 'due'),
                          d.overdue ? BadgeKind.over : BadgeKind.due),
                  AppMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'paid') {
                        recordPayment(context, d.member, d.status);
                      } else {
                        remindOnWhatsApp(s, d.status);
                      }
                    },
                    items: [
                      AppMenuItem(value: 'paid', icon: Icons.check_circle_outline, label: context.tr('mark_paid')),
                      AppMenuItem(value: 'wa', icon: Icons.chat_outlined, label: context.tr('send_whatsapp')),
                    ],
                  ),
                ]),
              )
          ])
        else
          EmptyState(
              icon: Icons.check_circle_outline,
              title: context.tr('paid_count', {'a': paid, 'b': payers}),
              subtitle: ''),
        const SizedBox(height: 16),
        if (shown.isNotEmpty)
          FilledButton.icon(
            icon: const Icon(Icons.send),
            onPressed: selected.isEmpty ? null : () => _remind(s, selected),
            label: Text(context.tr('remind_n_whatsapp', {'n': selected.length})),
          ),
        const SizedBox(height: 12),
        InkWell(
          onTap: () => requirePro(context, 'auto_reminders'),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: Text(context.tr('auto_reminders'), style: T.sub, textAlign: TextAlign.center)),
            const SizedBox(width: 6),
            const ProTag(feature: 'auto_reminders'),
          ]),
        ),
      ]),
    );
  }
}

class _ReminderSheet extends StatefulWidget {
  final List<DueRow> rows;
  final String Function(DueRow) textFor;
  const _ReminderSheet({required this.rows, required this.textFor});
  @override
  State<_ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends State<_ReminderSheet> {
  int i = 0;
  late final TextEditingController text = TextEditingController(text: widget.textFor(widget.rows.first));

  @override
  Widget build(BuildContext context) {
    final d = widget.rows[i];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${context.tr('reminder')} · ${i + 1}/${widget.rows.length}', style: T.h2),
        const SizedBox(height: 4),
        Text('${d.member.name} · ${d.member.phone}', style: T.sub),
        const SizedBox(height: 12),
        TextField(controller: text, maxLines: 5, minLines: 3),
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1B7F47)),
          icon: const Icon(Icons.chat),
          label: Text(context.tr('send_whatsapp')),
          onPressed: () async {
            await ExportService.whatsapp(text.text, phone: d.member.phone);
            if (!context.mounted) return;
            if (i + 1 < widget.rows.length) {
              setState(() {
                i++;
                text.text = widget.textFor(widget.rows[i]);
              });
            } else {
              Navigator.pop(context);
            }
          },
        ),
        TextButton(
          onPressed: () {
            if (i + 1 < widget.rows.length) {
              setState(() {
                i++;
                text.text = widget.textFor(widget.rows[i]);
              });
            } else {
              Navigator.pop(context);
            }
          },
          child: Text(context.tr('next')),
        ),
      ]),
    );
  }
}
