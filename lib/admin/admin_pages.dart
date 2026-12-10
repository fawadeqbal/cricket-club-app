import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../config/env.dart';
import '../models/models.dart' show PayInfo, PayMethod;
import '../screens/more/backend_screen.dart';
import '../theme/tokens.dart';
import '../widgets/ds.dart';
import 'admin_main.dart';
import 'admin_models.dart';
import 'admin_widgets.dart';

final _date = DateFormat('d MMM yyyy');
final _month = DateFormat('MMM');

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int page = 0;
  static const _items = [
    (Icons.space_dashboard_outlined, 'Dashboard'),
    (Icons.groups_outlined, 'Clubs'),
    (Icons.receipt_long_outlined, 'Payments'),
    (Icons.payments_outlined, 'Billing'),
    (Icons.workspace_premium_outlined, 'Plans'),
    (Icons.campaign_outlined, 'Announcements'),
    (Icons.history, 'Audit log'),
    (Icons.settings_outlined, 'Settings'),
  ];

  Widget _body() => switch (page) {
        0 => DashboardPage(onOpenClubs: () => setState(() => page = 1)),
        1 => const ClubsPage(),
        2 => const PaymentsPage(),
        3 => const BillingPage(),
        4 => const PlansPage(),
        5 => const AnnouncementsPage(),
        6 => const AuditPage(),
        _ => const SettingsPage(),
      };

  Widget _sidebar(BuildContext context, {bool drawer = false}) => Container(
        width: 240,
        color: C.g900,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Row(children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.sports_cricket, color: C.g700, size: 22),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Cricket Club', style: T.grotesk(16, 700, Colors.white)),
                    Text('Admin', style: T.inter(12, 500, C.tabInactive)),
                  ]),
                ),
              ]),
            ),
            for (var i = 0; i < _items.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: Material(
                  color: page == i ? C.g700 : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() => page = i);
                      if (drawer) Navigator.pop(context);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      child: Row(children: [
                        Icon(_items[i].$1, color: page == i ? Colors.white : C.tabInactive, size: 20),
                        const SizedBox(width: 12),
                        Expanded(child: Text(_items[i].$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, page == i ? 600 : 500, page == i ? Colors.white : C.tabInactive))),
                      ]),
                    ),
                  ),
                ),
              ),
            const Spacer(),
            if (context.watch<AdminState>().repo.isDemo)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Demo data. Connect Supabase in Settings.', style: T.inter(12, 400, C.tabInactive)),
              ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;
    final s = context.watch<AdminState>();
    return Scaffold(
      drawer: wide ? null : Drawer(child: _sidebar(context, drawer: true)),
      appBar: wide
          ? null
          : AppBar(title: Text(_items[page].$2), actions: [
              IconButton(icon: const Icon(Icons.refresh), onPressed: s.reload),
            ]),
      body: Row(children: [
        if (wide) _sidebar(context),
        Expanded(
          child: Column(children: [
            if (wide)
              Container(
                height: 64,
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  Text(_items[page].$2, style: T.grotesk(20, 700, C.ink)),
                  const SizedBox(width: 12),
                  if (s.repo.isDemo) const StatusBadge('DEMO DATA', BadgeKind.due),
                  const Spacer(),
                  IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: s.reload),
                  if (!s.repo.isDemo)
                    TextButton.icon(onPressed: s.signOut, icon: const Icon(Icons.logout), label: const Text('Sign out')),
                ]),
              ),
            if (wide) const Divider(height: 1),
            Expanded(child: _body()),
          ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- dashboard

class DashboardPage extends StatelessWidget {
  final VoidCallback onOpenClubs;
  const DashboardPage({super.key, required this.onOpenClubs});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    final clubs = s.clubs;
    final now = DateTime.now();
    final paying = clubs.where((c) => c.isPaying).length;
    final trial = clubs.where((c) => c.inTrial).length;
    final active = clubs.where((c) => c.activeRecently && c.status == 'active').length;
    final mrr = paying * s.proPrice;
    final monthStart = DateTime(now.year, now.month, 1);
    final revenueMonth = s.billing
        .where((b) => b.kind == 'payment' && !b.at.isBefore(monthStart))
        .fold<int>(0, (a, b) => a + b.amount);
    final tracked = clubs.fold<int>(0, (a, c) => a + c.moneyIn);
    final matchesMonth = clubs.fold<int>(0, (a, c) => a + c.matchesThisMonth);
    final conversion = clubs.isEmpty ? 0 : paying * 100 / clubs.length;

    final months = [for (var i = 11; i >= 0; i--) DateTime(now.year, now.month - i, 1)];
    final signups = [
      for (final m in months)
        clubs.where((c) => c.createdAt.year == m.year && c.createdAt.month == m.month).length
    ];
    final endingTrials = clubs
        .where((c) => c.inTrial && c.trialEndsAt!.difference(now).inDays <= 7)
        .toList()
      ..sort((a, b) => a.trialEndsAt!.compareTo(b.trialEndsAt!));
    final atRisk = clubs
        .where((c) => c.isPaying && now.difference(c.lastActivity).inDays > 21)
        .toList()
      ..sort((a, b) => a.lastActivity.compareTo(b.lastActivity));

    Widget clubLine(AdminClub c, String trailing, {Color? color}) => ListRow(
          leading: Avatar(c.name.substring(0, 1)),
          title: c.name,
          subtitle: '${c.city} · ${c.ownerName}',
          trailing: Text(trailing, style: T.inter(13, 600, color ?? C.ink)),
          onTap: () => showClubPanel(context, c),
        );

    return ListView(padding: const EdgeInsets.all(24), children: [
      TileGrid(children: [
        StatTile(label: 'Clubs', value: '${clubs.length}', sub: '$active active in the last 30 days'),
        StatTile(
            label: 'Payments to approve',
            value: '${s.paymentsToCheck}',
            sub: s.paymentsToCheck == 0 ? 'nothing waiting' : 'open Payments to approve',
            subColor: s.paymentsToCheck == 0 ? null : C.warn),
        StatTile(label: 'Paying Pro', value: '$paying', sub: '${conversion.toStringAsFixed(1)}% of clubs', subColor: C.success),
        StatTile(label: 'In trial', value: '$trial', sub: '${endingTrials.length} end within 7 days'),
        StatTile(label: 'MRR', value: 'PKR ${pkr(mrr)}', sub: 'ARR PKR ${compactPkr(mrr * 12)}'),
        StatTile(label: 'Collected this month', value: 'PKR ${pkr(revenueMonth)}', sub: 'approved payments'),
        StatTile(label: 'Money tracked by clubs', value: 'PKR ${compactPkr(tracked)}', sub: 'all-time income in ledgers'),
        StatTile(label: 'Matches this month', value: '$matchesMonth', sub: 'scored across all clubs'),
        StatTile(
            label: 'Suspended',
            value: '${clubs.where((c) => c.status == 'suspended').length}',
            sub: 'read-only clubs'),
      ]),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, c) {
        final chart = PanelCard(
          title: 'New clubs per month',
          child: ColumnChart(
            labels: [for (final m in months) _month.format(m)],
            values: signups,
            format: (v) => '$v',
          ),
        );
        final mix = PanelCard(
          title: 'Plan mix',
          child: Column(children: [
            for (final (label, n) in [
              ('Pro', paying),
              ('Trial', trial),
              ('Free', clubs.length - paying - trial),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  SizedBox(width: 56, child: Text(label, style: T.inter(13, 600, C.ink))),
                  Expanded(child: ProgressBar(clubs.isEmpty ? 0 : n / clubs.length)),
                  SizedBox(width: 48, child: Text('$n', textAlign: TextAlign.end, style: T.inter(13, 600, C.ink))),
                ]),
              ),
          ]),
        );
        if (c.maxWidth < 900) return Column(children: [chart, const SizedBox(height: 16), mix]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 3, child: chart),
          const SizedBox(width: 16),
          Expanded(flex: 2, child: mix),
        ]);
      }),
      const SizedBox(height: 16),
      LayoutBuilder(builder: (context, c) {
        final trials = PanelCard(
          title: 'Trials ending soon',
          action: TextButton(onPressed: onOpenClubs, child: const Text('All clubs')),
          child: endingTrials.isEmpty
              ? Text('No trials end this week.', style: T.sub)
              : ListGroup(children: [
                  for (final c in endingTrials.take(6))
                    clubLine(c, 'in ${c.trialEndsAt!.difference(now).inDays + 1} d', color: C.warn)
                ]),
        );
        final risk = PanelCard(
          title: 'Paying clubs gone quiet',
          child: atRisk.isEmpty
              ? Text('Every paying club was active in the last 3 weeks.', style: T.sub)
              : ListGroup(children: [
                  for (final c in atRisk.take(6))
                    clubLine(c, '${now.difference(c.lastActivity).inDays} d idle', color: C.danger)
                ]),
        );
        if (c.maxWidth < 900) return Column(children: [trials, const SizedBox(height: 16), risk]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: trials),
          const SizedBox(width: 16),
          Expanded(child: risk),
        ]);
      }),
    ]);
  }
}

