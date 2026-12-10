import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../live/fans.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// "On the stream": what the fans on Facebook are doing (watching, reacting,
/// commenting), what of it shows on the video, and fan polls.
class FansScreen extends StatefulWidget {
  final CameraLinkController controller;

  /// Polls that fit the match as it stands now.
  final List<FanPoll> Function() polls;
  const FansScreen({super.key, required this.controller, required this.polls});
  @override
  State<FansScreen> createState() => _FansScreenState();
}

class _FansScreenState extends State<FansScreen> {
  Timer? _tick;
  CameraLinkController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    // The comment on the video counts down.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _changed());
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = c.active;
    final fans = l?.fans;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('fans_title'))),
      body: l == null
          ? EmptyState(
              icon: Icons.videocam_off_outlined, title: context.tr('cam_ended'), subtitle: context.tr('fans_ended'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                _Counts(fans: fans),
                const SizedBox(height: 20),
                SectionLabel(context.tr('fans_on_video')),
                const SizedBox(height: 4),
                _switch(context.tr('fans_show_viewers'), c.fanSettings.viewers, (v) => c.setFans(viewers: v)),
                _switch(context.tr('fans_show_reactions'), c.fanSettings.reactions, (v) => c.setFans(reactions: v)),
                _switch(context.tr('cam_popups'), l.popups, l.strip ? (v) => c.setStrip(popups: v) : null),
                // A profile live gives only the counts: no comment text and
                // no comment actions, so no comments or polls to run.
                if (l.onProfile) ...[
                  const SizedBox(height: 20),
                  const _ProfileNote(),
                ] else ...[
                  const SizedBox(height: 8),
                  Text(context.tr('fans_show_comments'), style: T.title),
                  const SizedBox(height: 8),
                  Segmented(
                    options: [context.tr('fans_comments_all'), context.tr('fans_comments_picked'), context.tr('fans_comments_off')],
                    index: switch (c.fanSettings.comments) { 'all' => 0, 'off' => 2, _ => 1 },
                    onChanged: (i) => c.setFans(comments: const ['all', 'picked', 'off'][i]),
                  ),
                  const SizedBox(height: 6),
                  Text(
                      context.tr(switch (c.fanSettings.comments) {
                        'all' => 'fans_comments_all_help',
                        'off' => 'fans_comments_off_help',
                        _ => 'fans_comments_picked_help',
                      }),
                      style: T.help),
                  const SizedBox(height: 20),
                  SectionLabel(context.tr('fans_latest')),
                  const SizedBox(height: 8),
                  _Comments(controller: c, fans: fans),
                  const SizedBox(height: 20),
                  SectionLabel(context.tr('fans_poll')),
                  const SizedBox(height: 8),
                  _Poll(controller: c, fans: fans, presets: widget.polls),
                ],
              ],
            ),
    );
  }

  Widget _switch(String label, bool value, ValueChanged<bool>? onChanged) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value,
        onChanged: onChanged,
      );
}

final _count = NumberFormat('#,##0', 'en');

/// Why a profile live has no comments or polls here.
class _ProfileNote extends StatelessWidget {
  const _ProfileNote();

  @override
  Widget build(BuildContext context) => AppCard(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, color: C.g700),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('fans_profile_title'), style: T.title),
              const SizedBox(height: 4),
              Text(context.tr('fans_profile_note'), style: T.help),
            ]),
          ),
        ]),
      );
}

/// Watching now, reactions and comments, as Facebook last said.
class _Counts extends StatelessWidget {
  final LiveFans? fans;
  const _Counts({required this.fans});

  @override
  Widget build(BuildContext context) {
    final f = fans;
    Widget stat(String value, String label) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: T.grotesk(24, 700, C.ink)),
            const SizedBox(height: 2),
            Text(label, style: T.sub),
          ]),
        );
    String n(int? v) => v == null ? '–' : _count.format(v);
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          stat(n(f?.viewers), context.tr('fans_watching_now')),
          stat(n(f?.reactions), context.tr('fans_reactions')),
          stat(n(f?.comments), context.tr('fans_comments')),
        ]),
        if (f?.peak != null && (f!.peak ?? 0) > (f.viewers ?? 0)) ...[
          const SizedBox(height: 8),
          Text(context.trr('fans_peak', {'n': _count.format(f.peak)}), style: T.help),
        ],
        if (f == null || !f.hasNumbers) ...[
          const SizedBox(height: 10),
          Text(context.tr('fans_wait'), style: T.help),
        ],
        if (f != null && f.error.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(f.error, style: T.err),
        ],
      ]),
    );
  }
}

