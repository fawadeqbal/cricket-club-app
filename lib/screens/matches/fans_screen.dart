import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../live/fan_commentary.dart';
import '../../live/fans.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'fan_note_card.dart';

/// Facebook's blue, for the page's round picture.
const _fbBlue = Color(0xFF1877F2);

/// The fans on the match's Facebook live, shown like the post itself: the
/// video with its viewers, reactions and comments, threaded the way Facebook
/// threads them. The scorer likes, answers, hides and shows comments on the
/// video, puts them in the match commentary, and comments as the club.
///
/// A live on a personal profile gets a locked view instead: Facebook
/// doesn't let apps read the comments there.
class FansScreen extends StatefulWidget {
  final CameraLinkController controller;

  /// Polls that fit the match as it stands now.
  final List<FanPoll> Function() polls;

  /// The match: comments the scorer puts in the commentary are saved in it.
  final MatchRecord? match;

  /// Saves [match] after its fan comments changed.
  final VoidCallback? onMatchChanged;

  /// The score as the strip on the video shows it.
  final String Function()? scoreLine;

  const FansScreen({
    super.key,
    required this.controller,
    required this.polls,
    this.match,
    this.onMatchChanged,
    this.scoreLine,
  });
  @override
  State<FansScreen> createState() => _FansScreenState();
}

enum _Filter { newest, questions, commentary, hidden }

class _FansScreenState extends State<FansScreen> {
  Timer? _tick;
  _Filter _filter = _Filter.newest;
  final _post = TextEditingController();
  final _focus = FocusNode();
  FanComment? _replyTo;
  final _busy = <String>{}; // comment ids (or 'post') waiting for Facebook

  CameraLinkController get c => widget.controller;
  MatchRecord? get m => widget.match;

