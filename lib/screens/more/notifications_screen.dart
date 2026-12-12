import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../services/deep_links.dart';
import '../../services/notifications.dart';
import '../../services/push.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/swipe_row.dart';
import '../open_target.dart';
import 'notification_settings_screen.dart';

/// The inbox behind the bell: every alert for this person, newest first,
/// in Today / Yesterday / Earlier, with chips for each kind. Unread rows are
/// tinted with a dot. A tap opens what it's about; swipe left to delete
/// (with Undo), right to mark read or unread.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  NoticeFilter _filter = NoticeFilter.all;
  final _center = NotificationCenter.instance;

  @override
  void initState() {
    super.initState();
    _center.addListener(_changed);
    Push.instance.addListener(_changed);
    unawaited(Push.instance.clearTray());
    if (!_center.loaded) {
      unawaited(_center.attach(context.read<AppState>()));
    } else {
      unawaited(_center.refresh());
    }
  }

  @override
  void dispose() {
    _center.removeListener(_changed);
    Push.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _open(AppNotice n) async {
    if (!n.read) unawaited(_center.markRead([n.id]));
    final t = targetOfLink(n.link);
    if (t == null || t is ScreenTarget && t.name == 'notifications') return;
    await openTarget(context, t, clubId: n.clubId);
  }

  void _delete(AppNotice n) {
    _center.hide(n.id);
    var undone = false;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(context.trr('nt_deleted')),
        action: SnackBarAction(
          label: context.trr('nt_undo'),
          onPressed: () {
            undone = true;
            _center.undo(n.id);
          },
        ),
      ));
    Future.delayed(const Duration(seconds: 5), () {
      if (!undone) _center.commit(n.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final all = _center.visible;
    final list = _filter == NoticeFilter.all ? all : all.where((n) => n.filter == _filter).toList();
    final push = Push.instance;
    final askPush = push.available && push.allowed == false;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final groups = <(String, List<AppNotice>)>[
      ('nt_today', [for (final n in list) if (!n.at.isBefore(today)) n]),
      ('nt_yesterday', [
        for (final n in list)
          if (n.at.isBefore(today) && !n.at.isBefore(today.subtract(const Duration(days: 1)))) n
      ]),
      ('nt_earlier', [for (final n in list) if (n.at.isBefore(today.subtract(const Duration(days: 1)))) n]),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('notifications')),
        actions: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _center.unread == 0
                ? const SizedBox.shrink()
                : TextButton(
                    key: const ValueKey('mark-all'),
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: () {
                      Haptic.tick();
                      _center.markAllRead();
                    },
                    child: Text(context.tr('nt_mark_all'), style: T.inter(14, 600, Colors.white)),
                  ),
          ),
          IconButton(
            tooltip: context.tr('nt_settings'),
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute<void>(builder: (_) => const NotificationSettingsScreen())),
          ),
        ],
      ),
      body: Column(children: [
        _Chips(
          value: _filter,
          count: _center.unreadIn,
          onChanged: (f) => setState(() => _filter = f),
        ),
        if (_center.stale) InfoBanner(context.tr('nt_offline')),
        Expanded(
          child: BallRefresh(
            onRefresh: () async {
              if (_center.demo) {
                await _center.attach(s);
              } else {
                await _center.refresh();
              }
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(Sp.l, Sp.s, Sp.l, Sp.xxl),
              children: [
                if (askPush) _AskCard(onTap: push.ask),
                if (!_center.loaded)
                  for (var i = 0; i < 5; i++)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: Skeleton(height: 64),
                    )
                else if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 48),
                    child: EmptyState(
                      icon: Icons.notifications_none_rounded,
                      title: context.tr(_filter == NoticeFilter.all ? 'nt_empty' : 'nt_empty_filter'),
                      subtitle: context.tr('nt_empty_sub'),
                    ),
                  )
                else
                  for (final (label, items) in groups)
                    if (items.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
                        child: Text(context.tr(label).toUpperCase(),
                            style: T.inter(12, 700, C.muted).copyWith(letterSpacing: .6)),
                      ),
                      ListGroup(children: [
                        for (final n in items)
                          SwipeRow(
                            key: ValueKey(n.id),
                            title: n.title,
                            subtitle: n.body,
                            leading: NoticeIcon(n.kind),
                            quick: [
                              if (targetOfLink(n.link) != null) QuickAction.open(context, () => _open(n)),
                              QuickAction(
                                icon: n.read ? Icons.mark_email_unread_outlined : Icons.drafts_outlined,
                                label: context.trr(n.read ? 'nt_mark_unread' : 'nt_mark_read'),
                                onTap: () => _center.markRead([n.id], read: !n.read),
                              ),
                            ],
                            start: SwipeAction(
                              icon: n.read ? Icons.mark_email_unread_outlined : Icons.drafts_outlined,
                              label: context.tr(n.read ? 'nt_mark_unread' : 'nt_mark_read'),
                              color: C.g600,
                              onTap: () => _center.markRead([n.id], read: !n.read),
                            ),
                            end: [SwipeAction.delete(context, () => _delete(n))],
                            child: NoticeRow(notice: n, onTap: () => _open(n)),
                          ),
                      ]),
                    ],
                if (_center.demo && list.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(context.tr('nt_demo'), style: T.help, textAlign: TextAlign.center),
                  ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

/// The chips under the bar: All, Matches, Money, Club, Pro, each with its
/// unread count.
class _Chips extends StatelessWidget {
  final NoticeFilter value;
  final int Function(NoticeFilter) count;
  final ValueChanged<NoticeFilter> onChanged;
  const _Chips({required this.value, required this.count, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final labels = {
      NoticeFilter.all: 'nt_all',
      NoticeFilter.matches: 'nt_matches',
      NoticeFilter.money: 'nt_money',
      NoticeFilter.club: 'nt_club',
      NoticeFilter.pro: 'nt_pro',
    };
    return Container(
      color: C.ground,
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Sp.l, 8, Sp.l, 8),
        children: [
          for (final e in labels.entries) ...[
            AppChip(
              label: context.tr(e.value),
              selected: e.key == value,
              onTap: () => onChanged(e.key),
              icon: count(e.key) == 0 ? null : _Count(count(e.key), on: e.key == value),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _Count extends StatelessWidget {
  final int n;
  final bool on;
  const _Count(this.n, {required this.on});
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 18),
        height: 18,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(color: on ? Colors.white : C.danger, borderRadius: BorderRadius.circular(9)),
        alignment: Alignment.center,
        child: Text(n > 99 ? '99+' : '$n', style: T.inter(11, 700, on ? C.g700 : Colors.white)),
      );
}

/// "Turn on alerts": the phone's permission, asked from a card the person
/// chooses to tap rather than as soon as the app opens.
class _AskCard extends StatelessWidget {
  final Future<bool> Function() onTap;
  const _AskCard({required this.onTap});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 4, top: 4),
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(R.card)),
        child: Row(children: [
          const Icon(Icons.notifications_active_outlined, color: C.gold, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('nt_ask_title'), style: T.inter(14, 700, Colors.white)),
              const SizedBox(height: 2),
              Text(context.tr('nt_ask_body'), style: T.inter(12.5, 400, Colors.white.withValues(alpha: .85))),
            ]),
          ),
          const SizedBox(width: 10),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: C.gold,
              foregroundColor: C.g900,
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button)),
            ),
            onPressed: () async {
              final ok = await onTap();
              if (!ok && context.mounted) toast(context, context.trr('nt_blocked'));
            },
            child: Text(context.tr('nt_ask_btn'), style: T.inter(13, 700, C.g900)),
          ),
        ]),
      );
}