/// The latest comments: put one on the video, like it, answer it or hide it
/// on Facebook. The club's own comments and replies show with a Club badge.
class _Comments extends StatefulWidget {
  final CameraLinkController controller;
  final LiveFans? fans;
  const _Comments({required this.controller, required this.fans});
  @override
  State<_Comments> createState() => _CommentsState();
}

class _CommentsState extends State<_Comments> {
  final _post = TextEditingController();
  final _busy = <String>{}; // comment ids (or 'post') waiting for Facebook

  CameraLinkController get c => widget.controller;

  @override
  void dispose() {
    _post.dispose();
    super.dispose();
  }

  Future<void> _act(String action, {FanComment? cm, String? message, String? done}) async {
    final key = cm?.id ?? 'post';
    setState(() => _busy.add(key));
    HapticFeedback.selectionClick();
    final err = await c.fanAct(action, comment: cm, message: message);
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (err == null) {
      if (done != null) toast(context, done);
      if (action == 'post') _post.clear();
    } else {
      toast(context, err.isEmpty ? context.tr('fans_act_offline') : context.trr('fans_act_failed', {'error': err}));
    }
  }

  Future<void> _reply(FanComment cm) async {
    final text = TextEditingController();
    final msg = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.trr('fans_reply_to', {'name': cm.who})),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(cm.text, style: T.sub, maxLines: 3, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 10),
          TextField(
            controller: text,
            autofocus: true,
            maxLength: 500,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(hintText: ctx.tr('fans_reply_hint'), border: const OutlineInputBorder()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, text.text.trim()), child: Text(ctx.tr('fans_reply'))),
        ],
      ),
    );
    text.dispose();
    if (!mounted || msg == null || msg.isEmpty) return;
    await _act('reply', cm: cm, message: msg, done: context.tr('fans_posted'));
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.fans?.latest ?? const <FanComment>[];
    final showing = c.shout;
    final posting = _busy.contains('post');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: TextField(
            controller: _post,
            maxLength: 500,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.send,
            onSubmitted: (v) => v.trim().isEmpty ? null : _act('post', message: v.trim(), done: context.tr('fans_posted')),
            decoration: InputDecoration(
              hintText: context.tr('fans_post_hint'),
              isDense: true,
              counterText: '',
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: posting
              ? null
              : () {
                  final v = _post.text.trim();
                  if (v.isNotEmpty) _act('post', message: v, done: context.tr('fans_posted'));
                },
          child: posting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(context.tr('fans_post')),
        ),
      ]),
      const SizedBox(height: 10),
      if (list.isEmpty)
        AppCard(child: Text(context.tr('fans_no_comments'), style: T.sub))
      else
        ListGroup(children: [
          for (final cm in list.take(30))
            Opacity(
              opacity: cm.hidden ? 0.55 : 1,
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(cm.parent == null ? 14 : 40, 10, 4, 10),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Avatar(_initials(cm.who), size: cm.parent == null ? 34 : 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Flexible(
                          child: Text(cm.who,
                              style: T.inter(13, 600, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        if (cm.mine) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(6)),
                            child: Text(context.tr('fans_club'), style: T.inter(11, 700, C.g700)),
                          ),
                        ],
                        if (cm.liked) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.thumb_up_alt_rounded, size: 14, color: C.g700, semanticLabel: context.tr('fans_liked')),
                        ],
                      ]),
                      Text(cm.text, style: T.inter(14, 400, C.ink), maxLines: 3, overflow: TextOverflow.ellipsis),
                      if (cm.hidden) Text(context.tr('fans_hidden'), style: T.help),
                    ]),
                  ),
                  const SizedBox(width: 4),
                  if (_busy.contains(cm.id))
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else ...[
                    if (!cm.mine && !cm.hidden)
                      showing != null && showing.id == cm.id && showing.text == cm.text
                          ? TextButton(onPressed: c.hideComment, child: Text(context.tr('fans_on_video_now')))
                          : OutlinedButton(onPressed: () => c.showComment(cm), child: Text(context.tr('fans_show'))),
                    PopupMenuButton<String>(
                      tooltip: '',
                      onSelected: (v) => switch (v) {
                        'reply' => _reply(cm),
                        _ => _act(v, cm: cm),
                      },
                      itemBuilder: (ctx) => [
                        if (!cm.mine)
                          PopupMenuItem(value: cm.liked ? 'unlike' : 'like', child: Text(ctx.tr(cm.liked ? 'fans_unlike' : 'fans_like'))),
                        if (cm.parent == null) PopupMenuItem(value: 'reply', child: Text(ctx.tr('fans_reply'))),
                        if (!cm.mine)
                          PopupMenuItem(value: cm.hidden ? 'unhide' : 'hide', child: Text(ctx.tr(cm.hidden ? 'fans_unhide' : 'fans_hide'))),
                      ],
                    ),
                  ],
                ]),
              ),
            ),
        ]),
    ]);
  }
}