// -------------------------------------------------------------------- clubs

class ClubsPage extends StatefulWidget {
  const ClubsPage({super.key});
  @override
  State<ClubsPage> createState() => _ClubsPageState();
}

class _ClubsPageState extends State<ClubsPage> {
  String query = '';
  String filter = 'All';
  int sortCol = 0;
  bool asc = false;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    var list = s.clubs.where((c) {
      final q = query.toLowerCase();
      final match = q.isEmpty || '${c.name} ${c.city} ${c.ownerName} ${c.ownerEmail}'.toLowerCase().contains(q);
      final f = switch (filter) {
        'Pro' => c.isPaying,
        'Trial' => c.inTrial,
        'Free' => !c.isPaying && !c.inTrial,
        'Suspended' => c.status == 'suspended',
        'Inactive' => !c.activeRecently,
        _ => true,
      };
      return match && f;
    }).toList();
    final keys = <Comparable Function(AdminClub)>[
      (c) => c.createdAt,
      (c) => c.name.toLowerCase(),
      (c) => c.members,
      (c) => c.moneyIn,
      (c) => c.matches,
      (c) => c.lastActivity,
    ];
    list.sort((a, b) => asc ? keys[sortCol](a).compareTo(keys[sortCol](b)) : keys[sortCol](b).compareTo(keys[sortCol](a)));

