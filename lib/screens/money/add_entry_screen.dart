import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/fees.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import 'fee_ui.dart';
import '../../widgets/tap_guard.dart';

class AddEntryScreen extends StatefulWidget {
  final Direction? direction;
  final String? memberId;
  final String? category;
  final int? amount;

  /// An entry to change instead of a new one.
  final MoneyEntry? existing;
  const AddEntryScreen({super.key, this.direction, this.memberId, this.category, this.amount, this.existing});
  @override
  State<AddEntryScreen> createState() => _AddEntryScreenState();
}

class _AddEntryScreenState extends State<AddEntryScreen> {
  late Direction dir = widget.existing?.direction ?? widget.direction ?? Direction.inflow;
  late PartyType party = widget.existing?.partyType ?? PartyType.member;
  late String? memberId = widget.existing?.memberId ?? widget.memberId;
  late String category =
      widget.existing?.category ?? widget.category ?? _feeCategoryFor(widget.memberId) ?? kMonthlyFee;

  /// Picked by hand (or given): don't change it when the member changes.
  late bool categoryChosen = widget.category != null || widget.existing != null;
  late String method = widget.existing?.method ?? 'Cash';
  late DateTime date = widget.existing?.date ?? DateTime.now();
  late String? goalId = widget.existing?.fundGoalId;
  final amount = TextEditingController();
  final name = TextEditingController();
  final note = TextEditingController();
  bool tried = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      amount.text = '${e.amount}';
      if (e.partyType != PartyType.member) name.text = e.partyName;
      note.text = e.note;
    } else if (widget.amount != null) {
      amount.text = '${widget.amount}';
    } else if (widget.memberId != null && dir == Direction.inflow) {
      final s = context.read<AppState>();
      final m = s.member(widget.memberId);
      if (m != null) _suggestFor(s, m);
    }
  }

  int get _amount => int.tryParse(amount.text.replaceAll(',', '').trim()) ?? 0;

  /// The fee a member is most likely paying now: admission first, then
  /// their weekly or monthly fee.
  String? _feeCategoryFor(String? id) {
    final s = context.read<AppState>();
    final m = s.member(id);
    if (m == null) return null;
    return suggestedPayment(s.feeStatusOf(m)).$1;
  }

  /// Fills in the category and amount for [m]'s fee, unless set already.
  void _suggestFor(AppState s, Member m) {
    final (cat, amt) = suggestedPayment(s.feeStatusOf(m));
    if (!categoryChosen && feeCategories.contains(category)) category = cat;
    if (amount.text.isEmpty && feeCategories.contains(category)) {
      final st = s.feeStatusOf(m);
      final v = category == cat
          ? amt
          : switch (category) {
              kAdmissionFee => st.admissionOwed > 0 ? st.admissionOwed : m.admissionFee,
              kWeeklyFee => st.weeklyOwed > 0 ? st.weeklyOwed : st.current.amount,
              _ => st.monthsOwed > 0 ? st.monthlyOwed ~/ st.monthsOwed : st.current.amount,
            };
      if (v > 0) amount.text = '$v';
    }
  }

  /// What this payment covers, said before it is saved.
  String? _covers(AppState s) {
    final m = s.member(memberId);
    if (m == null || dir != Direction.inflow || party != PartyType.member || _amount <= 0) return null;
    final now = DateTime.now();
    final before = s.feeStatusOf(m, now);
    final name = m.name.split(' ').first;
    switch (category) {
      case kWeeklyFee:
        final after = afterPaying(m, s.data.entries, kWeeklyFee, _amount, now);
        final first = before.weeksOwedSince ?? before.nextDue;
        final till = after.paidTill;
        final weeks = first == null || till == null ? 0 : (till.difference(first).inDays + 1) ~/ 7;
        if (weeks <= 0) {
          return after.weeklyOwed > 0 ? translate(s.lang, 'covers_part_week', {'amt': pkr(after.weeklyOwed)}) : null;
        }
        final covers = translate(s.lang, weeks == 1 ? 'covers_one_week' : 'covers_weeks', {'n': weeks});
        return after.weeklyOwed > 0
            ? '$covers ${translate(s.lang, 'still_owed_after', {'amt': pkr(after.weeklyOwed)})}'
            : '$covers ${translate(s.lang, 'covers_paid_till', {'name': name, 'date': feeDay(s.lang, till!)})}';
      case kAdmissionFee:
        if (!before.admissionDue) return null;
        final after = afterPaying(m, s.data.entries, kAdmissionFee, _amount, now);
        if (after.admissionDue) {
          return translate(s.lang, 'admission_left_after', {'amt': pkr(after.admissionOwed)});
        }
        final cur = after.current;
        if (!cur.paying) return translate(s.lang, 'admission_paid_full');
        return '${translate(s.lang, 'admission_paid_full')} ${translate(s.lang, cur.period == FeePeriod.weekly ? 'covers_weekly_starts' : 'covers_monthly_starts', {'amt': pkr(cur.amount), 'day': feeWeekday(s.lang, now)})}';
      default:
        return null;
    }
  }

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
            _ => _feeCategoryFor(memberId) ?? kMonthlyFee,
          };
        }
      });

  /// Made once per screen, so saving twice can only update the same entry.
  late final String _id = widget.existing?.id ?? newId();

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
    showSavedTick(context,
        label: translate(s.lang, 'mo_saved'), sub: '${signedPkr(e.isIn ? e.amount : -e.amount)} · ${e.partyName}');
    if (widget.existing != null) {
      Navigator.pop(context);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(
      content: Text(translate(s.lang, 'entry_saved')),
      persist: false,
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
      appBar: AppBar(title: Text(context.tr(widget.existing == null ? 'new_entry' : 'edit'))),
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
              helperText: amountErr ? null : _covers(s),
              helperMaxLines: 3,
              helperStyle: T.inter(12, 500, C.paidFg),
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
                if (m != null) _suggestFor(s, m);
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
            onChanged: (v) => setState(() {
              category = v;
              categoryChosen = true;
            }),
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
        BusyButton(onPressed: _save, label: context.tr('save_entry')),
      ]),
    );
  }
}