  @override
  void initState() {
    super.initState();
    c.addListener(_changed);
    // The comment on the video counts down, and "1m" turns into "2m".
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _changed());
  }

  @override
  void dispose() {
    c.removeListener(_changed);
    _tick?.cancel();
    _post.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l = c.active;
    final name = l?.destinationName ?? '';
    return Scaffold(
      appBar: AppBar(title: Text(name.isEmpty ? context.tr('fans_title') : context.tr('fans_title_on', {'name': name}))),
      body: l == null
          ? EmptyState(
              icon: Icons.videocam_off_outlined, title: context.tr('cam_ended'), subtitle: context.tr('fans_ended'))
          : l.onProfile
              ? _profile(l)
              : _page(l),
    );
  }

  // ------------------------------------------------------------ page live

  Widget _page(CameraLink l) {
    final all = l.fans?.latest ?? const <FanComment>[];
    final shown = all.where((x) => !x.hidden).toList();
    final threads = _threads(shown);
    final questions = threads.where((t) => !t.$1.mine && FanFilter.isQuestion(t.$1.text)).toList();
    final notes = [...?m?.fanNotes.where((n) => !n.out)]
      ..sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
    final hidden = all.where((x) => x.hidden).toList();
    final body = <Widget>[];
    switch (_filter) {
      case _Filter.newest || _Filter.questions:
        final list = _filter == _Filter.newest ? threads : questions;
        if (list.isEmpty) {
          body.add(_empty(context.tr(_filter == _Filter.newest ? 'fans_no_comments' : 'fans_no_questions')));
        }
        for (final (top, replies) in list) {
          body.add(_tile(top, all: all));
          for (final r in replies) {
            body.add(_tile(r, reply: true, all: all));
          }
        }
      case _Filter.commentary:
        if (m == null || notes.isEmpty) body.add(_empty(context.tr('fans_no_commentary')));
        for (final n in notes) {
          body.add(_noteTile(n));
        }
      case _Filter.hidden:
        if (hidden.isEmpty) body.add(_empty(context.tr('fans_no_hidden')));
        for (final h in hidden) {
          body.add(_tile(h, all: all));
        }
    }
    return Column(children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Container(
              color: Colors.white,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _PostHeader(link: l),
                _VideoBox(link: l, score: widget.scoreLine?.call() ?? ''),
                _CountsRow(fans: l.fans),
                const Divider(height: 1, color: C.line),
                _Tools(
                  onPoll: _pollSheet,
                  onVideo: _videoSheet,
                  onCommentary: m == null ? null : _commentarySheet,
                  pollOn: c.poll?.open ?? false,
                ),
                const Divider(height: 1, color: C.line),
                _chips(questions.length, notes.length, hidden.length),
              ]),
            ),
            Container(color: Colors.white, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
          ],
        ),
      ),
      _composer(l),
    ]);
  }

  /// Top-level comments, newest first, each with its replies oldest first
  /// (as Facebook shows them). A reply to a comment not in the list stands
  /// on its own.
  static List<(FanComment, List<FanComment>)> _threads(List<FanComment> list) {
    final ids = {for (final x in list) x.id};
    final replies = <String, List<FanComment>>{};
    final tops = <FanComment>[];
    for (final x in list) {
      if (x.parent != null && ids.contains(x.parent)) {
        replies.putIfAbsent(x.parent!, () => []).add(x);
      } else {
        tops.add(x);
      }
    }
    return [for (final t in tops) (t, (replies[t.id] ?? const <FanComment>[]).reversed.toList())];
  }

  Widget _empty(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Text(text, style: T.sub, textAlign: TextAlign.center),
      );

  Widget _chips(int questions, int notes, int hidden) {
    String label(String key, int n) => n == 0 ? context.tr(key) : '${context.tr(key)} $n';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(children: [
        for (final (f, text) in [
          (_Filter.newest, context.tr('fans_f_newest')),
          (_Filter.questions, label('fans_f_questions', questions)),
          if (m != null) (_Filter.commentary, label('fans_f_commentary', notes)),
          (_Filter.hidden, label('fans_f_hidden', hidden)),
        ]) ...[
          ChoiceChip(
            label: Text(text),
            selected: _filter == f,
            showCheckmark: false,
            selectedColor: C.g700,
            labelStyle: T.inter(13, 600, _filter == f ? Colors.white : C.keyDefault),
            side: BorderSide(color: _filter == f ? C.g700 : C.line),
            onSelected: (_) => setState(() => _filter = f),
          ),
          const SizedBox(width: 6),
        ],
      ]),
    );
  }

  /// One comment as Facebook shows it: a grey bubble with the name and the
  /// words, and under it the time and what the scorer can do.
  Widget _tile(FanComment cm, {bool reply = false, required List<FanComment> all}) {
    final busy = _busy.contains(cm.id);
    final showing = c.shout;
    final onVideo = showing != null && showing.id == cm.id && showing.text == cm.text;
    final inComm = m != null && FanCommentary.showing(m!, cm.id);
    final question = !cm.mine && cm.parent == null && FanFilter.isQuestion(cm.text);
    Widget link(String text, VoidCallback? onTap, {Color color = C.muted, IconData? icon}) => InkWell(
          onTap: busy ? null : onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 3)],
              Text(text, style: T.inter(12.5, 700, color)),
            ]),
          ),
        );
    final meta = <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(_ago(context, cm.at), style: T.inter(12.5, 400, C.muted)),
      ),
      if (cm.hidden) ...[
        link(context.tr('fans_unhide'), () => _act('unhide', cm: cm)),
      ] else if (cm.mine) ...[
        link(context.tr('fans_edit'), () => _edit(cm)),
        link(context.tr('fans_delete'), () => _delete(cm, all)),
      ] else ...[
        link(context.tr(cm.liked ? 'fans_liked' : 'fans_like'), () => _act(cm.liked ? 'unlike' : 'like', cm: cm),
            color: cm.liked ? _fbBlue : C.muted),
        if (!reply) link(context.tr('fans_reply'), () => _startReply(cm)),
        onVideo
            ? link(context.tr('fans_on_video_now'), c.hideComment, color: C.danger, icon: Icons.live_tv_rounded)
            : link(context.tr('fans_show'), () => c.showComment(cm), icon: Icons.live_tv_outlined),
        if (m != null && !reply)
          inComm
              ? link(context.tr('fans_in_commentary'), () => _commentary(cm, false), color: C.g700, icon: Icons.push_pin)
              : link(context.tr('fans_add_commentary'), () => _commentary(cm, true), icon: Icons.push_pin_outlined),
      ],
      if (cm.likes > 0)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.thumb_up_alt_rounded, size: 13, color: _fbBlue),
            const SizedBox(width: 3),
            Text('${cm.likes}', style: T.inter(12.5, 600, C.muted)),
          ]),
        ),
    ];
    return Opacity(
      opacity: cm.hidden ? 0.6 : 1,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(reply ? 56 : 12, 8, 4, 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          cm.mine
              ? Avatar(fanInitials(cm.who), size: reply ? 28 : 34, bg: C.g700, fg: Colors.white)
              : Avatar(fanInitials(cm.who), size: reply ? 28 : 34, bg: fanAvatarBg, fg: fanInk),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                decoration: BoxDecoration(
                  color: cm.mine ? C.g50 : const Color(0xFFF0F2F5),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(cm.who, style: T.inter(13, 700, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    if (cm.mine) ...[const SizedBox(width: 6), _Tag(context.tr('fans_you'), C.g700, Colors.white)],
                    // Written on another place's video (the live goes to more than one).
                    if (cm.page != null) ...[
                      const SizedBox(width: 6),
                      Flexible(child: _Tag(cm.page!, const Color(0xFFE7F0FE), _fbBlue)),
                    ],
                    if (question) ...[
                      const SizedBox(width: 6),
                      _Tag(context.tr('fans_question'), C.dueBg, C.dueFg),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Text(cm.text,
                      textDirection: textDirectionOf(cm.text), style: T.inter(14, 400, C.ink).copyWith(height: 1.35)),
                ]),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: meta),
              ),
              if (cm.hidden) Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, bottom: 4),
                child: Text(context.tr('fans_hidden'), style: T.help),
              ),
            ]),
          ),
          SizedBox(
            width: 40,
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(11),
                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : (!cm.mine && !cm.hidden)
                    ? PopupMenuButton<String>(
                        tooltip: '',
                        icon: const Icon(Icons.more_horiz, color: C.muted),
                        onSelected: (v) => _act(v, cm: cm),
                        itemBuilder: (ctx) => [PopupMenuItem(value: 'hide', child: Text(ctx.tr('fans_hide')))],
                      )
                    : null,
          ),
        ]),
      ),
    );
  }

  /// A comment in the match commentary: why it's there, the club's answer,
  /// and Remove.
  Widget _noteTile(FanNote n) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Avatar(fanInitials(n.name), size: 34, bg: fanAvatarBg, fg: fanInk),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
                decoration: BoxDecoration(color: const Color(0xFFF0F2F5), borderRadius: BorderRadius.circular(16)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(n.name, style: T.inter(13, 700, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 6),
                    FanWhyTag(note: n),
                  ]),
                  const SizedBox(height: 2),
                  Text(n.text,
                      textDirection: textDirectionOf(n.text), style: T.inter(14, 400, C.ink).copyWith(height: 1.35)),
                  if (n.reply != null) ...[
                    const SizedBox(height: 6),
                    Text.rich(TextSpan(children: [
                      TextSpan(text: '${context.tr('fans_club')}: ', style: T.inter(13, 700, C.g700)),
                      TextSpan(text: isolate(n.reply!), style: T.inter(13, 400, C.ink)),
                    ])),
                  ],
                ]),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(_ago(context, n.at), style: T.inter(12.5, 400, C.muted)),
                  ),
                  InkWell(
                    onTap: () => _unpin(n.id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                      child: Text(context.tr('fans_remove_commentary'), style: T.inter(12.5, 700, C.danger)),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ]),
      );

  /// Comment as the club, or answer the comment picked with Reply.
  Widget _composer(CameraLink l) {
    final posting = _busy.contains('post');
    final club = l.destinationName.isEmpty ? context.tr('fans_club') : l.destinationName;
    return Material(
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Container(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
          padding: const EdgeInsets.fromLTRB(10, 6, 6, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (_replyTo != null)
              Row(children: [
                const SizedBox(width: 44),
                Expanded(
                  child: Text(context.tr('fans_replying_to', {'name': _replyTo!.who}),
                      style: T.inter(12.5, 600, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  tooltip: context.tr('cancel'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => setState(() => _replyTo = null),
                ),
              ]),
            Row(children: [
              Avatar(fanInitials(club), size: 34, bg: C.g700, fg: Colors.white),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _post,
                  focusNode: _focus,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: context.tr('fans_comment_as', {'name': club}),
                    isDense: true,
                    counterText: '',
                    filled: true,
                    fillColor: const Color(0xFFF0F2F5),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                  ),
                ),
              ),
              IconButton(
                tooltip: context.tr('fans_post'),
                onPressed: posting ? null : _send,
                icon: posting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.send_rounded, color: C.g700),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  // ---------------------------------------------------------- profile live

  Widget _profile(CameraLink l) => ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Container(
            color: Colors.white,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _PostHeader(link: l, profile: true),
              _VideoBox(link: l, score: widget.scoreLine?.call() ?? ''),
              _CountsRow(fans: l.fans, profile: true),
              const Divider(height: 1, color: C.line),
              _Tools(onPoll: null, onVideo: _videoSheet, onCommentary: null, pollOn: false, locked: true),
              const Divider(height: 1, color: C.line),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: const BoxDecoration(color: C.dueBg, shape: BoxShape.circle),
                  child: const Icon(Icons.lock_outline_rounded, color: C.dueFg, size: 26),
                ),
              ),
              const SizedBox(height: 12),
              Text(context.tr('fans_locked_title'), style: T.h2, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(context.tr('fans_locked_body'), style: T.sub, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              Center(
                child: FilledButton.icon(
                  onPressed: _openFacebook,
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(context.tr('fans_open_facebook')),
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(R.card)),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.lightbulb_outline_rounded, size: 18, color: C.g700),
                  const SizedBox(width: 8),
                  Expanded(child: Text(context.tr('fans_locked_tip'), style: T.inter(13, 500, C.g700))),
                ]),
              ),
            ]),
          ),
        ],
      );

  Future<void> _openFacebook() async {
    final url = await c.liveUrl();
    await launchUrl(Uri.parse(url ?? 'https://www.facebook.com/'), mode: LaunchMode.externalApplication);
  }

  // --------------------------------------------------------------- actions

  Future<void> _act(String action, {FanComment? cm, String? message, String? done}) async {
    final key = cm?.id ?? 'post';
    setState(() => _busy.add(key));
    HapticFeedback.selectionClick();
    final err = await c.fanAct(action, comment: cm, message: message);
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (err == null) {
      if (done != null) toast(context, done);
      if (action == 'post' || action == 'reply') {
        _post.clear();
        _replyTo = null;
      }
      if (action == 'hide' && cm != null && m != null && FanCommentary.unpin(m!, cm.id)) widget.onMatchChanged?.call();
      if (action == 'hide' && c.shout?.id == cm?.id) c.hideComment();
    } else {
      toast(context, err.isEmpty ? context.tr('fans_act_offline') : context.trr('fans_act_failed', {'error': err}));
    }
  }

  void _send() {
    final v = _post.text.trim();
    if (v.isEmpty || _busy.contains('post')) return;
    final to = _replyTo;
    if (to != null) {
      _actAs('post', 'reply', to, v);
    } else {
      _act('post', message: v, done: context.tr('fans_posted'));
    }
  }

  /// A reply waits under the composer's key, not the comment's.
  Future<void> _actAs(String key, String action, FanComment cm, String message) async {
    setState(() => _busy.add(key));
    HapticFeedback.selectionClick();
    final err = await c.fanAct(action, comment: cm, message: message);
    if (!mounted) return;
    setState(() => _busy.remove(key));
    if (err == null) {
      toast(context, context.tr('fans_posted'));
      _post.clear();
      setState(() => _replyTo = null);
    } else {
      toast(context, err.isEmpty ? context.tr('fans_act_offline') : context.trr('fans_act_failed', {'error': err}));
    }
  }

  void _startReply(FanComment cm) {
    setState(() => _replyTo = cm);
    _focus.requestFocus();
  }

  Future<void> _edit(FanComment cm) async {
    final msg = await showDialog<String>(context: context, builder: (_) => _EditDialog(text: cm.text));
    if (!mounted || msg == null || msg.isEmpty || msg == cm.text) return;
    await _act('edit', cm: cm, message: msg, done: context.tr('fans_saved'));
  }

  Future<void> _delete(FanComment cm, List<FanComment> all) async {
    final yes = await confirmDialog(
      context,
      icon: Icons.delete_outline_rounded,
      danger: true,
      title: context.tr('fans_delete_q'),
      body: context.tr('fans_delete_body'),
      yes: context.tr('fans_delete'),
    );
    if (!yes || !mounted) return;
    await _act('delete', cm: cm, done: context.tr('fans_deleted'));
    // The club's answer under a comment in the commentary goes too.
    final mm = m;
    if (mm != null && cm.parent != null) {
      var changed = false;
      for (final n in mm.fanNotes) {
        if (n.id == cm.parent && n.reply == cm.text) {
          n.reply = null;
          changed = true;
        }
      }
      if (changed) widget.onMatchChanged?.call();
    }
  }

  void _commentary(FanComment cm, bool add) {
    final mm = m;
    if (mm == null) return;
    if (add) {
      // The club's answer, if it gave one, goes under it.
      final reply = (c.active?.fans?.latest ?? const <FanComment>[])
          .where((x) => x.mine && x.parent == cm.id && !x.hidden)
          .firstOrNull;
      FanCommentary.pin(mm, cm, shortNames: c.fanSettings.shortNames, reply: reply?.text);
    } else {
      FanCommentary.unpin(mm, cm.id);
    }
    widget.onMatchChanged?.call();
    HapticFeedback.selectionClick();
    toast(context, context.tr(add ? 'fans_added' : 'fans_removed'));
    setState(() {});
  }

  void _unpin(String id) {
    final mm = m;
    if (mm == null || !FanCommentary.unpin(mm, id)) return;
    widget.onMatchChanged?.call();
    toast(context, context.tr('fans_removed'));
    setState(() {});
  }

  // ---------------------------------------------------------------- sheets

  void _videoSheet() => showAppSheet(context, _VideoSheet(controller: c));

  void _pollSheet() => showAppSheet(
        context,
        ListenableBuilder(
          listenable: c,
          builder: (ctx, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(ctx.tr('fans_poll'), style: T.h2),
              const SizedBox(height: 12),
              _Poll(controller: c, fans: c.active?.fans, presets: widget.polls),
            ]),
          ),
        ),
      );

  void _commentarySheet() {
    final mm = m;
    if (mm == null) return;
    showAppSheet(context, _CommentarySheet(controller: c, match: mm, onMatchChanged: widget.onMatchChanged));
  }
}

