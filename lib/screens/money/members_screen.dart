import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import 'ledger_screen.dart';

class MembersScreen extends StatefulWidget {
  const MembersScreen({super.key});
  @override
  State<MembersScreen> createState() => _MembersScreenState();
}

class _MembersScreenState extends State<MembersScreen> {
  int filter = 0;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = DateTime.now();
    final month = DateTime(now.year, now.month, 1);
    final dues = {for (final d in s.duesFor(month)) d.member.id: d};
    final all = List.of(s.data.members)..sort((a, b) => a.name.compareTo(b.name));
    final active = all.where((m) => m.active).toList();
    final list = switch (filter) {
      1 => active.where((m) => dues.containsKey(m.id)).toList(),
      2 => active.where((m) => !dues.containsKey(m.id)).toList(),
      3 => all.where((m) => !m.active).toList(),
      _ => active,
    };
    final monthName = DateFormat.MMM(s.lang).format(now);

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('members'))),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        tooltip: context.tr('add_member'),
        backgroundColor: C.g700,
        foregroundColor: Colors.white,
        onPressed: () async {
          final lim = s.plan.maxMembers;
          if (lim != null && active.length >= lim && !await requirePro(context)) return;
          if (context.mounted) {
            Navigator.push(context, MaterialPageRoute(builder: (_) => const MemberEditScreen()));
          }
        },
        child: const Icon(Icons.person_add_alt_1),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (i, label) in [
              (0, '${context.tr('all')} ${active.length}'),
              (1, '${context.tr('due')} ${dues.length}'),
              (2, '${context.tr('paid')} ${active.length - dues.length}'),
              (3, context.tr('inactive')),
            ])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: AppChip(label: label, selected: filter == i, onTap: () => setState(() => filter = i)),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        ListGroup(children: [
          for (final m in list)
            ListRow(
              leading: Avatar(m.initials),
              title: m.name,
              subtitle: '${_role(m.role)} · '
                  '${dues[m.id] != null ? context.tr('owes', {'amt': pkr(dues[m.id]!.owed)}) : context.tr('paid_for', {'month': monthName})}',
              trailing: !m.active
                  ? StatusBadge(context.tr('inactive').toUpperCase(), BadgeKind.voided)
                  : dues[m.id] == null
                      ? StatusBadge(context.tr('paid'), BadgeKind.paid)
                      : StatusBadge(context.tr(dues[m.id]!.overdue ? 'overdue' : 'due'),
                          dues[m.id]!.overdue ? BadgeKind.over : BadgeKind.due),
              onTap: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => MemberProfileScreen(memberId: m.id))),
            ),
        ]),
        const SizedBox(height: 12),
        if (s.plan.maxMembers != null)
          Text(context.tr('free_members', {'n': active.length, 'max': s.plan.maxMembers!}), style: T.sub, textAlign: TextAlign.center),
      ]),
    );
  }
}

String _role(Role r) => switch (r) {
      Role.owner => 'Owner',
      Role.admin => 'Admin',
      Role.treasurer => 'Treasurer',
      Role.scorer => 'Scorer',
      Role.member => 'Member',
      Role.supporter => 'Supporter',
    };

class MemberProfileScreen extends StatelessWidget {
  final String memberId;
  const MemberProfileScreen({super.key, required this.memberId});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = s.member(memberId)!;
    final now = DateTime.now();
    final due = s.duesFor(DateTime(now.year, now.month, 1)).where((d) => d.member.id == m.id);
    final payments = s.entriesNewestFirst.where((e) => e.memberId == m.id).toList();
    final total = payments.where((e) => !e.voided && e.isIn).fold<int>(0, (a, e) => a + e.amount);
    return Scaffold(
      appBar: AppBar(title: Text(m.name), actions: [
        IconButton(
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => Navigator.push(
              context, MaterialPageRoute(builder: (_) => MemberEditScreen(member: m))),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Row(children: [
            Avatar(m.initials, size: 56),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.name, style: T.h2),
                Text('${_role(m.role)} · ${m.phone}', style: T.sub),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        AppCard(
          color: due.isEmpty ? C.paidBg : C.dueCardBg,
          borderColor: due.isEmpty ? C.paidBg : C.dueCardLine,
          child: Row(children: [
            Expanded(
              child: Text(
                due.isEmpty
                    ? context.tr('paid_for', {'month': DateFormat.MMMM(s.lang).format(now)})
                    : context.tr('owes', {'amt': 'PKR ${pkr(due.first.owed)}'}),
                style: T.title,
              ),
            ),
            Text('${context.tr('total')} ${pkr(total)}', style: T.sub),
          ]),
        ),
        const SizedBox(height: 12),
        SectionLabel(context.tr('payments')),
        const SizedBox(height: 8),
        ListGroup(children: [for (final e in payments) EntryRow(entry: e)]),
      ]),
    );
  }
}

class MemberEditScreen extends StatefulWidget {
  final Member? member;
  const MemberEditScreen({super.key, this.member});
  @override
  State<MemberEditScreen> createState() => _MemberEditScreenState();
}

class _MemberEditScreenState extends State<MemberEditScreen> {
  late final name = TextEditingController(text: widget.member?.name);
  late final phone = TextEditingController(text: widget.member?.phone);
  late final fee = TextEditingController(text: '${widget.member?.monthlyFee ?? 1000}');

  /// One new member per screen, however many times Save is tapped.
  late final String _newId = newId();
  bool _saved = false;
  late Role role = widget.member?.role ?? Role.member;
  late bool active = widget.member?.active ?? true;
  bool tried = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.member == null ? context.tr('add_member') : context.tr('edit'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FieldBlock(
          label: context.tr('name'),
          child: TextField(
            controller: name,
            decoration: InputDecoration(
                errorText: tried && name.text.trim().isEmpty ? context.tr('name_error') : null),
          ),
        ),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('phone'),
          child: TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(hintText: '03xx xxxxxxx'),
          ),
        ),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('role'),
          child: ChoiceChips<Role>(
            value: role,
            onChanged: (r) => setState(() => role = r),
            options: [
              for (final r in [Role.member, Role.treasurer, Role.scorer, Role.admin, Role.owner])
                (r, _role(r))
            ],
          ),
        ),
        const SizedBox(height: 12),
        FieldBlock(
          label: context.tr('monthly_fee'),
          child: TextField(controller: fee, keyboardType: TextInputType.number),
        ),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr('active'), style: T.title),
          value: active,
          onChanged: (v) => setState(() => active = v),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            if (_saved) return; // second tap while the screen closes
            setState(() => tried = true);
            if (name.text.trim().isEmpty) return;
            _saved = true;
            final m = widget.member ?? Member(id: _newId, name: '', joinedOn: DateTime.now());
            m
              ..name = name.text.trim()
              ..phone = phone.text.trim()
              ..role = role
              ..monthlyFee = int.tryParse(fee.text.trim()) ?? 0
              ..active = active;
            context.read<AppState>().saveMember(m);
            Navigator.pop(context);
          },
          child: Text(context.tr('save')),
        ),
      ]),
    );
  }
}
