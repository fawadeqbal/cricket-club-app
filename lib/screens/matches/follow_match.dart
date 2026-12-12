import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/env.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart' show initialsOf;
import '../../services/live_follow.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// What to tell the person after tapping Follow.
String followMessage(BuildContext context, FollowResult r, {bool live = true}) => context.trr(switch (r) {
      FollowResult.ok => live ? 'lf_on_live' : 'lf_on_upcoming',
      FollowResult.blocked => 'lf_blocked',
      FollowResult.noPush => 'lf_no_push',
      FollowResult.ended => 'lf_ended',
      FollowResult.missing => 'lf_missing',
      FollowResult.failed => 'lf_failed',
    });

Future<void> toggleFollow(BuildContext context, String code, {Map<String, dynamic>? card, required bool live}) async {
  final f = LiveFollow.instance;
  if (f.isFollowing(code)) {
    await f.unfollow(code);
    if (context.mounted) toast(context, context.trr('lf_off'));
    return;
  }
  final r = await f.follow(code, card: card, lang: context.read<AppState>().lang);
  if (context.mounted) toast(context, followMessage(context, r, live: live));
}

/// The bell in a public match's app bar: follow its live score, pinned to
/// this phone's notifications. Filled while following.
class FollowMatchButton extends StatelessWidget {
  final String code;
  final Map<String, dynamic>? card;
  final bool live;
  const FollowMatchButton({super.key, required this.code, this.card, required this.live});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LiveFollow.instance,
        builder: (context, _) {
          final f = LiveFollow.instance;
          final on = f.isFollowing(code);
          final busy = f.isBusy(code);
          return IconButton(
            tooltip: context.tr(on ? 'lf_stop' : 'lf_follow'),
            onPressed: busy ? null : () => toggleFollow(context, code, card: card, live: live),
            icon: busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                    child: Icon(
                      on ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
                      key: ValueKey(on),
                    ),
                  ),
          );
        },
      );
}

/// A shared match link for a match that isn't in this person's clubs: the
/// score, and Follow to pin it to the phone's notifications.
Future<void> showPublicMatchSheet(BuildContext context, String code,
        {Future<Map<String, dynamic>> Function(String code)? load}) =>
    showAppSheet(context, PublicMatchSheet(code: code, load: load));

Future<Map<String, dynamic>> _fetch(String code) async {
  if (!Env.hasSupabase) return {'state': 'missing'};
  final r = await Supabase.instance.client.rpc('public_match', params: {'code': code}).timeout(const Duration(seconds: 15));
  return Map<String, dynamic>.from(r as Map);
}

class PublicMatchSheet extends StatefulWidget {
  final String code;
  final Future<Map<String, dynamic>> Function(String code)? load;
  const PublicMatchSheet({super.key, required this.code, this.load});

  @override
  State<PublicMatchSheet> createState() => _PublicMatchSheetState();
}

class _PublicMatchSheetState extends State<PublicMatchSheet> {
  late Future<Map<String, dynamic>> _data;

  @override
  void initState() {
    super.initState();
    _data = (widget.load ?? _fetch)(widget.code);
  }

  void _retry() => setState(() => _data = (widget.load ?? _fetch)(widget.code));

  Future<void> _web() async {
    final base = Uri.parse(Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/');
    await launchUrl(base.resolve('m/${widget.code}'), mode: LaunchMode.inAppBrowserView);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
        future: _data,
        builder: (context, snap) {
          final Widget body;
          if (snap.connectionState != ConnectionState.done) {
            body = const _Loading();
          } else if (snap.hasError || snap.data?['state'] != 'ok' || snap.data?['card'] is! Map) {
            final private = snap.data?['state'] == 'private';
            body = _NotFound(
              title: context.tr('lf_not_found'),
              sub: private ? context.tr('lf_private', {'club': '${snap.data?['club'] ?? ''}'}) : context.tr('lf_not_found_sub'),
              onRetry: snap.hasError ? _retry : null,
            );
          } else {
            body = _MatchBody(
              code: widget.code,
              club: '${snap.data!['club'] ?? ''}',
              card: Map<String, dynamic>.from(snap.data!['card'] as Map),
              onWeb: _web,
            );
          }
          return AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(duration: const Duration(milliseconds: 180), child: body),
          );
        },
      );
}

class _MatchBody extends StatelessWidget {
  final String code, club;
  final Map<String, dynamic> card;
  final VoidCallback onWeb;
  const _MatchBody({required this.code, required this.club, required this.card, required this.onWeb});