/// Change the club's own comment.
class _EditDialog extends StatefulWidget {
  final String text;
  const _EditDialog({required this.text});
  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final _text = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(context.tr('fans_edit_title')),
        content: TextField(
          controller: _text,
          autofocus: true,
          maxLength: 500,
          minLines: 1,
          maxLines: 5,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, _text.text.trim()), child: Text(context.tr('save'))),
        ],
      );
}

/// "Just now", "4m", "2h", or the time.
String _ago(BuildContext context, DateTime? at) {
  if (at == null) return '';
  final d = DateTime.now().difference(at);
  if (d.inSeconds < 60) return context.tr('fans_now');
  if (d.inMinutes < 60) return context.tr('fans_min', {'n': d.inMinutes});
  if (d.inHours < 24) return context.tr('fans_hour', {'n': d.inHours});
  return DateFormat.MMMd().format(at.toLocal());
}

/// A small coloured label in a comment: You, Question.
class _Tag extends StatelessWidget {
  final String text;
  final Color bg, fg;
  const _Tag(this.text, this.bg, this.fg);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: T.inter(10.5, 700, fg)),
      );
}

/// The page or profile, "Live now", and the video's title, like the top of
/// a Facebook post.
class _PostHeader extends StatelessWidget {
  final CameraLink link;
  final bool profile;
  const _PostHeader({required this.link, this.profile = false});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: profile ? const Color(0xFFB8C4D6) : _fbBlue, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: profile
                  ? const Icon(Icons.person, color: Colors.white, size: 24)
                  : Text('f', style: T.inter(24, 800, Colors.white).copyWith(height: 1.1)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(link.destinationName.isEmpty ? context.tr('fans_title') : link.destinationName,
                    style: T.inter(15, 700, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                Row(children: [
                  Text(context.tr('fans_live_now'), style: T.inter(12.5, 400, C.muted)),
                  if (!profile) ...[
                    Text(' · ', style: T.inter(12.5, 400, C.muted)),
                    const Icon(Icons.public, size: 13, color: C.muted),
                    const SizedBox(width: 3),
                    Text(context.tr('fans_public'), style: T.inter(12.5, 400, C.muted)),
                  ],
                ]),
              ]),
            ),
          ]),
          if (link.title.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(link.title, style: T.inter(14, 400, C.ink)),
          ],
        ]),
      );
}