/// The round icon for each kind of alert, in the app's status colours.
class NoticeIcon extends StatelessWidget {
  final String kind;
  final double size;
  const NoticeIcon(this.kind, {super.key, this.size = 40});
  @override
  Widget build(BuildContext context) {
    final (icon, bg, fg) = switch (kind) {
      'match_reminder' => (Icons.event_rounded, C.g100, C.g700),
      'match_live' => (Icons.sensors_rounded, C.overBg, C.overFg),
      'match_result' => (Icons.emoji_events_outlined, const Color(0xFFFFF4D1), const Color(0xFF8A6100)),
      'payment' => (Icons.south_west_rounded, C.paidBg, C.paidFg),
      'dues' => (Icons.payments_outlined, C.dueBg, C.dueFg),
      'member_joined' => (Icons.person_add_alt_1_outlined, C.voidBg, C.keyDefault),
      'pro_reward' || 'invite_used' => (Icons.card_giftcard_rounded, const Color(0xFFFFF4D1), const Color(0xFF8A6100)),
      'trial_ending' || 'pro_ending' || 'pro_expired' => (Icons.workspace_premium_outlined, C.dueBg, C.dueFg),
      'plan_changed' || 'trial_extended' || 'payment_approved' => (Icons.workspace_premium_rounded, C.g100, C.g700),
      'payment_rejected' => (Icons.receipt_long_outlined, const Color(0xFFFDE8E8), C.danger),
      'club_status' => (Icons.shield_outlined, C.voidBg, C.keyDefault),
      'offer' => (Icons.local_offer_outlined, const Color(0xFFFFF4D1), const Color(0xFF8A6100)),
      'announcement' => (Icons.campaign_outlined, const Color(0xFFE3ECFB), C.four),
      _ => (Icons.notifications_none_rounded, C.g100, C.g700),
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Icon(icon, color: fg, size: size * .5),
    );
  }
}