    DataColumn col(String label, int i, {bool numeric = false}) => DataColumn(
          label: Text(label),
          numeric: numeric,
          onSort: (_, a) => setState(() {
            sortCol = i;
            asc = a;
          }),
        );

    return ListView(padding: const EdgeInsets.all(24), children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 320,
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search club, city, owner or email'),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        for (final f in ['All', 'Pro', 'Trial', 'Free', 'Inactive', 'Suspended'])
          AppChip(label: f, selected: filter == f, onTap: () => setState(() => filter = f)),
      ]),
      const SizedBox(height: 16),
      Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(R.card),
          border: Border.all(color: C.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            sortColumnIndex: sortCol == 0 ? 6 : sortCol == 5 ? 7 : sortCol,
            sortAscending: asc,
            headingRowColor: const WidgetStatePropertyAll(C.g600),
            headingTextStyle: T.inter(13, 600, Colors.white),
            dataTextStyle: T.inter(13, 400, C.ink),
            columns: [
              const DataColumn(label: Text('Plan')),
              col('Club', 1),
              col('Members', 2, numeric: true),
              col('Money in (PKR)', 3, numeric: true),
              col('Matches', 4, numeric: true),
              const DataColumn(label: Text('Owner')),
              col('Joined', 0),
              col('Last active', 5),
            ],
            rows: [
              for (final (i, c) in list.indexed)
                DataRow(
                  color: WidgetStatePropertyAll(i.isOdd ? C.g50 : Colors.white),
                  onSelectChanged: (_) => showClubPanel(context, c),
                  cells: [
                    DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                      StatusBadge(c.planLabel.toUpperCase(), planBadge(c.planLabel)),
                      if (c.status == 'suspended') ...[
                        const SizedBox(width: 4),
                        const StatusBadge('SUSPENDED', BadgeKind.over),
                      ],
                    ])),
                    DataCell(Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [Text(c.name, style: T.inter(13, 700, C.ink)), Text(c.city, style: T.sub)])),
                    DataCell(Text('${c.members}')),
                    DataCell(Text(pkr(c.moneyIn))),
                    DataCell(Text('${c.matches}')),
                    DataCell(Text(c.ownerName)),
                    DataCell(Text(_date.format(c.createdAt))),
                    DataCell(Text(_ago(c.lastActivity))),
                  ],
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text('${list.length} of ${s.clubs.length} clubs', style: T.sub),
    ]);
  }
}

String _ago(DateTime d) {
  final days = DateTime.now().difference(d).inDays;
  if (days == 0) return 'today';
  if (days == 1) return 'yesterday';
  return '$days days ago';
}

Future<void> showClubPanel(BuildContext context, AdminClub c) => showDialog(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: _ClubPanel(club: c)),
      ),
    );

class _ClubPanel extends StatefulWidget {
  final AdminClub club;
  const _ClubPanel({required this.club});
  @override
  State<_ClubPanel> createState() => _ClubPanelState();
}

class _ClubPanelState extends State<_ClubPanel> {
  late final notes = TextEditingController(text: widget.club.notes);
  bool busy = false;

