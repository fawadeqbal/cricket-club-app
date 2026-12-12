import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/repository.dart' show DeleteKind;
import '../../data/fees.dart';
import '../../data/seed.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/picture_sheet.dart';
import '../../widgets/swipe_row.dart';
import '../../widgets/pro_gate.dart';
import 'fee_ui.dart';
import 'ledger_screen.dart';
import '../../widgets/touch.dart' show withTick;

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
    final all = List.of(s.data.members)..sort((a, b) => a.name.compareTo(b.name));
    final status = {for (final m in all) m.id: s.feeStatusOf(m)};
    final active = all.where((m) => m.active).toList();
    final owing = active.where((m) => status[m.id]!.owes).toList();
    final paying = active.where((m) => !status[m.id]!.owes && status[m.id]!.current.paying).toList();
    final admission = active.where((m) => status[m.id]!.admissionDue).toList();
    final list = switch (filter) {
      1 => owing,
      2 => paying,
      3 => admission,
      4 => all.where((m) => !m.active).toList(),
      _ => active,
    };

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('members'))),
      floatingActionButton: _lockIfFull(
        s.plan.maxMembers != null && active.length >= s.plan.maxMembers!,
        FloatingActionButton(
        heroTag: null,
        tooltip: context.tr('add_member'),
        backgroundColor: C.g700,
        foregroundColor: Colors.white,
        onPressed: () async {
          final lim = s.plan.maxMembers;
          if (lim != null && active.length >= lim && !await requirePro(context, null, 'members')) return;
          if (context.mounted) {
            Navigator.push(context, MaterialPageRoute(builder: (_) => const MemberEditScreen()));
          }
        },
        child: const Icon(Icons.person_add_alt_1),
      ),
      ),
      body: ListView(padding: Insets.fabList, children: [
        LimitMeter(
            used: active.length,
            limit: s.plan.maxMembers,
            label: 'lim_members',
            margin: const EdgeInsets.only(bottom: 12)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final (i, label) in [
              (0, '${context.tr('all')} ${active.length}'),
              (1, '${context.tr('due_filter')} ${owing.length}'),
              (2, '${context.tr('paid_filter')} ${paying.length}'),
              if (admission.isNotEmpty || filter == 3) (3, '${context.tr('admission_due_filter')} ${admission.length}'),
              (4, context.tr('inactive')),
            ])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: AppChip(label: label, selected: filter == i, onTap: () => setState(() => filter = i)),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        if (list.isEmpty)
          EmptyState(icon: Icons.groups_outlined, title: context.tr('no_members_here'), subtitle: '')
        else
          ListGroup(children: [
            for (final m in list)
              SwipeRow(
                title: m.name,
                subtitle: _role(m.role),
                leading: Avatar(m.initials, pic: PicRef.person(m.id)),
                quick: [
                  QuickAction.open(context,
                      () => Navigator.push(context, MaterialPageRoute(builder: (_) => MemberProfileScreen(memberId: m.id)))),
                ],
                start: SwipeAction.edit(context,
                    () => Navigator.push(context, MaterialPageRoute(builder: (_) => MemberEditScreen(member: m)))),
                end: [
                  SwipeAction(
                    icon: m.active ? Icons.pause_circle_outline : Icons.play_circle_outline,
                    label: context.tr(m.active ? 'sw_inactive_short' : 'sw_active_short'),
                    color: C.muted,
                    onTap: () => s.saveMember(m..active = !m.active),
                  ),
                  if (m.role != Role.owner && s.canDelete(DeleteKind.member))
                    SwipeAction.delete(context, () => deleteMember(context, m)),
                ],
                child: ListRow(
                  leading: Avatar(m.initials, pic: PicRef.person(m.id)),
                  title: m.name,
                  subtitle: [
                    _role(m.role),
                    planShort(s.lang, status[m.id]!.current),
                    if (m.active) feeLine(s.lang, status[m.id]!),
                  ].where((x) => x.isNotEmpty).join(' · '),
                  trailing: feeBadge(context, m, status[m.id]!),
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => MemberProfileScreen(memberId: m.id))),
                ),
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
    final m = s.member(memberId);
    if (m == null) return const Scaffold();
    final st = s.feeStatusOf(m);
    final payments = s.entriesNewestFirst.where((e) => e.memberId == m.id).toList();
    final total = payments.where((e) => !e.voided && e.isIn).fold<int>(0, (a, e) => a + e.amount);
    return Scaffold(
      appBar: AppBar(title: Text(m.name), actions: [
        AppMenuButton<String>(
          onSelected: (_) => Navigator.push(
              context, MaterialPageRoute(builder: (_) => MemberEditScreen(member: m))),
          items: [AppMenuItem(value: 'edit', icon: Icons.edit_outlined, label: context.tr('hdr_edit_member'))],
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Row(children: [
            EditableAvatar(m.initials, pic: PicRef.person(m.id), size: 56,
                canEdit: context.read<AppState>().canEditPictures),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.name, style: T.h2),
                Text(
                  [
                    _role(m.role),
                    if (m.phone.isNotEmpty) m.phone,
                    context.tr('joined_on', {'date': feeShortDay(s.lang, m.joinedOn)}),
                  ].join(' · '),
                  style: T.sub,
                ),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        FeeStateCard(member: m, status: st),
        const SizedBox(height: 12),
        FeePlanCard(member: m, status: st),
        const SizedBox(height: 12),
        FeeHistoryCard(member: m, status: st),
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Row(children: [
            Expanded(child: SectionLabel(context.tr('payments'))),
            if (total > 0) Text('${context.tr('total')} ${pkr(total)}', style: T.sub),
          ]),
        ),
        if (payments.isEmpty)
          AppCard(child: Text(context.tr('no_payments_yet'), style: T.sub, textAlign: TextAlign.center))
        else
          ListGroup(children: [for (final e in payments) EntryRow(entry: e)]),
      ]),
    );
  }
}

enum _Admission { now, later, none }

/// Adds a member (with their fees), or edits name, phone, role and whether
/// they are active. Fees of an existing member change on their profile.
class MemberEditScreen extends StatefulWidget {
  final Member? member;
  const MemberEditScreen({super.key, this.member});
  @override
  State<MemberEditScreen> createState() => _MemberEditScreenState();
}

class _MemberEditScreenState extends State<MemberEditScreen> {
  late final AppState s = context.read<AppState>();
  late final name = TextEditingController(text: widget.member?.name);
  late final phone = TextEditingController(text: widget.member?.phone);

  // Fees of a new member start from the club's fees.
  late final admissionFee =
      TextEditingController(text: s.club.admissionFee > 0 ? '${s.club.admissionFee}' : '');
  late _Admission admission = s.club.admissionFee > 0 ? _Admission.later : _Admission.none;
  late FeePeriod period = _firstPeriod();
  late final fee = TextEditingController(text: _clubAmount(period));

  /// One new member per screen, however many times Save is tapped.
  late final String _newId = newId();
  bool _saved = false;
  late Role role = widget.member?.role ?? Role.member;
  late bool active = widget.member?.active ?? true;
  bool tried = false;

  bool get _adding => widget.member == null;
  bool get _owner => s.canEditFees;

  FeePeriod _firstPeriod() {
    final p = s.club.newMemberPeriod;
    if (s.club.feeFor(p) > 0 || s.canEditFees) return p;
    for (final q in [FeePeriod.monthly, FeePeriod.weekly]) {
      if (s.club.feeFor(q) > 0) return q;
    }
    return FeePeriod.none;
  }

  String _clubAmount(FeePeriod p) {
    final v = s.club.feeFor(p);
    return v > 0 ? '$v' : '';
  }

  int _num(TextEditingController c) => int.tryParse(c.text.replaceAll(',', '').trim()) ?? 0;

  @override
  Widget build(BuildContext context) {
    final nameErr = tried && name.text.trim().isEmpty;
    final feeErr = tried && period != FeePeriod.none && _num(fee) <= 0;
    final admissionErr = tried && admission != _Admission.none && _num(admissionFee) <= 0;
    return Scaffold(
      appBar: AppBar(title: Text(_adding ? context.tr('add_member') : context.tr('edit'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        FieldBlock(
          label: context.tr('name'),
          child: TextField(
            key: const Key('member_name'),
            controller: name,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(errorText: nameErr ? context.tr('name_error') : null),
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
        if (_adding) ...[
          const SizedBox(height: 16),
          _feesCard(context, feeErr: feeErr, admissionErr: admissionErr),
        ],
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.tr('active'), style: T.title),
          value: active,
          onChanged: withTick((v) => setState(() => active = v)),
        ),
        if (!_adding) ...[
          const SizedBox(height: 4),
          Text(context.tr('fees_on_profile'), style: T.help),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('save_member'),
          onPressed: _save,
          child: Text(_adding && admission == _Admission.now && _num(admissionFee) > 0
              ? context.tr('save_and_record', {'amt': pkr(_num(admissionFee))})
              : _adding
                  ? context.tr('save_member')
                  : context.tr('save')),
        ),
      ]),
    );
  }

  Widget _feesCard(BuildContext context, {required bool feeErr, required bool admissionErr}) {
    final owner = _owner;
    final clubAdmission = s.club.admissionFee;
    final periods = [
      for (final p in FeePeriod.values)
        if (owner || (p != FeePeriod.none && s.club.feeFor(p) > 0)) p,
    ];
    if (!periods.contains(period)) period = periods.isEmpty ? FeePeriod.none : periods.first;
    final showAdmission = owner || clubAdmission > 0;
    String helper() {
      if (period == FeePeriod.none) return context.tr('no_fee_help');
      final key = period == FeePeriod.weekly ? 'weekly' : 'monthly';
      return switch (admission) {
        _Admission.now => context.tr('${key}_starts_today_paid'),
        _Admission.later => context.tr('${key}_starts_when_paid'),
        _Admission.none => context.tr('${key}_starts_today'),
      };
    }

    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionLabel(context.tr('fees')),
        if (!owner) ...[
          const SizedBox(height: 10),
          feeNote(context.tr('only_owner_fees_short')),
        ],
        if (showAdmission) ...[
          const SizedBox(height: 12),
          if (admission != _Admission.none || owner)
            FieldBlock(
              label: context.tr('admission_fee'),
              child: TextField(
                key: const Key('admission_fee'),
                controller: admissionFee,
                enabled: owner && admission != _Admission.none,
                keyboardType: TextInputType.number,
                style: T.grotesk(20, 700, admission == _Admission.none ? C.muted : C.ink),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  prefixText: 'PKR ',
                  errorText: admissionErr ? context.tr('admission_fee_error') : null,
                  errorMaxLines: 2,
                ),
              ),
            ),
          const SizedBox(height: 10),
          ChoiceChips<_Admission>(
            value: admission,
            onChanged: (v) => setState(() {
              admission = v;
              if (v != _Admission.none && _num(admissionFee) <= 0 && clubAdmission > 0) {
                admissionFee.text = '$clubAdmission';
              }
            }),
            options: [
              (_Admission.now, context.tr('paid_now')),
              (_Admission.later, context.tr('pay_later')),
              if (owner) (_Admission.none, context.tr('no_admission')),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: C.line),
        ] else ...[
          const SizedBox(height: 10),
          Text(context.tr('no_admission_fee'), style: T.sub),
        ],
        const SizedBox(height: 12),
        Text(context.tr('regular_fee'), style: T.inter(14, 600, C.ink)),
        const SizedBox(height: 6),
        if (periods.length > 1)
          Segmented(
            options: [
              for (final p in periods)
                context.tr(switch (p) {
                  FeePeriod.monthly => 'fee_monthly',
                  FeePeriod.weekly => 'fee_weekly',
                  FeePeriod.none => 'no_fee',
                })
            ],
            index: periods.indexOf(period),
            onChanged: (i) => setState(() {
              period = periods[i];
              fee.text = _clubAmount(period);
            }),
          ),
        if (period != FeePeriod.none) ...[
          const SizedBox(height: 10),
          TextField(
            key: const Key('regular_fee'),
            controller: fee,
            enabled: owner,
            keyboardType: TextInputType.number,
            style: T.grotesk(20, 700, C.ink),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixText: 'PKR ',
              suffixText: context.tr(period == FeePeriod.weekly ? 'per_week' : 'per_month'),
              errorText: feeErr
                  ? context.tr(period == FeePeriod.weekly ? 'weekly_fee_error' : 'monthly_fee_error')
                  : null,
              errorMaxLines: 2,
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(helper(), style: T.help),
      ]),
    );
  }

  Future<void> _save() async {
    if (_saved) return; // second tap while the screen closes
    setState(() => tried = true);
    if (name.text.trim().isEmpty) return;
    if (_adding) {
      if (period != FeePeriod.none && _num(fee) <= 0) return;
      if (admission != _Admission.none && _num(admissionFee) <= 0) return;
    }
    _saved = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final m = widget.member ?? Member(id: _newId, name: '', joinedOn: DateTime.now());
    m
      ..name = name.text.trim()
      ..phone = phone.text.trim()
      ..role = role
      ..active = active;
    if (_adding) {
      m
        ..plans = [FeePlan(period, period == FeePeriod.none ? 0 : _num(fee), setOn: DateTime.now())]
        ..admissionFee = admission == _Admission.none ? 0 : _num(admissionFee);
    }
    await s.saveMember(m);
    final paidNow = _adding && admission == _Admission.now && m.admissionFee > 0;
    if (paidNow) {
      await s.saveEntry(MoneyEntry(
        id: newId(),
        direction: Direction.inflow,
        amount: m.admissionFee,
        partyType: PartyType.member,
        memberId: m.id,
        partyName: m.name,
        category: kAdmissionFee,
        date: DateTime.now(),
      ));
    }
    if (mounted) showSavedTick(context, label: translate(s.lang, 'mo_saved'), sub: m.name);
    nav.pop();
    if (_adding) {
      messenger.showSnackBar(SnackBar(
        content: Text(translate(
          s.lang,
          paidNow
              ? 'member_added_paid'
              : m.admissionFee > 0
                  ? 'member_added_due'
                  : 'member_added',
          {'name': m.name, 'amt': pkr(m.admissionFee)},
        )),
        persist: false,
        action: SnackBarAction(
          label: translate(s.lang, 'view'),
          onPressed: () => nav.push(MaterialPageRoute(builder: (_) => MemberProfileScreen(memberId: m.id))),
        ),
      ));
    }
  }
}

/// Asks, then removes a member. Their payments stay in the ledger under
/// their name, and their player stays in old scorecards.
Future<void> deleteMember(BuildContext context, Member m) async {
  final ok = await confirmDelete(context,
      title: context.trr('sw_del_member_t'), body: context.trr('sw_del_member_b', {'name': m.name}));
  if (ok && context.mounted) deleteWithUndo(context, DeleteKind.member, m.id, m.name);
}

Widget _lockIfFull(bool full, Widget fab) => full ? ProLocked.button(child: fab) : fab;