/// One alert: icon, title, a line or two, when, and a dot while unread.
/// Pro alerts carry their button (Renew Pro, See rewards).
class NoticeRow extends StatelessWidget {
  final AppNotice notice;
  final VoidCallback? onTap;
  final DateTime? now;
  const NoticeRow({super.key, required this.notice, this.onTap, this.now});

  @override
  Widget build(BuildContext context) {
    final n = notice;
    final lang = context.watch<AppState>().lang;
    final t = now ?? DateTime.now();
    final when = t.difference(n.at).inHours < 12 && n.at.day == t.day
        ? (t.difference(n.at).inMinutes < 60 ? context.since(n.at, now: t, suffix: true) : clockText(lang, n.at))
        : t.difference(n.at).inDays < 6
            ? '${DateFormat.E(lang).format(n.at)} · ${clockText(lang, n.at)}'
            : DateFormat.MMMd(lang).format(n.at);
    final action = switch (n.kind) {
      'trial_ending' || 'pro_ending' || 'pro_expired' => 'nt_renew',
      'pro_reward' || 'invite_used' => 'nt_see_rewards',
      'payment_rejected' => 'nt_pay_again',
      'offer' when n.link == 'pro' => 'nt_get_pro',
      'offer' when n.link == 'invite' => 'nt_invite_clubs',
      'offer' when n.link.startsWith('url:') => 'nt_open',
      _ => null,
    };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      color: n.read ? Colors.white : C.g50,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            NoticeIcon(n.kind),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: T.inter(14.5, n.read ? 500 : 650, C.ink).copyWith(height: 1.3)),
                if (n.body.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  // An offer keeps its last line (the promo code) in view.
                  Text(n.body, maxLines: n.kind == 'offer' ? 4 : 2, overflow: TextOverflow.ellipsis, style: T.sub),
                ],
                if (action != null) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 32,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: C.g700,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: onTap,
                      child: Text(context.tr(action), style: T.inter(12.5, 600, Colors.white)),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(when, style: T.inter(11.5, 400, C.muted)),
              ]),
            ),
            const SizedBox(width: 8),
            AnimatedScale(
              scale: n.read ? 0 : 1,
              duration: const Duration(milliseconds: 200),
              child: Container(
                margin: const EdgeInsets.only(top: 6),
                width: 9,
                height: 9,
                decoration: const BoxDecoration(color: C.g600, shape: BoxShape.circle),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The bell in Home's bar, with a red count of unread alerts that pops when
/// it changes.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: NotificationCenter.instance,
      builder: (context, _) {
        final n = NotificationCenter.instance.unread;
        return IconButton(
          tooltip: context.tr('notifications'),
          onPressed: () => Navigator.push(
              context, MaterialPageRoute<void>(builder: (_) => const NotificationsScreen())),
          icon: Stack(clipBehavior: Clip.none, children: [
            Icon(n > 0 ? Icons.notifications_rounded : Icons.notifications_outlined),
            Positioned(
              top: -5,
              right: -7,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                transitionBuilder: (c, a) =>
                    ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
                child: n == 0
                    ? const SizedBox.shrink(key: ValueKey(0))
                    : Container(
                        key: ValueKey(n),
                        constraints: const BoxConstraints(minWidth: 18),
                        height: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE53935),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: C.g700, width: 2),
                        ),
                        alignment: Alignment.center,
                        child: Text(n > 9 ? '9+' : '$n', style: T.inter(10, 700, Colors.white)),
                      ),
              ),
            ),
          ]),
        );
      },
    );
  }
}
