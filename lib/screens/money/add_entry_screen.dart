import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/tap_guard.dart';

class AddEntryScreen extends StatefulWidget {
  final Direction? direction;
  final String? memberId;
  final String? category;
  final int? amount;
  const AddEntryScreen({super.key, this.direction, this.memberId, this.category, this.amount});
  @override
  State<AddEntryScreen> createState() => _AddEntryScreenState();
}

class _AddEntryScreenState extends State<AddEntryScreen> {
  late Direction dir = widget.direction ?? Direction.inflow;
  late PartyType party = widget.memberId != null ? PartyType.member : PartyType.member;
  late String? memberId = widget.memberId;
  late String category = widget.category ?? 'Monthly fee';
  String method = 'Cash';
  DateTime date = DateTime.now();
  String? goalId;
  final amount = TextEditingController();
  final name = TextEditingController();
  final note = TextEditingController();
  bool tried = false;

  @override
  void initState() {
    super.initState();
    if (widget.amount != null) amount.text = '${widget.amount}';
  }

  int get _amount => int.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0;

  void _setDir(Direction d) => setState(() {
        dir = d;
        if (d == Direction.outflow) {
          party = PartyType.vendor;
          category = expenseCategories.first;
        } else {
          party = PartyType.member;
          category = incomeCategories.first;
        }
      });

  void _setParty(PartyType p) => setState(() {
        party = p;
        if (dir == Direction.inflow) {
          category = switch (p) {
            PartyType.donor => 'Donation',
            PartyType.sponsor => 'Sponsorship',
            _ => 'Monthly fee',
          };
        }
      });

  /// Made once per screen, so saving twice can only update the same entry.
  late final String _id = newId();

  Future<void> _save() => once(this, _doSave);

  Future<void> _doSave() async {
    setState(() => tried = true);
    final s = context.read<AppState>();
    final m = s.member(memberId);
    final partyName = party == PartyType.member ? (m?.name ?? '') : name.text.trim();
    if (_amount <= 0 || partyName.isEmpty) return;
    final e = MoneyEntry(
      id: _id,
      direction: dir,
      amount: _amount,
      partyType: party,
      memberId: party == PartyType.member ? memberId : null,
      partyName: partyName,
      category: category,
      method: method,
      note: note.text.trim(),
      date: date,
      fundGoalId: goalId,
    );
    await s.saveEntry(e);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(
      content: Text(translate(s.lang, 'entry_saved')),
      action: SnackBarAction(
        label: translate(s.lang, 'undo'),
        onPressed: () => s.voidEntry(e, 'Undone right after saving'),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final members = s.data.members.where((m) => m.active).toList();
    final isIn = dir == Direction.inflow;
    final cats = isIn ? incomeCategories : expenseCategories;
    final amountErr = tried && _amount <= 0;
    final nameErr = tried &&
        ((party == PartyType.member && memberId == null) ||
            (party != PartyType.member && name.text.trim().isEmpty));

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('new_entry'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Segmented(
          options: ['+ ${context.tr('money_in')}', '− ${context.tr('money_out')}'],
          index: isIn ? 0 : 1,
          onChanged: (i) => _setDir(i == 0 ? Direction.inflow : Direction.outflow),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('amount_pkr'),
          child: TextField(
            controller: amount,
            keyboardType: TextInputType.number,
            style: T.grotesk(22, 700, C.ink),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixText: 'PKR ',
              errorText: amountErr ? context.tr('amount_error') : null,
            ),
          ),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr(isIn ? 'from' : 'paid_to'),
          child: ChoiceChips<PartyType>(
            value: party,
            onChanged: _setParty,
            options: isIn
                ? [
                    (PartyType.member, context.tr('member')),
                    (PartyType.donor, context.tr('donor')),
                    (PartyType.sponsor, context.tr('sponsor')),
                  ]
                : [
                    (PartyType.vendor, context.tr('vendor')),
                    (PartyType.member, context.tr('member')),
                    (PartyType.other, context.tr('none')),
                  ],
          ),
        ),
        const SizedBox(height: 16),
        if (party == PartyType.member)
          FieldBlock(
            label: context.tr('member'),
            child: DropdownButtonFormField<String>(
              initialValue: memberId,
              isExpanded: true,
              decoration: InputDecoration(errorText: nameErr ? context.tr('name_error') : null),
              items: [
                for (final m in members) DropdownMenuItem(value: m.id, child: Text(m.name)),
              ],
              onChanged: (v) => setState(() {
                memberId = v;
                final m = s.member(v);
                if (m != null && amount.text.isEmpty && category == 'Monthly fee') {
                  amount.text = '${m.monthlyFee}';
                }
              }),
            ),
          )
        else
          FieldBlock(
            label: context.tr('name'),
            child: TextField(
              controller: name,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(errorText: nameErr ? context.tr('name_error') : null),
            ),
          ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('category'),
          child: ChoiceChips<String>(
            value: category,
            onChanged: (v) => setState(() => category = v),
            options: [for (final c in cats) (c, c)],
          ),
        ),
        const SizedBox(height: 16),
        FieldBlock(
          label: context.tr('paid_by'),
          child: ChoiceChips<String>(
            value: method,
            onChanged: (v) => setState(() => method = v),
            options: [for (final c in paymentMethods) (c, c)],
          ),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: FieldBlock(
              label: context.tr('date'),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: C.ink,
                  side: const BorderSide(color: C.inputBorder, width: 1.5),
                  alignment: AlignmentDirectional.centerStart,
                ),
                icon: const Icon(Icons.calendar_today, size: 18),
                label: Text(DateFormat.yMMMd(s.lang).format(date), style: T.body),
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                  );
                  if (d != null) setState(() => date = d);
                },
              ),
            ),
          ),
        ]),
        if (isIn && s.data.goals.isNotEmpty) ...[
          const SizedBox(height: 16),
          FieldBlock(
            label: context.tr('fund_goal'),
            child: ChoiceChips<String?>(
              value: goalId,
              onChanged: (v) => setState(() => goalId = v),
              options: [
                (null, context.tr('none')),
                for (final g in s.data.goals) (g.id, g.title),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        FieldBlock(label: context.tr('note'), child: TextField(controller: note)),
        const SizedBox(height: 24),
        FilledButton(onPressed: _save, child: Text(context.tr('save_entry'))),
      ]),
    );
  }
}
