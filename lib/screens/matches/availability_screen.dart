import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../public/share_sheet.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../services/live_follow.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'follow_match.dart';
import 'new_match_screen.dart';

/// "Who's coming Sunday?" Yes / No / Maybe per member.
class AvailabilityScreen extends StatelessWidget {
  final String matchId;
  const AvailabilityScreen({super.key, required this.matchId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = s.data.matches.firstWhere((x) => x.id == matchId);
    final members = s.data.members.where((x) => x.active).toList();
    int count(String a) => m.availability.values.where((v) => v == a).length;
    final when = DateFormat('EEEE d MMMM · h:mm a', s.lang).format(m.startsAt);

    void set(Member mem, String a) {
      m.availability[mem.id] = a;
      s.saveMatch(m);
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('availability')), actions: [
        ListenableBuilder(
          listenable: LiveFollow.instance,
          builder: (context, _) {
            final code = shortCode(m.id);
            final follow = m.isPublic && m.status != MatchStatus.completed && s.connected;
            return AppMenuButton<String>(
              onSelected: (v) => switch (v) {
                'ask' => ExportService.whatsapp(withAppLink(
                    context.read<AppState>().lang,
                    "Who's coming? ${m.teamA} vs ${m.teamB}, $when at ${m.ground}. Reply Yes / No / Maybe.",
                    'availability')),
                'follow' => toggleFollow(context, code, card: m.publicCard, live: m.status == MatchStatus.live),
                'link' => showMatchShare(context, m),
                _ => null,
              },
              items: [
                AppMenuItem(value: 'ask', icon: Icons.share, label: context.tr('hdr_ask_whatsapp')),
                AppMenuItem(value: 'link', icon: Icons.link, label: context.tr('share_link')),
                if (follow) followMenuItem(context, code, dividerAbove: true),
              ],
            );
          },
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${m.teamA} ${context.tr('vs')} ${m.teamB}', style: T.h2),
            Text('$when · ${m.ground}', style: T.sub),
            const SizedBox(height: 12),
            Row(children: [
              _count(context.tr('yes'), count('yes'), C.success),
              _count(context.tr('maybe'), count('maybe'), C.warn),
              _count(context.tr('no'), count('no'), C.danger),
            ]),
          ]),
        ),
        const SizedBox(height: 12),
        ListGroup(children: [
          for (final mem in members)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Avatar(mem.initials, size: 36, pic: PicRef.person(mem.id)),
                const SizedBox(width: 10),
                Expanded(child: Text(mem.name, style: T.title, overflow: TextOverflow.ellipsis)),
                for (final (a, label) in [('yes', context.tr('yes')), ('maybe', '?'), ('no', context.tr('no'))])
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: AppChip(
                      label: label,
                      selected: m.availability[mem.id] == a,
                      onTap: () => set(mem, a),
                    ),
                  ),
              ]),
            ),
        ]),
        const SizedBox(height: 16),
        if (m.kind == 'match')
          FilledButton(
            onPressed: () => Navigator.pushReplacement(
                context, MaterialPageRoute(builder: (_) => NewMatchScreen(existing: m))),
            child: Text(context.tr('start')),
          ),
      ]),
    );
  }

  Widget _count(String k, int v, Color c) => Expanded(
        child: Column(children: [
          Text('$v', style: T.grotesk(26, 700, c)),
          Text(k, style: T.sub),
        ]),
      );
}
