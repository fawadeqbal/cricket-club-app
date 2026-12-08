import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

class EntryDetailScreen extends StatelessWidget {
  final String entryId;
  const EntryDetailScreen({super.key, required this.entryId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final e = s.data.entries.firstWhere((x) => x.id == entryId);
    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(child: Text(k, style: T.sub)),
            Flexible(child: Text(v, style: T.title, textAlign: TextAlign.end)),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: Text(e.partyName)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: SectionLabel(context.tr(e.isIn ? 'money_in' : 'money_out'))),
              if (e.voided) StatusBadge(context.tr('void').toUpperCase(), BadgeKind.voided),
            ]),
            const SizedBox(height: 8),
            Text('PKR ${pkr(e.amount)}',
                style: T.big.copyWith(
                    color: e.voided ? C.muted : (e.isIn ? C.success : C.danger),
                    decoration: e.voided ? TextDecoration.lineThrough : null)),
            const Divider(height: 24),
            row(context.tr('name'), e.partyName),
            row(context.tr('category'), e.category),
            row(context.tr('paid_by'), e.method),
            row(context.tr('date'), DateFormat.yMMMd(s.lang).format(e.date)),
            if (e.note.isNotEmpty) row(context.tr('note'), e.note),
            if (e.voided && e.voidReason != null) row(context.tr('void_reason'), e.voidReason!),
          ]),
        ),
        const SizedBox(height: 16),
        if (!e.voided)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
                foregroundColor: C.danger, side: const BorderSide(color: C.danger, width: 1.5)),
            icon: const Icon(Icons.block),
            label: Text(context.tr('void')),
            onPressed: () async {
              final reason = TextEditingController();
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: Text(context.tr('void_entry')),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(context.tr('void_body'), style: T.sub),
                    const SizedBox(height: 12),
                    TextField(
                        controller: reason,
                        decoration: InputDecoration(hintText: context.tr('void_reason'))),
                  ]),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(context.tr('cancel'))),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: C.danger),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(context.tr('void')),
                    ),
                  ],
                ),
              );
              if (ok == true) await s.voidEntry(e, reason.text.trim());
            },
          ),
      ]),
    );
  }
}