/// A stand-in for the video: LIVE, how many watch, and the score as the
/// strip shows it.
class _VideoBox extends StatelessWidget {
  final CameraLink link;
  final String score;
  const _VideoBox({required this.link, required this.score});
  @override
  Widget build(BuildContext context) {
    final viewers = link.fans?.viewers;
    return AspectRatio(
      aspectRatio: 16 / 7,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1E5A45), Color(0xFF0B3D2E)],
          ),
        ),
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: C.danger, borderRadius: BorderRadius.circular(4)),
              child: Text('LIVE', style: T.inter(11, 800, Colors.white)),
            ),
            if (viewers != null) ...[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.visibility_outlined, size: 12, color: Colors.white),
                  const SizedBox(width: 4),
                  Text(context.tr('fans_watching', {'n': _count.format(viewers)}), style: T.inter(11, 700, Colors.white)),
                ]),
              ),
            ],
          ]),
          const Spacer(),
          if (score.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(4)),
              child: Text(score, style: T.inter(12, 700, Colors.white), textDirection: TextDirection.ltr),
            ),
        ]),
      ),
    );
  }
}

final _count = NumberFormat('#,##0', 'en');

/// Reactions and comments as Facebook last said, with "–" when it doesn't
/// share them (profiles), and why numbers may be missing.
class _CountsRow extends StatelessWidget {
  final LiveFans? fans;
  final bool profile;
  const _CountsRow({required this.fans, this.profile = false});
  @override
  Widget build(BuildContext context) {
    final f = fans;
    String n(int? v) => v == null ? '–' : _count.format(v);
    Widget dot(IconData icon, Color color) => Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 1.5)),
          child: Icon(icon, size: 10, color: Colors.white),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          dot(Icons.thumb_up_alt_rounded, _fbBlue),
          Transform.translate(offset: const Offset(-4, 0), child: dot(Icons.favorite_rounded, const Color(0xFFE4405F))),
          Text(profile && f?.reactions == null ? context.tr('fans_reactions_none') : n(f?.reactions),
              style: T.inter(13.5, 500, C.muted)),
          const Spacer(),
          Text(
              profile && f?.comments == null
                  ? context.tr('fans_comments_none')
                  : context.tr('fans_n_comments', {'n': n(f?.comments)}),
              style: T.inter(13.5, 500, C.muted)),
        ]),
        if (f?.peak != null && (f!.peak ?? 0) > (f.viewers ?? 0)) ...[
          const SizedBox(height: 4),
          Text(context.trr('fans_peak', {'n': _count.format(f.peak)}), style: T.help),
        ],
        if (!profile && (f == null || !f.hasNumbers)) ...[
          const SizedBox(height: 4),
          Text(context.tr('fans_wait'), style: T.help),
        ],
        if (f != null && f.error.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(f.error, style: T.err),
        ],
      ]),
    );
  }
}