  @override
  Widget build(BuildContext context) {
    final status = '${card['status'] ?? ''}';
    final live = status == 'live', upcoming = status == 'upcoming';
    final summary = (card['summary'] as Map?) ?? const {};
    final a = (summary['a'] as Map?) ?? const {}, b = (summary['b'] as Map?) ?? const {};
    final lead = summary['lead'] == 'B' ? b : a, other = summary['lead'] == 'B' ? a : b;
    final line = '${summary['line'] ?? ''}';
    final badge = live
        ? const StatusBadge.live()
        : StatusBadge(context.tr(upcoming ? 'lf_upcoming' : 'lf_result').toUpperCase(), upcoming ? BadgeKind.voided : BadgeKind.paid);

    Widget teamRow(Map t, {required bool first}) {
      final score = '${t['score'] ?? ''}';
      return Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Expanded(
          child: Text('${t['name'] ?? ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: T.grotesk(first ? 18 : 16, first ? 700 : 500, first ? Colors.white : const Color(0xFF9FC9B7))),
        ),
        if (score.isNotEmpty) ...[
          Text(score, style: T.grotesk(first ? 26 : 18, 700, first ? Colors.white : const Color(0xFF9FC9B7))),
          if ('${t['overs'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Text('(${t['overs']})', style: T.inter(13, 400, const Color(0xFFCFE7DC))),
            ),
        ],
      ]);
    }

    return Padding(
      key: const ValueKey('match'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Avatar(initialsOf(club.isEmpty ? '?' : club), size: 32),
          const SizedBox(width: 10),
          Expanded(child: Text(club, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.title)),
          badge,
        ]),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          decoration: BoxDecoration(color: C.g700, borderRadius: BorderRadius.circular(R.card)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${card['comp'] ?? ''}', style: T.inter(12, 500, const Color(0xFFCFE7DC))),
            const SizedBox(height: 8),
            teamRow(lead, first: true),
            const SizedBox(height: 4),
            teamRow(other, first: false),
            if (line.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(line, style: T.inter(13, live ? 400 : 700, live ? const Color(0xFFCFE7DC) : Colors.white)),
            ],
          ]),
        ),
        const SizedBox(height: 14),
        if (live || upcoming) _FollowPanel(code: code, card: card, live: live),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: onWeb,
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: Text(context.tr('lf_open_web')),
        ),
      ]),
    );
  }
}

class _FollowPanel extends StatelessWidget {
  final String code;
  final Map<String, dynamic> card;
  final bool live;
  const _FollowPanel({required this.code, required this.card, required this.live});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LiveFollow.instance,
        builder: (context, _) {
          final f = LiveFollow.instance;
          final on = f.isFollowing(code), busy = f.isBusy(code);
          return AppCard(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: on ? C.g700 : C.g50, borderRadius: BorderRadius.circular(12)),
                  child: Icon(on ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
                      color: on ? Colors.white : C.g700, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(context.tr(on ? 'lf_following' : 'lf_follow'), style: T.title),
                    const SizedBox(height: 2),
                    Text(context.tr(live ? 'lf_why' : 'lf_why_upcoming'), style: T.sub),
                  ]),
                ),
              ]),
              const SizedBox(height: 12),
              SizedBox(
                height: 48,
                child: on
                    ? OutlinedButton.icon(
                        onPressed: () => toggleFollow(context, code, card: card, live: live),
                        icon: const Icon(Icons.notifications_off_outlined, size: 20),
                        label: Text(context.tr('lf_stop')),
                      )
                    : FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: C.g700),
                        onPressed: busy ? null : () => toggleFollow(context, code, card: card, live: live),
                        icon: busy
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.notifications_active_outlined, size: 20),
                        label: Text(context.tr('lf_follow')),
                      ),
              ),
            ]),
          );
        },
      );
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) => Padding(
        key: const ValueKey('loading'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Text(context.tr('lf_loading'), style: T.sub),
          ]),
          const SizedBox(height: 14),
          Container(height: 120, decoration: BoxDecoration(color: C.skel, borderRadius: BorderRadius.circular(R.card))),
        ]),
      );
}

class _NotFound extends StatelessWidget {
  final String title, sub;
  final VoidCallback? onRetry;
  const _NotFound({required this.title, required this.sub, this.onRetry});
  @override
  Widget build(BuildContext context) => Padding(
        key: const ValueKey('missing'),
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const IconCircle(Icons.link_off_rounded),
          const SizedBox(height: 12),
          Text(title, style: T.h2, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(sub, style: T.sub, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: Text(context.tr('lf_retry'))),
          ],
        ]),
      );
}