  Future<void> _do(Future<void> Function() f, String done) async {
    setState(() => busy = true);
    try {
      await f();
      if (mounted) toast(context, done);
    } catch (e) {
      if (mounted) toast(context, 'Failed: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    final c = s.clubs.firstWhere((x) => x.id == widget.club.id, orElse: () => widget.club);
    Widget kv(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            SizedBox(width: 150, child: Text(k, style: T.sub)),
            Expanded(child: Text(v, style: T.inter(14, 500, C.ink))),
          ]),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Avatar(c.name.substring(0, 1), size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.name, style: T.h2),
              Text('${c.city} · joined ${_date.format(c.createdAt)}', style: T.sub),
            ]),
          ),
          StatusBadge(c.planLabel.toUpperCase(), planBadge(c.planLabel)),
          const SizedBox(width: 8),
          if (c.status == 'suspended') const StatusBadge('SUSPENDED', BadgeKind.over),
          const CloseButton(),
        ]),
        const SizedBox(height: 16),
        TileGrid(minWidth: 130, children: [
          StatTile(label: 'Members', value: '${c.members}'),
          StatTile(label: 'Entries', value: '${c.transactions}'),
          StatTile(label: 'Matches', value: '${c.matches}', sub: '${c.matchesThisMonth} this month'),
          StatTile(label: 'Tournaments', value: '${c.tournaments}'),
        ]),
        const SizedBox(height: 16),
        kv('Owner', '${c.ownerName} · ${c.ownerEmail}'),
        kv('Money in / out', 'PKR ${pkr(c.moneyIn)} / ${pkr(c.moneyOut)}'),
        kv('Trial', c.trialEndsAt == null
            ? 'Not used yet'
            : '${c.trialStartedAt == null ? '' : '${_date.format(c.trialStartedAt!)} → '}${_date.format(c.trialEndsAt!)}'),
        if (c.pendingPayments > 0) kv('Payments to approve', '${c.pendingPayments} (see Payments)'),
        kv('Pro until', c.plan == 'pro' ? (c.planExpiresAt == null ? 'No end date' : _date.format(c.planExpiresAt!)) : '—'),
        kv('Last active', _ago(c.lastActivity)),
        const SizedBox(height: 16),
        const SectionLabel('Plan and billing'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
            onPressed: busy
                ? null
                : () => _do(() => s.run((r) => r.setPlan(c.id, 'pro', DateTime.now().add(const Duration(days: 30)), 'manual 1 month')),
                    'Pro until ${_date.format(DateTime.now().add(const Duration(days: 30)))}'),
            child: const Text('Give Pro for 1 month'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.workspace_premium_outlined),
            label: const Text('Give Pro for 1 year'),
            onPressed: busy
                ? null
                : () => _do(() => s.run((r) => r.setPlan(c.id, 'pro', DateTime.now().add(const Duration(days: 365)), 'manual')),
                    'Pro until ${_date.format(DateTime.now().add(const Duration(days: 365)))}'),
          ),
          OutlinedButton(
            onPressed: busy ? null : () => _do(() => s.run((r) => r.extendTrial(c.id, 7)), 'Trial extended by 7 days'),
            child: Text(c.trialUsed ? 'Extend trial 7 days' : 'Give 7-day trial'),
          ),
          OutlinedButton(
            onPressed: busy || !(c.isPaying || c.inTrial)
                ? null
                : () => _do(() => s.run((r) => r.setPlan(c.id, 'free', null, 'downgrade')), 'Moved to Free'),
            child: const Text('Move to Free'),
          ),
          OutlinedButton(
            onPressed: busy ? null : () => _recordPayment(context, s, c),
            child: const Text('Record payment'),
          ),
        ]),
        const SizedBox(height: 16),
        const SectionLabel('Support notes'),
        const SizedBox(height: 8),
        TextField(controller: notes, minLines: 2, maxLines: 5),
        const SizedBox(height: 8),
        Row(children: [
          TextButton(
            onPressed: busy ? null : () => _do(() => s.run((r) => r.setNotes(c.id, notes.text)), 'Notes saved'),
            child: const Text('Save notes'),
          ),
          const Spacer(),
          if (c.status == 'active')
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: C.danger),
              icon: const Icon(Icons.block),
              label: const Text('Suspend club'),
              onPressed: busy
                  ? null
                  : () async {
                      final ok = await confirmDialog(
                        context,
                        title: 'Suspend ${c.name}?',
                        body: 'Members keep read access but cannot add entries or score matches.',
                        yes: 'Suspend',
                        no: 'Cancel',
                        danger: true,
                        icon: Icons.block,
                      );
                      if (ok) await _do(() => s.run((r) => r.setStatus(c.id, 'suspended', 'admin')), 'Club suspended');
                    },
            )
          else
            TextButton.icon(
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Reactivate'),
              onPressed: busy ? null : () => _do(() => s.run((r) => r.setStatus(c.id, 'active', null)), 'Club reactivated'),
            ),
        ]),
      ]),
    );
  }

  Future<void> _recordPayment(BuildContext context, AdminState s, AdminClub c) async {
    final amount = TextEditingController(text: '${s.proPrice}');
    final note = TextEditingController(text: 'JazzCash · Pro monthly');
    final ok = await confirmDialog(
      context,
      icon: Icons.payments_outlined,
      title: 'Payment from ${c.name}',
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (PKR)')),
        const SizedBox(height: 8),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'Note')),
      ]),
      yes: 'Record',
      no: 'Cancel',
    );
    if (ok) {
      await _do(() => s.run((r) => r.recordPayment(c.id, int.tryParse(amount.text) ?? 0, note.text)), 'Payment recorded');
    }
  }
}

// ------------------------------------------------------------------ billing

