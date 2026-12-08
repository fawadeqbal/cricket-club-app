import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Activity built from club data: dues, upcoming matches, recent entries.
/// Push notifications (FCM) are sent by the send-reminders job on Supabase.
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = DateTime.now();
    final dues = s.duesFor(DateTime(now.year, now.month, 1));
    final upcoming = s.data.matches.where((m) => m.status == MatchStatus.upcoming && m.startsAt.isAfter(now)).toList();
    final recent = s.entriesNewestFirst.take(5);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('notifications'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ListGroup(children: [
          if (dues.isNotEmpty)
            ListRow(
              leading: const IconCircle(Icons.payments_outlined, bg: C.dueBg, fg: C.dueFg),
              title: context.tr('dues_card_title', {'n': dues.length, 'amt': pkr(dues.fold<int>(0, (a, d) => a + d.owed))}),
              subtitle: DateFormat.yMMMM(s.lang).format(now),
            ),
          for (final m in upcoming)
            ListRow(
              leading: const IconCircle(Icons.event),
              title: '${m.teamA} ${context.tr('vs')} ${m.teamB}',
              subtitle: DateFormat('EEE d MMM · h:mm a', s.lang).format(m.startsAt),
            ),
          for (final e in recent)
            ListRow(
              leading: IconCircle(e.isIn ? Icons.south_west : Icons.north_east,
                  bg: e.isIn ? C.paidBg : C.overBg, fg: e.isIn ? C.paidFg : C.overFg),
              title: '${e.partyName} · ${signedPkr(e.isIn ? e.amount : -e.amount)}',
              subtitle: '${e.category} · ${DateFormat.MMMd(s.lang).format(e.date)}',
            ),
        ]),
      ]),
    );
  }
}