String _initials(String name) {
  final p = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (p.isEmpty) return '?';
  if (p.length == 1) return p[0].substring(0, p[0].length < 2 ? p[0].length : 2).toUpperCase();
  return (p[0][0] + p[1][0]).toUpperCase();
}

/// The poll running now with its votes, or the ones to start.
class _Poll extends StatelessWidget {
  final CameraLinkController controller;
  final LiveFans? fans;
  final List<FanPoll> Function() presets;
  const _Poll({required this.controller, required this.fans, required this.presets});

  @override
  Widget build(BuildContext context) {
    final p = controller.poll;
    final counts = fans?.pollCounts ?? const <int>[];
    final votes = fans?.pollVotes ?? 0;
    final children = <Widget>[];
    if (p != null) {
      children.add(AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(p.question, style: T.h2)),
            StatusBadge(context.tr(p.open ? 'fans_poll_open' : 'fans_poll_closed'), p.open ? BadgeKind.live : BadgeKind.voided),
          ]),
          const SizedBox(height: 4),
          Text(p.hint, style: T.help),
          const SizedBox(height: 12),
          for (var i = 0; i < p.options.length; i++) ...[
            Row(children: [
              Expanded(child: Text('${i + 1}. ${p.options[i]}', style: T.inter(14, 600, C.ink))),
              Text('${pollPercent(i < counts.length ? counts[i] : 0, votes)}%', style: T.num),
            ]),
            const SizedBox(height: 4),
            ProgressBar(votes == 0 ? 0 : (i < counts.length ? counts[i] : 0) / votes),
            const SizedBox(height: 10),
          ],
          Text(context.trr('fans_votes', {'n': '$votes'}), style: T.help),
          const SizedBox(height: 12),
          if (p.open)
            FilledButton.icon(
              onPressed: controller.endPoll,
              icon: const Icon(Icons.stop_circle_outlined),
              label: Text(context.tr('fans_end_poll')),
            )
          else
            OutlinedButton.icon(
              onPressed: controller.clearPoll,
              icon: const Icon(Icons.close),
              label: Text(context.tr('fans_remove_poll')),
            ),
        ]),
      ));
    }
    if (p == null || !p.open) {
      if (children.isNotEmpty) children.add(const SizedBox(height: 12));
      children.add(Text(context.tr('fans_poll_help'), style: T.sub));
      children.add(const SizedBox(height: 8));
      for (final preset in presets()) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AppCard(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            onTap: () => controller.startPoll(preset),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(preset.question, style: T.title),
                  Text(preset.options.join(' · '), style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
                ]),
              ),
              TextButton(onPressed: () => controller.startPoll(preset), child: Text(context.tr('fans_start'))),
            ]),
          ),
        ));
      }
      children.add(OutlinedButton.icon(
        onPressed: () => _custom(context),
        icon: const Icon(Icons.edit_outlined),
        label: Text(context.tr('fans_own_poll')),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  Future<void> _custom(BuildContext context) async {
    final p = await showDialog<FanPoll>(context: context, builder: (_) => const _PollDialog());
    if (p != null) controller.startPoll(p);
  }
}

/// Write a poll: a question and two to four answers.
class _PollDialog extends StatefulWidget {
  const _PollDialog();
  @override
  State<_PollDialog> createState() => _PollDialogState();
}

class _PollDialogState extends State<_PollDialog> {
  final _q = TextEditingController();
  final _o = [for (var i = 0; i < 4; i++) TextEditingController()];

  @override
  void dispose() {
    _q.dispose();
    for (final o in _o) {
      o.dispose();
    }
    super.dispose();
  }

  List<String> get _options => [for (final o in _o) if (o.text.trim().isNotEmpty) o.text.trim()];
  bool get _ok => _q.text.trim().isNotEmpty && _options.length >= 2;

  @override
  Widget build(BuildContext context) => AppDialog<FanPoll>(
        icon: Icons.poll_outlined,
        title: context.tr('fans_own_poll'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _q,
              maxLength: 60,
              decoration: InputDecoration(labelText: context.tr('fans_question')),
              onChanged: (_) => setState(() {}),
            ),
            for (var i = 0; i < _o.length; i++)
              TextField(
                controller: _o[i],
                maxLength: 24,
                decoration: InputDecoration(labelText: context.trr('fans_answer', {'n': '${i + 1}'})),
                onChanged: (_) => setState(() {}),
              ),
          ]),
        actions: [
          DialogAction(
            context.tr('fans_start'),
            enabled: _ok,
            onPressed: () => Navigator.pop(context, FanPoll(_q.text.trim(), _options)),
          ),
          DialogAction(context.tr('cancel'), kind: DialogButton.secondary),
        ],
      );
}