class BillingPage extends StatelessWidget {
  const BillingPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    final now = DateTime.now();
    final months = [for (var i = 11; i >= 0; i--) DateTime(now.year, now.month - i, 1)];
    final revenue = [
      for (final m in months)
        s.billing
            .where((b) => b.kind == 'payment' && b.at.year == m.year && b.at.month == m.month)
            .fold<int>(0, (a, b) => a + b.amount)
    ];
    final total12 = revenue.fold<int>(0, (a, b) => a + b);
    return ListView(padding: const EdgeInsets.all(24), children: [
      TileGrid(children: [
        StatTile(label: 'This month', value: 'PKR ${pkr(revenue.last)}'),
        StatTile(label: 'Last 12 months', value: 'PKR ${pkr(total12)}'),
        StatTile(label: 'Paying clubs', value: '${s.clubs.where((c) => c.isPaying).length}'),
        StatTile(
            label: 'Pro renewals in 30 days',
            value:
                '${s.clubs.where((c) => c.isPaying && c.planExpiresAt != null && c.planExpiresAt!.difference(now).inDays <= 30).length}'),
      ]),
      const SizedBox(height: 16),
      PanelCard(
        title: 'Revenue per month (PKR)',
        child: ColumnChart(
          labels: [for (final m in months) _month.format(m)],
          values: revenue,
          format: (v) => compactPkr(v),
        ),
      ),
      const SizedBox(height: 16),
      PanelCard(
        title: 'Billing events',
        child: DsTable(
          header: const ['Club', 'Event', 'Note', 'Date', 'PKR'],
          flex: const [3, 2, 3, 2, 2],
          rows: [
            for (final b in s.billing.take(100))
              [b.clubName, b.kind.replaceAll('_', ' '), b.note, _date.format(b.at), b.amount == 0 ? '' : pkr(b.amount)]
          ],
        ),
      ),
    ]);
  }
}

// -------------------------------------------------------------------- plans

class PlansPage extends StatelessWidget {
  const PlansPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    return ListView(padding: const EdgeInsets.all(24), children: [
      Text('Prices, limits, the trial length and which features each plan has. The app reads these the next '
          'time it opens, and the database checks the same rules (members, scored matches, live streaming, fund '
          'goals), so a club cannot get around them.', style: T.sub),
      const SizedBox(height: 16),
      TileGrid(minWidth: 360, children: [for (final p in s.plans) _PlanCard(plan: p)]),
    ]);
  }
}