/// Fan poll, On video and Commentary, where Facebook has Like, Comment and
/// Share. Greyed where a profile live can't have them.
class _Tools extends StatelessWidget {
  final VoidCallback? onPoll, onVideo, onCommentary;
  final bool pollOn, locked;
  const _Tools({this.onPoll, this.onVideo, this.onCommentary, required this.pollOn, this.locked = false});
  @override
  Widget build(BuildContext context) {
    Widget tool(IconData icon, String label, VoidCallback? onTap, {bool on = false}) => Expanded(
          child: Tooltip(
            message: onTap == null && locked ? context.tr('fans_locked_tool') : '',
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 19, color: onTap == null ? C.disabledFg.withValues(alpha: 0.6) : (on ? C.danger : C.keyDefault)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.inter(13, 600, onTap == null ? C.disabledFg.withValues(alpha: 0.6) : C.keyDefault)),
                  ),
                ]),
              ),
            ),
          ),
        );
    return Row(children: [
      tool(Icons.poll_outlined, context.tr('fans_poll'), onPoll, on: pollOn),
      tool(Icons.live_tv_outlined, context.tr('fans_tool_video'), onVideo),
      tool(Icons.format_list_bulleted_rounded, context.tr('fans_tool_commentary'), onCommentary),
    ]);
  }
}

