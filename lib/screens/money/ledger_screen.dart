import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/swipe_row.dart';
import 'add_entry_screen.dart';
import 'entry_detail_screen.dart';
import 'statement_screen.dart';

class LedgerScreen extends StatefulWidget {
  const LedgerScreen({super.key});
  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  bool searching = false;
  String query = '';
  late DateTime month;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    month = DateTime(n.year, n.month, 1);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return FabScroll(child: DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: searching
              ? TextField(
                  autofocus: true,
                  style: T.inter(16, 400, Colors.white),
                  cursorColor: Colors.white,
                  decoration: InputDecoration(
                    hintText: context.tr('search'),
                    hintStyle: T.inter(16, 400, C.tabInactive),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onChanged: (v) => setState(() => query = v.toLowerCase()),
                )
              : Text(context.tr('money')),
          actions: [
            // While searching, an X closes the search field; otherwise
            // Search and Statement sit in the ⋮.
            if (searching)
              IconButton(
                tooltip: context.tr('close'),
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  searching = false;
                  query = '';
                }),
              )
            else
              AppMenuButton<String>(
                onSelected: (v) {
                  if (v == 'search') {
                    setState(() {
                      searching = true;
                      query = '';
                    });
                  } else {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const StatementScreen()));
                  }
                },
                items: [
                  AppMenuItem(value: 'search', icon: Icons.search, label: context.tr('search')),
                  AppMenuItem(value: 'statement', icon: Icons.receipt_long_outlined, label: context.tr('statement')),
                ],
              ),
          ],
          bottom: GreenTabs([context.tr('all'), context.tr('in'), context.tr('out')]),
        ),
        floatingActionButton: AutoFab(
          icon: Icons.add,
          label: context.tr('add_entry'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AddEntryScreen())),
        ),
        body: TabBarView(children: [
          _list(context, s, null),
          _list(context, s, Direction.inflow),
          _list(context, s, Direction.outflow),
        ]),
      ),
    ));
  }

  Widget _list(BuildContext context, AppState s, Direction? dir) {
    final next = DateTime(month.year, month.month + 1, 1);
    final entries = s.entriesNewestFirst.where((e) {
      if (dir != null && e.direction != dir) return false;
      if (query.isNotEmpty) {
        return '${e.partyName} ${e.category} ${e.note} ${e.amount}'.toLowerCase().contains(query);
      }
      return !e.date.isBefore(month) && e.date.isBefore(next);
    }).toList();

    final groups = <String, List<MoneyEntry>>{};
    final today = DateTime.now();
    for (final e in entries) {
      final k = DateUtils.isSameDay(e.date, today)
          ? context.tr('today')
          : DateFormat('d MMM', s.lang).format(e.date);
      groups.putIfAbsent(k, () => []).add(e);
    }

    return BallRefresh(onRefresh: s.syncNow, child: ListView(padding: Insets.fabList, children: [
      if (query.isEmpty)
        Row(children: [
          IconButton(
            icon: const Icon(Icons.chevron_left),
            onPressed: () => setState(() => month = DateTime(month.year, month.month - 1, 1)),
          ),
          Flexible(child: AppChip(label: DateFormat.yMMMM(s.lang).format(month))),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            onPressed: () => setState(() => month = DateTime(month.year, month.month + 1, 1)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '${context.tr('balance')} ', style: T.sub),
                TextSpan(text: pkr(s.balance), style: T.grotesk(15, 700, C.ink)),
              ]),
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ]),
      if (entries.isEmpty)
        EmptyState(
          icon: Icons.account_balance_wallet_outlined,
          title: context.tr('no_entries'),
          subtitle: context.tr('no_entries_sub'),
        ),
      for (final g in groups.entries) ...[
        const SizedBox(height: 10),
        SectionLabel(g.key),
        const SizedBox(height: 8),
        ListGroup(children: [for (final e in g.value) EntryRow(entry: e)]),
      ],
    ]));
  }
}

class EntryRow extends StatelessWidget {
  final MoneyEntry entry;
  const EntryRow({super.key, required this.entry});
  @override
  Widget build(BuildContext context) {
    final e = entry;
    final initials = initialsOf(e.partyName);
    final pic = e.partyType == PartyType.sponsor
        ? PicRef.sponsor(e.partyName)
        : e.memberId == null
            ? null
            : PicRef.person(e.memberId!);
    final canWrite = const ['owner', 'admin', 'treasurer'].contains(context.read<AppState>().myRole);
    void open() => Navigator.push(context, MaterialPageRoute(builder: (_) => EntryDetailScreen(entryId: e.id)));
    return SwipeRow(
      title: e.partyName,
      subtitle: [signedPkr(e.isIn ? e.amount : -e.amount), e.category].join(' · '),
      leading: e.isIn ? Avatar(initials, pic: pic) : Avatar.out(initials, pic: pic),
      quick: [QuickAction.open(context, open)],
      start: e.voided || !canWrite
          ? null
          : SwipeAction.edit(
              context, () => Navigator.push(context, MaterialPageRoute(builder: (_) => AddEntryScreen(existing: e)))),
      end: [
        if (!e.voided && canWrite) SwipeAction.voidEntry(context, () => voidEntryAsking(context, e)),
      ],
      child: ListRow(
        leading: e.isIn ? Avatar(initials, pic: pic) : Avatar.out(initials, pic: pic),
        title: e.partyType == PartyType.donor
            ? '${e.partyName} (${context.tr('donor').toLowerCase()})'
            : e.partyType == PartyType.sponsor
                ? '${e.partyName} (${context.tr('sponsor').toLowerCase()})'
                : e.partyName,
        titleStyle: e.voided
            ? T.title.copyWith(decoration: TextDecoration.lineThrough, color: C.muted)
            : null,
        subtitle: [e.category, if (e.note.isNotEmpty) e.note, e.method].join(' · '),
        trailing: e.voided
            ? StatusBadge(context.tr('void').toUpperCase(), BadgeKind.voided)
            : Text(signedPkr(e.isIn ? e.amount : -e.amount),
                style: T.grotesk(15, 700, e.isIn ? C.success : C.danger)),
        onTap: open,
      ),
    );
  }
}