class _PlanCard extends StatefulWidget {
  final PlanDef plan;
  const _PlanCard({required this.plan});
  @override
  State<_PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends State<_PlanCard> {
  late final p = widget.plan;
  late final month = TextEditingController(text: '${p.priceMonth}');
  late final year = TextEditingController(text: '${p.priceYear}');
  late final members = TextEditingController(text: p.maxMembers?.toString() ?? '');
  late final matches = TextEditingController(text: p.maxMatchesMonth?.toString() ?? '');
  late final tours = TextEditingController(text: p.maxActiveTournaments?.toString() ?? '');
  late final teams = TextEditingController(text: p.maxTournamentTeams?.toString() ?? '');
  late final trial = TextEditingController(text: '${p.trialDays}');

  @override
  Widget build(BuildContext context) {
    Widget field(String label, TextEditingController c) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
            controller: c,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: label, helperText: c == month || c == year ? null : 'Empty = unlimited'),
          ),
        );
    return PanelCard(
      title: p.name,
      action: p.id == 'pro' ? const StatusBadge.pro() : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: field('Price / month (PKR)', month)),
          const SizedBox(width: 8),
          Expanded(child: field('Price / year (PKR)', year)),
        ]),
        field('Max members', members),
        field('Scored matches / month', matches),
        Row(children: [
          Expanded(child: field('Active tournaments', tours)),
          const SizedBox(width: 8),
          Expanded(child: field('Teams per tournament', teams)),
        ]),
        if (p.id == 'pro') field('Free trial (days)', trial),
        const SectionLabel('Features in this plan'),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Facebook Live, studio and stream cards'),
            value: p.liveStream, onChanged: (v) => setState(() => p.liveStream = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Groups and knockout brackets'),
            value: p.brackets, onChanged: (v) => setState(() => p.brackets = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Player career charts and team stats'),
            value: p.playerStats, onChanged: (v) => setState(() => p.playerStats = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('PDF / Excel exports'), value: p.exports,
            onChanged: (v) => setState(() => p.exports = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Fund goals'), value: p.fundGoals,
            onChanged: (v) => setState(() => p.fundGoals = v)),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Automatic reminders'), value: p.autoReminders,
            onChanged: (v) => setState(() => p.autoReminders = v)),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: () async {
            int? n(TextEditingController c) => c.text.trim().isEmpty ? null : int.tryParse(c.text.trim());
            p
              ..priceMonth = n(month) ?? 0
              ..priceYear = n(year) ?? 0
              ..maxMembers = n(members)
              ..maxMatchesMonth = n(matches)
              ..maxActiveTournaments = n(tours)
              ..maxTournamentTeams = n(teams)
              ..trialDays = (n(trial) ?? 7).clamp(0, 90);
            final s = context.read<AdminState>();
            await s.run((r) => r.savePlan(p));
            if (context.mounted) toast(context, '${p.name} plan saved');
          },
          child: const Text('Save plan'),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------ announcements

class AnnouncementsPage extends StatefulWidget {
  const AnnouncementsPage({super.key});
  @override
  State<AnnouncementsPage> createState() => _AnnouncementsPageState();
}

class _AnnouncementsPageState extends State<AnnouncementsPage> {
  final title = TextEditingController();
  final body = TextEditingController();
  String audience = 'all';

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    return ListView(padding: const EdgeInsets.all(24), children: [
      PanelCard(
        title: 'New announcement',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: title, decoration: const InputDecoration(labelText: 'Title')),
          const SizedBox(height: 8),
          TextField(controller: body, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Message')),
          const SizedBox(height: 8),
          ChoiceChips<String>(
            value: audience,
            onChanged: (v) => setState(() => audience = v),
            options: const [('all', 'All clubs'), ('free', 'Free clubs'), ('pro', 'Pro clubs')],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () async {
                if (title.text.trim().isEmpty) return;
                await s.run((r) => r.saveAnnouncement(Announcement(
                      id: const Uuid().v4(),
                      title: title.text.trim(),
                      body: body.text.trim(),
                      audience: audience,
                      published: true,
                      createdAt: DateTime.now(),
                    )));
                title.clear();
                body.clear();
                if (context.mounted) toast(context, 'Announcement published');
              },
              child: const Text('Publish'),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      ListGroup(children: [
        for (final a in s.announcements)
          ListRow(
            leading: const IconCircle(Icons.campaign_outlined),
            title: a.title,
            subtitle: '${a.body}\n${a.audience} · ${_date.format(a.createdAt)}',
            trailing: a.published ? const StatusBadge('LIVE', BadgeKind.paid) : const StatusBadge('DRAFT', BadgeKind.voided),
          ),
      ]),
    ]);
  }
}

// --------------------------------------------------------------------- audit

class AuditPage extends StatefulWidget {
  const AuditPage({super.key});
  @override
  State<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<AuditPage> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    final rows = s.audit
        .where((r) => q.isEmpty || '${r.club} ${r.actor} ${r.summary} ${r.table}'.toLowerCase().contains(q))
        .toList();
    return ListView(padding: const EdgeInsets.all(24), children: [
      SizedBox(
        width: 320,
        child: TextField(
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Filter by club, person or text'),
          onChanged: (v) => setState(() => q = v.toLowerCase()),
        ),
      ),
      const SizedBox(height: 16),
      ClipRRect(
        borderRadius: BorderRadius.circular(R.card),
        child: DsTable(
          header: const ['When', 'Club', 'By', 'Change'],
          flex: const [2, 3, 2, 5],
          rows: [
            for (final r in rows)
              [DateFormat('d MMM, h:mm a').format(r.at), r.club, r.actor, '${r.action.toLowerCase()} · ${r.summary}']
          ],
        ),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ settings

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    return ListView(padding: const EdgeInsets.all(24), children: [
      if (s.site != null) ...[
        _SiteSettingsCard(key: ValueKey(s.site!.updatedAt), site: s.site!),
        const SizedBox(height: 16),
      ],
      PanelCard(
        title: 'Backend',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(Env.hasSupabase ? 'Connected to ${Env.supabaseUrl}' : 'Showing demo data. No Supabase project is connected.',
              style: T.body),
          if (!Env.fromBuild) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BackendScreen())),
              child: const Text('Supabase settings'),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 16),
      PanelCard(
        title: 'Give someone admin access',
        child: SelectableText(
          "insert into public.platform_admins (user_id, role)\n"
          "select id, 'support' from auth.users where email = 'person@example.com';\n\n"
          "-- roles: owner (everything), billing (plans and payments), support (clubs, notes, announcements)",
          style: T.inter(13, 400, C.ink).copyWith(fontFamily: 'monospace'),
        ),
      ),
      if (!s.repo.isDemo) ...[
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: s.signOut, icon: const Icon(Icons.logout), label: const Text('Sign out')),
        ),
      ],
    ]);
  }
}

class _SiteSettingsCard extends StatefulWidget {
  final SiteSettings site;
  const _SiteSettingsCard({super.key, required this.site});
  @override
  State<_SiteSettingsCard> createState() => _SiteSettingsCardState();
}

class _SiteSettingsCardState extends State<_SiteSettingsCard> {
  final _form = GlobalKey<FormState>();
  late final apk = TextEditingController(text: widget.site.apkUrl);
  late final version = TextEditingController(text: widget.site.version);
  late final size = TextEditingController(text: widget.site.apkSize);
  late final play = TextEditingController(text: widget.site.playUrl);
  bool saving = false;

  @override
  void dispose() {
    for (final c in [apk, version, size, play]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => saving = true);
    final s = context.read<AdminState>();
    try {
      await s.run((r) => r.saveSiteSettings(SiteSettings(
            apkUrl: apk.text.trim(),
            playUrl: play.text.trim(),
            version: version.text.trim(),
            apkSize: size.text.trim(),
          )));
      if (mounted) toast(context, 'Download link saved. The website uses it right away.');
    } catch (e) {
      if (mounted) toast(context, '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final site = widget.site;
    final at = site.updatedAt;
    return PanelCard(
      title: 'Website and app download',
      child: Form(
        key: _form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
              'Used by every Download button on the website, the /download short link, and the '
              '"Get the app" buttons on public match and tournament pages.',
              style: T.sub),
          if (!site.available) ...[
            const SizedBox(height: 12),
            const InfoBanner(
              'The app_settings table is not in Supabase yet. Run supabase/migrations/'
                  '20261208050000_app_settings.sql, then reload. Until then the website uses the GitHub release link.',
              kind: BannerKind.warn,
            ),
          ],
          const SizedBox(height: 16),
          TextFormField(
            controller: apk,
            enabled: site.available,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
                labelText: 'Android download link', helperText: 'A direct link to the .apk file, starting with https://'),
            validator: (v) => SiteSettings.checkUrl(v ?? ''),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextFormField(
                controller: version,
                enabled: site.available,
                decoration: const InputDecoration(
                    labelText: 'Version shown on the site', helperText: 'Blank: latest GitHub release'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: size,
                enabled: site.available,
                decoration: const InputDecoration(labelText: 'File size shown', helperText: 'Blank: size of that release'),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextFormField(
            controller: play,
            enabled: site.available,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
                labelText: 'Google Play link (optional)',
                helperText: 'When set, the website also shows a Google Play button.'),
            validator: (v) => SiteSettings.checkUrl(v ?? '', optional: true),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: Text(at == null ? '' : 'Last changed ${DateFormat('d MMM yyyy, h:mm a').format(at.toLocal())}',
                  style: T.sub),
            ),
            FilledButton(
              onPressed: site.available && !saving ? _save : null,
              child: Text(saving ? 'Saving…' : 'Save'),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ----------------------------------------------------------------- payments

/// Payments clubs sent from the app (Easypaisa, JazzCash, bank): check the
/// receipt, then approve (the club gets Pro for the month or year it paid)
/// or reject with a reason the club sees. Below: the accounts clubs pay into.
class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key});
  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  String filter = 'pending';
  String? busyId;

  Future<void> _decide(AdminPayment p, bool approve) async {
    final s = context.read<AdminState>();
    var reason = '';
    if (!approve) {
      final c = TextEditingController(text: 'We could not find this payment. Please check the receipt and send it again.');
      final ok = await confirmDialog(
        context,
        title: 'Reject payment from ${p.clubName}',
        content: TextField(controller: c, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Reason the club will see')),
        yes: 'Reject',
        no: 'Cancel',
        danger: true,
      );
      if (!ok) return;
      reason = c.text.trim();
    }
    setState(() => busyId = p.id);
    try {
      await s.run((r) => r.decidePayment(p.id, approve, reason));
      if (mounted) toast(context, approve ? '${p.clubName} is now Pro' : 'Payment rejected');
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => busyId = null);
    }
  }

  Future<void> _receipt(AdminPayment p) async {
    final s = context.read<AdminState>();
    final url = await s.repo.receiptUrl(p.receiptPath);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 760),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              title: Text('${p.clubName} · PKR ${pkr(p.amount)}'),
              subtitle: Text('${p.payerName}${p.payerNumber.isEmpty ? '' : ' · ${p.payerNumber}'} · ${p.method}'),
              trailing: const CloseButton(),
            ),
            Flexible(
              child: url == null
                  ? const Padding(padding: EdgeInsets.all(32), child: Text('No receipt photo (demo data).'))
                  : InteractiveViewer(child: Image.network(url, fit: BoxFit.contain)),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    final list = s.payments.where((p) => filter == 'all' || p.status == filter).toList();
    return ListView(padding: const EdgeInsets.all(24), children: [
      Wrap(spacing: 8, children: [
        for (final (id, label) in [('pending', 'To approve (${s.paymentsToCheck})'), ('approved', 'Approved'), ('rejected', 'Rejected'), ('all', 'All')])
          ChoiceChip(label: Text(label), selected: filter == id, onSelected: (_) => setState(() => filter = id)),
      ]),
      const SizedBox(height: 16),
      if (list.isEmpty)
        AppCard(child: Text(filter == 'pending' ? 'No payments waiting.' : 'Nothing here yet.', style: T.sub))
      else
        for (final p in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AppCard(
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 320,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(child: Text(p.clubName, style: T.title)),
                        const SizedBox(width: 8),
                        StatusBadge(p.status.toUpperCase(),
                            p.pending ? BadgeKind.due : p.status == 'approved' ? BadgeKind.paid : BadgeKind.over),
                      ]),
                      const SizedBox(height: 4),
                      Text('PKR ${pkr(p.amount)} · Pro ${p.period == 'year' ? 'yearly' : 'monthly'}'
                          '${p.method.isEmpty ? '' : ' · ${p.method}'}', style: T.body),
                      Text('Paid by ${p.payerName}${p.payerNumber.isEmpty ? '' : ' from ${p.payerNumber}'}', style: T.sub),
                      Text('Sent ${_date.format(p.createdAt)} ${DateFormat.Hm().format(p.createdAt)}', style: T.help),
                      if (p.status == 'approved' && p.proUntil != null)
                        Text('Pro until ${_date.format(p.proUntil!)}', style: T.inter(13, 600, C.success)),
                      if (p.status == 'rejected' && p.rejectReason.isNotEmpty) Text('Reason: ${p.rejectReason}', style: T.sub),
                    ]),
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('View receipt'),
                    onPressed: () => _receipt(p),
                  ),
                  if (p.pending) ...[
                    FilledButton.icon(
                      icon: const Icon(Icons.check),
                      label: const Text('Approve'),
                      onPressed: busyId != null ? null : () => _decide(p, true),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: C.danger),
                      onPressed: busyId != null ? null : () => _decide(p, false),
                      child: const Text('Reject'),
                    ),
                  ],
                ],
              ),
            ),
          ),
      const SizedBox(height: 16),
      _PayAccountsCard(key: ValueKey(s.payInfo), info: s.payInfo),
    ]);
  }
}

