import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import 'add_entry_screen.dart';

class DuesScreen extends StatefulWidget {
  const DuesScreen({super.key});
  @override
  State<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends State<DuesScreen> {
  final Set<String> unselected = {};
  late DateTime month;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    month = DateTime(n.year, n.month, 1);
  }

  String _text(AppState s, DueRow d) => translate(s.lang, 'reminder_text', {
        'name': d.member.name.split(' ').first,
        'club': s.club.name,
        'amt': pkr(d.owed),
        'month': DateFormat.MMMM(s.lang).format(month),
      });

  Future<void> _remind(AppState s, List<DueRow> rows) async {
    // WhatsApp opens one chat at a time, so step through the list.
    await showAppSheet(context, _ReminderSheet(rows: rows, textFor: (d) => _text(s, d)));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final dues = s.duesFor(month);
    final active = s.data.members.where((m) => m.active && m.monthlyFee > 0).length;
    final paid = active - dues.length;
    final collected = s.collectedFees(month);
    final expected = s.expectedFees(month);
    final selected = dues.where((d) => !unselected.contains(d.member.id)).toList();
    final monthName = DateFormat.MMMM(s.lang).format(month);

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('month_dues', {'month': monthName}))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: SectionLabel(context.tr('collected'))),
              Text(context.tr('paid_count', {'a': paid, 'b': active}), style: T.sub),
            ]),
            const SizedBox(height: 8),
            Text.rich(TextSpan(children: [
              TextSpan(text: 'PKR ${pkr(collected)} ', style: T.big),
              TextSpan(text: '${context.tr('of')} ${pkr(expected)}', style: T.sub.copyWith(fontSize: 15)),
            ])),
            const SizedBox(height: 8),
            ProgressBar(expected == 0 ? 0 : collected / expected),
          ]),
        ),
        const SizedBox(height: 12),
        SectionLabel(context.tr('not_paid', {'n': dues.length})),
        const SizedBox(height: 8),
        if (dues.isNotEmpty)
          ListGroup(children: [
            for (final d in dues)
              ListRow(
                leading: Checkbox(
                  value: !unselected.contains(d.member.id),
                  onChanged: (v) => setState(() =>
                      v == true ? unselected.remove(d.member.id) : unselected.add(d.member.id)),
                ),
                title: d.member.name,
                subtitle: d.unpaidMonths > 1
                    ? '${pkr(d.owed)} · ${d.unpaidMonths} ${context.tr('months')}'
                    : pkr(d.owed),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  StatusBadge(context.tr(d.overdue ? 'overdue' : 'due'),
                      d.overdue ? BadgeKind.over : BadgeKind.due),
                  AppMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'paid') {
                        Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => AddEntryScreen(
                                      direction: Direction.inflow,
                                      memberId: d.member.id,
                                      category: 'Monthly fee',
                                      amount: d.member.monthlyFee,
                                    )));
                      } else {
                        ExportService.whatsapp(_text(s, d), phone: d.member.phone);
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
              title: context.tr('paid_count', {'a': paid, 'b': active}),
              subtitle: ''),
        const SizedBox(height: 16),
        if (dues.isNotEmpty)
          FilledButton.icon(
            icon: const Icon(Icons.send),
            onPressed: selected.isEmpty ? null : () => _remind(s, selected),
            label: Text(context.tr('remind_n', {'n': selected.length})),
          ),
        const SizedBox(height: 12),
        InkWell(
          onTap: () => requirePro(context, 'auto_reminders'),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(child: Text(context.tr('auto_reminders'), style: T.sub, textAlign: TextAlign.center)),
            const SizedBox(width: 6),
            const StatusBadge.pro(),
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
