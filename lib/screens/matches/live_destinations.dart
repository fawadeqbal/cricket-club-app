import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../live/live_stream.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

String _kindLabel(BuildContext context, String kind) => context.tr('dest_$kind');

/// What a destination is called on screen: the scorer's name, or its kind.
String destinationTitle(BuildContext context, LiveDestination d) =>
    d.name.trim().isEmpty ? _kindLabel(context, d.kind) : d.name.trim();

/// Who can watch a connected page's or profile's video. A page has no
/// friends, and its "only me" is only the page's admins.
List<String> audiencesFor(LiveDestination d) =>
    d.kind == 'profile' ? const ['public', 'friends', 'only_me'] : const ['public', 'only_me'];

String audienceLabel(BuildContext context, LiveDestination d, [String? a]) {
  final x = a ?? d.audience;
  return context.tr(x == 'only_me' && d.kind != 'profile' ? 'fbl_aud_admins' : 'fbl_aud_$x');
}

IconData _audienceIcon(String a) => switch (a) {
      'friends' => Icons.people_outline,
      'only_me' => Icons.lock_outline,
      _ => Icons.public,
    };

/// Asks who can watch, and saves it for the club. True when it changed.
Future<bool> pickAudience(BuildContext context, LiveSettings settings, LiveDestination d) async {
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(ctx.tr('fbl_audience'), style: T.title),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(destinationTitle(ctx, d), style: T.sub),
        ),
        for (final a in audiencesFor(d))
          ListTile(
            leading: Icon(_audienceIcon(a), color: C.g700),
            title: Text(audienceLabel(ctx, d, a), style: T.inter(15, 600, C.ink)),
            subtitle: Text(
                ctx.tr(a == 'only_me' && d.kind != 'profile' ? 'fbl_aud_admins_sub' : 'fbl_aud_${a}_sub'),
                style: T.inter(12, 400, C.muted)),
            trailing: a == d.audience ? const Icon(Icons.check, color: C.g700) : null,
            onTap: () => Navigator.pop(ctx, a),
          ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (picked == null || picked == d.audience) return false;
  d.audience = picked;
  try {
    // Offline, it stays on this phone and is saved for the club later.
    await settings.saveDestination(d);
  } catch (_) {
    if (context.mounted) toast(context, context.tr('fbl_save_failed'));
  }
  return true;
}

IconData kindIcon(String kind) => switch (kind) {
      'profile' => Icons.person_outline,
      'group' => Icons.groups_outlined,
      _ => Icons.flag_outlined,
    };

/// One Facebook account and the profile and pages connected with it.
class FbAccountGroup {
  final String key;
  final String name;
  final List<LiveDestination> items;
  const FbAccountGroup(this.key, this.name, this.items);
}

/// Connected pages and profiles listed under the Facebook account each came
/// from, the profile first. [other] names a group whose account isn't known
/// (connected before accounts were kept).
List<FbAccountGroup> groupByAccount(Iterable<LiveDestination> list, {String other = ''}) {
  final keys = <String>[];
  final byKey = <String, List<LiveDestination>>{};
  for (final d in list) {
    final k = d.accountId ?? (d.accountName == null ? '' : 'name:${d.accountName}');
    if (!byKey.containsKey(k)) keys.add(k);
    (byKey[k] ??= []).add(d);
  }
  return [
    for (final k in keys)
      () {
        final items = byKey[k]!..sort((a, b) => (a.kind == 'profile' ? 0 : 1).compareTo(b.kind == 'profile' ? 0 : 1));
        final named = items.map((d) => d.accountName).whereType<String>().where((n) => n.trim().isNotEmpty).firstOrNull;
        final profile = items.where((d) => d.kind == 'profile').firstOrNull;
        return FbAccountGroup(k, named ?? (profile == null ? other : profile.name), items);
      }(),
  ];
}

/// A round badge with a person's or page's initials.
class FbAvatar extends StatelessWidget {
  final String name;
  final bool profile;
  final double size;
  const FbAvatar(this.name, {super.key, this.profile = false, this.size = 40});
  @override
  Widget build(BuildContext context) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final ini = words.isEmpty
        ? '?'
        : words.length == 1
            ? words.first.substring(0, words.first.length < 2 ? words.first.length : 2).toUpperCase()
            : (words[0][0] + words[1][0]).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: profile ? const Color(0xFFE7F0FE) : C.g50,
        shape: profile ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: profile ? null : BorderRadius.circular(size * .28),
      ),
      child: Text(ini, style: T.inter(size * .36, 700, profile ? const Color(0xFF1877F2) : C.g700)),
    );
  }
}

/// The connected pages and profiles, grouped under each Facebook account,
/// one picked. Pages are connected and managed in More › Facebook live.
class DestinationList extends StatefulWidget {
  final LiveSettings settings;
  final VoidCallback? onChanged;
  const DestinationList({super.key, required this.settings, this.onChanged});
  @override
  State<DestinationList> createState() => _DestinationListState();
}

class _DestinationListState extends State<DestinationList> {
  LiveSettings get s => widget.settings;

  Future<void> _pick(LiveDestination d) async {
    setState(() => s.currentId = d.id);
    await s.save();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final cur = s.current;
    final groups = groupByAccount(s.connected, other: context.tr('fbl_account_other'));
    if (groups.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(12)),
        child: Text(context.tr('no_destinations'), style: T.sub),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final g in groups) ...[
        if (groups.length > 1 || g.name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Text(g.name.isEmpty ? context.tr('fbl_account_other') : g.name, style: T.inter(12, 700, C.muted)),
          ),
        ListGroup(children: [
          for (final d in g.items)
            ListTile(
              onTap: () => _pick(d),
              leading: Icon(
                d.id == cur?.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: d.id == cur?.id ? C.g700 : C.muted,
              ),
              title: Row(children: [
                Icon(kindIcon(d.kind), size: 18, color: C.g700),
                const SizedBox(width: 6),
                Flexible(child: Text(destinationTitle(context, d), style: T.title, overflow: TextOverflow.ellipsis)),
              ]),
              subtitle: Text(
                  '${context.tr(d.kind == 'profile' ? 'fbl_kind_profile' : 'fbl_kind_page')} · ${audienceLabel(context, d)}',
                  style: T.sub),
            ),
        ]),
        const SizedBox(height: 8),
      ],
    ]);
  }
}

/// Where a connected account's login stands: fine, ending within a week, or
/// already ended (Facebook asks for a new login about every 60 days).
enum LoginState { ok, soon, over }

LoginState loginState(DateTime? ends, DateTime now) {
  if (ends == null) return LoginState.ok;
  if (!ends.isAfter(now)) return LoginState.over;
  return ends.difference(now) <= const Duration(days: 7) ? LoginState.soon : LoginState.ok;
}

/// When the login behind [g] ends: the earliest of its places, from the
/// server's accounts ([logins], by account id, page id or place id).
DateTime? loginEnds(FbAccountGroup g, Map<String, DateTime> logins) {
  DateTime? first;
  for (final d in g.items) {
    final t = logins[d.accountId ?? d.fbPageId ?? d.id];
    if (t != null && (first == null || t.isBefore(first))) first = t;
  }
  return first;
}