class _PayAccountsCard extends StatefulWidget {
  final PayInfo info;
  const _PayAccountsCard({super.key, required this.info});
  @override
  State<_PayAccountsCard> createState() => _PayAccountsCardState();
}

class _PayAccountsCardState extends State<_PayAccountsCard> {
  late final rows = [
    for (final m in widget.info.methods)
      (
        kind: ValueNotifier(m.kind),
        title: TextEditingController(text: m.title),
        name: TextEditingController(text: m.accountName),
        number: TextEditingController(text: m.accountNumber),
      )
  ];
  late final note = TextEditingController(text: widget.info.note);
  late final whatsapp = TextEditingController(text: widget.info.whatsapp);
  bool busy = false;

  void _add() => setState(() => rows.add((
        kind: ValueNotifier('easypaisa'),
        title: TextEditingController(text: 'Easypaisa'),
        name: TextEditingController(),
        number: TextEditingController(),
      )));

  Future<void> _save() async {
    final s = context.read<AdminState>();
    final info = PayInfo(
      methods: [
        for (final r in rows)
          if (r.number.text.trim().isNotEmpty)
            PayMethod(
              kind: r.kind.value,
              title: r.title.text.trim().isEmpty ? r.kind.value : r.title.text.trim(),
              accountName: r.name.text.trim(),
              accountNumber: r.number.text.trim(),
            )
      ],
      note: note.text.trim(),
      whatsapp: whatsapp.text.trim(),
    );
    setState(() => busy = true);
    try {
      await s.run((r) => r.savePayInfo(info));
      if (mounted) toast(context, 'Payment accounts saved. The app shows them on the Pro screen.');
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PanelCard(
        title: 'Accounts clubs pay into',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Shown in the app when a club pays for Pro. The club sends money here by hand, then sends the '
              'receipt photo and the payer\'s name, and you approve it above.', style: T.sub),
          const SizedBox(height: 12),
          for (final (i, r) in rows.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ValueListenableBuilder(
                  valueListenable: r.kind,
                  builder: (context, k, _) => DropdownButton<String>(
                    value: k,
                    items: const [
                      DropdownMenuItem(value: 'easypaisa', child: Text('Easypaisa')),
                      DropdownMenuItem(value: 'jazzcash', child: Text('JazzCash')),
                      DropdownMenuItem(value: 'bank', child: Text('Bank')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      if (r.title.text.isEmpty || ['Easypaisa', 'JazzCash', 'Bank'].contains(r.title.text)) {
                        r.title.text = switch (v) { 'jazzcash' => 'JazzCash', 'bank' => 'Bank', _ => 'Easypaisa' };
                      }
                      r.kind.value = v;
                    },
                  ),
                ),
                SizedBox(width: 160, child: TextField(controller: r.title, decoration: const InputDecoration(labelText: 'Shown as'))),
                SizedBox(width: 200, child: TextField(controller: r.name, decoration: const InputDecoration(labelText: 'Account name'))),
                SizedBox(width: 240, child: TextField(controller: r.number, decoration: const InputDecoration(labelText: 'Number / IBAN'))),
                IconButton(
                  tooltip: 'Remove',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => setState(() => rows.removeAt(i)),
                ),
              ]),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(icon: const Icon(Icons.add), label: const Text('Add account'), onPressed: _add),
          ),
          const SizedBox(height: 8),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'Note for clubs (optional)', hintText: 'e.g. Use your club name as the reference')),
          const SizedBox(height: 8),
          TextField(controller: whatsapp, decoration: const InputDecoration(labelText: 'WhatsApp number for questions (optional)')),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton(onPressed: busy ? null : _save, child: const Text('Save accounts')),
          ),
        ]),
      );
}