/// What of the fans shows on the video: the viewer count, reactions,
/// pop-ups, and which comments.
class _VideoSheet extends StatelessWidget {
  final CameraLinkController controller;
  const _VideoSheet({required this.controller});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = controller;
          final l = c.active;
          Widget sw(String label, bool value, ValueChanged<bool>? onChanged) => SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(label),
                value: value,
                onChanged: onChanged,
              );
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(context.tr('fans_on_video'), style: T.h2),
              const SizedBox(height: 4),
              sw(context.tr('fans_show_viewers'), c.fanSettings.viewers, (v) => c.setFans(viewers: v)),
              sw(context.tr('fans_show_reactions'), c.fanSettings.reactions, (v) => c.setFans(reactions: v)),
              if (l != null) sw(context.tr('cam_popups'), l.popups, l.strip ? (v) => c.setStrip(popups: v) : null),
              const SizedBox(height: 8),
              Text(context.tr('fans_show_comments'), style: T.title),
              const SizedBox(height: 8),
              if (l?.onProfile ?? false)
                Text(context.tr('fans_video_profile'), style: T.help)
              else ...[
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
              ],
            ]),
          );
        },
      );
}

/// Which fan comments go into the match commentary, and how names show.
class _CommentarySheet extends StatelessWidget {
  final CameraLinkController controller;
  final MatchRecord match;
  final VoidCallback? onMatchChanged;
  const _CommentarySheet({required this.controller, required this.match, this.onMatchChanged});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = controller;
          final mode = c.fanSettings.commentary;
          final count = match.fanNotes.where((n) => !n.out).length;
          Widget option(String value, String title, String help, {bool recommended = false}) => InkWell(
                onTap: () => c.setFans(commentary: value),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(mode == value ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: mode == value ? C.g700 : C.muted),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(recommended ? '$title (${context.tr('fans_comm_recommended')})' : title, style: T.title),
                        const SizedBox(height: 2),
                        Text(help, style: T.sub),
                      ]),
                    ),
                  ]),
                ),
              );
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(context.tr('fans_comm_title'), style: T.h2),
              const SizedBox(height: 4),
              Text(context.tr('fans_comm_sub'), style: T.sub),
              const SizedBox(height: 8),
              option('best', context.tr('fans_comm_best'), context.tr('fans_comm_best_help'), recommended: true),
              const Divider(height: 1, color: C.line),
              option('pinned', context.tr('fans_comm_pinned'), context.tr('fans_comm_pinned_help')),
              const Divider(height: 1, color: C.line),
              option('off', context.tr('fans_comm_off'), context.tr('fans_comm_off_help')),
              const Divider(height: 1, color: C.line),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('fans_short_names')),
                subtitle: Text(context.tr('fans_short_names_help')),
                value: c.fanSettings.shortNames,
                onChanged: (v) => c.setFans(shortNames: v),
              ),
              const SizedBox(height: 6),
              Text(context.tr('fans_comm_count', {'n': count}), style: T.help),
              if (mode == 'off' && count > 0) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    for (final n in match.fanNotes) {
                      n.out = true;
                    }
                    onMatchChanged?.call();
                    c.setFans(); // redraws the sheet
                  },
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: Text(context.tr('fans_comm_remove_all')),
                ),
              ],
            ]),
          );
        },
      );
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
