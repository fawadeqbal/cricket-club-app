import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../services/support.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import '../../widgets/touch.dart';
import 'support_screens.dart';

/// One ticket as a conversation: the person's messages on one side,
/// support's on the other, changes of state as small lines between them,
/// and a box to reply with words and photos. A resolved ticket asks to be
/// closed; a closed one offers a new ticket instead of the reply box.
/// Checks for new replies every 15 seconds while open.
class SupportChatScreen extends StatefulWidget {
  final String ticketId;
  const SupportChatScreen({super.key, required this.ticketId});
  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  final _center = SupportCenter.instance;
  final _scroll = ScrollController();
  final _text = TextEditingController();
  final _files = <SupportUpload>[];
  SupportThread? _thread;
  String? _error;
  bool _sending = false;
  bool _closing = false;
  Timer? _timer;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    _thread = _center.cached(widget.ticketId);
    unawaited(_load());
    if (!_center.demo) {
      _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load(quiet: true));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final t = await _center.ticket(widget.ticketId);
      if (!mounted) return;
      setState(() {
        _thread = t;
        _error = null;
      });
    } catch (e) {
      if (!mounted || quiet) return;
      if (_thread == null) {
        setState(() => _error = SupportError.from(e).key);
      } else {
        toast(context, context.trr(SupportError.from(e).key));
      }
    }
  }

  /// Keeps the newest message in view when one arrives.
  void _follow(int count) {
    if (count == _shown) return;
    final first = _shown == 0;
    _shown = count;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (first) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(end, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _attach() async {
    final picked = await pickSupportFiles(context, room: supportMaxFiles - _files.length);
    if (picked.isNotEmpty && mounted) setState(() => _files.addAll(picked));
  }

  Future<void> _send() async {
    final t = _thread;
    if (t == null || _sending) return;
    if (_text.text.trim().isEmpty && _files.isEmpty) {
      return toast(context, context.trr('hs_err_empty'));
    }
    setState(() => _sending = true);
    try {
      final next = await _center.reply(t, _text.text, files: List.of(_files));
      if (!mounted) return;
      Haptic.tick();
      setState(() {
        _thread = next;
        _text.clear();
        _files.clear();
      });
    } catch (e) {
      if (!mounted) return;
      final err = SupportError.from(e);
      toast(context, context.trr(err.key));
      if (err.key == 'hs_err_closed') unawaited(_load(quiet: true));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _close() async {
    final t = _thread;
    if (t == null || t.closed || _closing) return;
    final ok = await confirmDialog(context,
        icon: Icons.task_alt_rounded,
        title: context.trr('hs_close_q', {'n': t.number}),
        body: context.trr('hs_close_body'),
        yes: context.trr('hs_close'));
    if (!ok || !mounted) return;
    setState(() => _closing = true);
    try {
      final next = await _center.close(t);
      if (!mounted) return;
      // The closed panel says so; a message would cover its button.
      setState(() => _thread = next);
    } catch (e) {
      if (mounted) toast(context, context.trr(SupportError.from(e).key));
    } finally {
      if (mounted) setState(() => _closing = false);
    }
  }

  void _newTicket() => Navigator.pushReplacement(
      context, MaterialPageRoute<void>(builder: (_) => NewTicketScreen(category: _thread?.category)));

  @override
  Widget build(BuildContext context) {
    final t = _thread;
    final lang = context.watch<AppState>().lang;
    return Scaffold(
      appBar: AppBar(
        title: Text(t == null ? context.tr('hs_title') : context.tr('hs_number', {'n': t.number})),
        actions: [
          if (t != null && !t.closed)
            AppMenuButton<String>(
              onSelected: (_) => _close(),
              items: [
                AppMenuItem(value: 'close', icon: Icons.task_alt_rounded, label: context.tr('hs_close')),
              ],
            ),
        ],
      ),
      body: t == null
          ? (_error == null
              ? const Padding(padding: EdgeInsets.all(Sp.l), child: Skeleton(height: 120))
              : Center(
                  child: EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: context.tr(_error!),
                    subtitle: '',
                    action: OutlinedButton(
                      onPressed: () {
                        setState(() => _error = null);
                        _load();
                      },
                      child: Text(context.tr('retry')),
                    ),
                  ),
                ))
          : Column(children: [
              _Header(thread: t, lang: lang),
              if (t.status == 'resolved') _ResolvedBanner(onClose: _closing ? null : _close),
              Expanded(
                child: BallRefresh(
                  onRefresh: _load,
                  child: _Messages(thread: t, lang: lang, controller: _scroll, onBuilt: _follow),
                ),
              ),
              if (t.closed)
                _ClosedPanel(onNew: _newTicket)
              else
                _Composer(
                  text: _text,
                  files: _files,
                  busy: _sending,
                  onAttach: _attach,
                  onRemove: (i) => setState(() => _files.removeAt(i)),
                  onSend: _send,
                ),
            ]),
    );
  }
}

/// Subject, state, kind and what happens next, under the bar.
class _Header extends StatelessWidget {
  final SupportThread thread;
  final String lang;
  const _Header({required this.thread, required this.lang});

  @override
  Widget build(BuildContext context) {
    final t = thread;
    final closes = t.autoClosesAt;
    final hint = t.status == 'resolved'
        ? (closes == null ? null : context.tr('hs_hint_resolved', {'d': DateFormat.MMMd(lang).format(closes)}))
        : context.tr('hs_hint_${t.status}');
    final icon = switch (t.status) {
      'open' => Icons.schedule_rounded,
      'in_progress' => Icons.manage_search_rounded,
      'waiting_on_user' => Icons.reply_rounded,
      'resolved' => Icons.event_available_rounded,
      _ => Icons.lock_outline_rounded,
    };
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: C.line)),
      ),
      padding: const EdgeInsets.fromLTRB(Sp.l, 12, Sp.l, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t.subject, style: T.h2, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          StatusChip(t.status),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(categoryIcon(t.category), size: 15, color: C.muted),
            const SizedBox(width: 4),
            Text(context.tr('hs_cat_${t.category}'), style: T.inter(12.5, 500, C.muted)),
          ]),
        ]),
        if (hint != null) ...[
          const SizedBox(height: 8),
          Row(children: [
            Icon(icon, size: 16, color: StatusChip.colors(t.status).$2),
            const SizedBox(width: 6),
            Expanded(child: Text(hint, style: T.inter(13, 500, C.ink))),
          ]),
        ],
      ]),
    );
  }
}

class _ResolvedBanner extends StatelessWidget {
  final VoidCallback? onClose;
  const _ResolvedBanner({required this.onClose});
  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('hs-resolved'),
        color: C.paidBg,
        padding: const EdgeInsets.fromLTRB(Sp.l, 10, 10, 10),
        child: Row(children: [
          const Icon(Icons.check_circle_outline_rounded, size: 20, color: C.paidFg),
          const SizedBox(width: 10),
          Expanded(child: Text(context.tr('hs_resolved_banner'), style: T.inter(13, 600, C.paidFg))),
          const SizedBox(width: 8),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: C.paidFg,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            onPressed: onClose,
            child: Text(context.tr('hs_close'), style: T.inter(13, 700, Colors.white)),
          ),
        ]),
      );
}

/// The conversation, with a line for each day.
class _Messages extends StatelessWidget {
  final SupportThread thread;
  final String lang;
  final ScrollController controller;
  final ValueChanged<int> onBuilt;
  const _Messages({required this.thread, required this.lang, required this.controller, required this.onBuilt});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String day(DateTime d) {
      final k = DateTime(d.year, d.month, d.day);
      if (k == today) return context.tr('nt_today');
      if (k == today.subtract(const Duration(days: 1))) return context.tr('nt_yesterday');
      return DateFormat.MMMEd(lang).format(d);
    }

    final children = <Widget>[];
    DateTime? lastDay;
    for (final m in thread.messages) {
      final d = DateTime(m.at.year, m.at.month, m.at.day);
      if (lastDay != d) {
        lastDay = d;
        children.add(_DayLine(day(m.at)));
      }
      children.add(m.isEvent ? _EventLine(message: m, lang: lang) : _Bubble(message: m, lang: lang));
    }
    onBuilt(thread.messages.length);
    return ListView(
      controller: controller,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(Sp.m, Sp.s, Sp.m, Sp.l),
      children: children,
    );
  }
}

class _DayLine extends StatelessWidget {
  final String text;
  const _DayLine(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(color: C.segBg, borderRadius: BorderRadius.circular(10)),
            child: Text(text, style: T.inter(11.5, 600, C.muted)),
          ),
        ),
      );
}

/// A change of state: "Marked in progress · 3:40 PM".
class _EventLine extends StatelessWidget {
  final SupportMessage message;
  final String lang;
  const _EventLine({required this.message, required this.lang});

  @override
  Widget build(BuildContext context) {
    final m = message;
    final key = m.body == 'closed' && !m.fromAdmin ? 'hs_ev_closed_you' : 'hs_ev_${m.body}';
    final (_, fg) = StatusChip.colors(m.body);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: Sp.l),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const SizedBox(width: 28, child: Divider(color: C.line, height: 1)),
        const SizedBox(width: 10),
        Icon(_icon(m.body), size: 14, color: fg),
        const SizedBox(width: 5),
        Flexible(
          child: Text('${context.tr(key)} · ${clockText(lang, m.at)}',
              textAlign: TextAlign.center, style: T.inter(12, 600, C.muted)),
        ),
        const SizedBox(width: 10),
        const SizedBox(width: 28, child: Divider(color: C.line, height: 1)),
      ]),
    );
  }

  static IconData _icon(String s) => switch (s) {
        'open' => Icons.replay_rounded,
        'in_progress' => Icons.manage_search_rounded,
        'waiting_on_user' => Icons.reply_rounded,
        'resolved' => Icons.check_circle_outline_rounded,
        _ => Icons.lock_outline_rounded,
      };
}

/// One message: who, when, the words and any files.
class _Bubble extends StatelessWidget {
  final SupportMessage message;
  final String lang;
  const _Bubble({required this.message, required this.lang});

  @override
  Widget build(BuildContext context) {
    final m = message;
    final mine = !m.fromAdmin;
    final images = m.files.where((f) => f.isImage).toList();
    final others = m.files.where((f) => !f.isImage).toList();
    final who = mine ? context.tr('hs_you') : (m.author.isEmpty ? context.tr('hs_support') : m.author);
    const r = Radius.circular(16);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine) ...[
            Container(
              width: 30,
              height: 30,
              margin: const EdgeInsets.only(bottom: 2),
              decoration: const BoxDecoration(color: C.g900, shape: BoxShape.circle),
              child: const Icon(Icons.support_agent_rounded, size: 17, color: C.gold),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
              child: Column(
                crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('$who · ${clockText(lang, m.at)}', style: T.inter(11.5, 500, C.muted)),
                  ),
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                    decoration: BoxDecoration(
                      color: mine ? C.g700 : Colors.white,
                      border: mine ? null : Border.all(color: C.line),
                      borderRadius: BorderRadiusDirectional.only(
                        topStart: r,
                        topEnd: r,
                        bottomStart: mine ? r : const Radius.circular(4),
                        bottomEnd: mine ? const Radius.circular(4) : r,
                      ),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      if (m.body.isNotEmpty)
                        SelectableText(m.body,
                            style: T.inter(14.5, 400, mine ? Colors.white : C.ink).copyWith(height: 1.4)),
                      if (images.isNotEmpty) ...[
                        if (m.body.isNotEmpty) const SizedBox(height: 8),
                        Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final f in images) _Thumb(file: f, size: images.length == 1 ? 200 : 110),
                        ]),
                      ],
                      if (others.isNotEmpty) ...[
                        if (m.body.isNotEmpty || images.isNotEmpty) const SizedBox(height: 8),
                        for (final f in others) _FileChip(file: f, onDark: mine),
                      ],
                    ]),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A picture on a message: from this phone if it was picked here, else
/// through a short-lived link; a tinted tile while it can't be shown.
class _Thumb extends StatelessWidget {
  final SupportFile file;
  final double size;
  const _Thumb({required this.file, required this.size});

  @override
  Widget build(BuildContext context) {
    final center = SupportCenter.instance;
    final bytes = center.localBytes(file.path);
    final tile = _placeholder();
    Widget image;
    if (bytes != null) {
      image = Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => tile);
    } else if (center.demo) {
      image = tile;
    } else if (center.filesAsBytes) {
      image = FutureBuilder<Uint8List?>(
        future: center.fileBytes(file.path),
        builder: (context, snap) => snap.data == null
            ? tile
            : Image.memory(snap.data!, fit: BoxFit.cover, errorBuilder: (_, _, _) => tile),
      );
    } else {
      image = FutureBuilder<String?>(
        future: center.signedUrl(file.path),
        builder: (context, snap) => snap.data == null
            ? tile
            : Image.network(snap.data!, fit: BoxFit.cover, errorBuilder: (_, _, _) => tile),
      );
    }
    return Semantics(
      button: true,
      label: context.tr('hs_open_file', {'name': file.name}),
      child: GestureDetector(
        onTap: () => openSupportFile(context, file),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(width: size, height: size * .75, child: image),
        ),
      ),
    );
  }

  Widget _placeholder() => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [C.g100, Color(0xFFCFE3DA)],
          ),
        ),
        padding: const EdgeInsets.all(8),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.image_outlined, color: C.g700, size: 28),
          const SizedBox(height: 4),
          Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(11, 600, C.g700)),
        ]),
      );
}

/// A file that isn't a picture: its kind, name and size; tap opens it.
class _FileChip extends StatelessWidget {
  final SupportFile file;
  final bool onDark;
  const _FileChip({required this.file, required this.onDark});

  @override
  Widget build(BuildContext context) {
    final icon = file.type == 'application/pdf' || file.name.toLowerCase().endsWith('.pdf')
        ? Icons.picture_as_pdf_outlined
        : file.type.startsWith('video/')
            ? Icons.movie_outlined
            : Icons.description_outlined;
    final kb = file.size / 1024;
    final size = file.size <= 0 ? '' : kb < 1024 ? '${kb.round()} KB' : '${(kb / 1024).toStringAsFixed(1)} MB';
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Material(
        color: onDark ? Colors.white.withValues(alpha: .14) : C.ground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: onDark ? Colors.white.withValues(alpha: .3) : C.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => openSupportFile(context, file),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 22, color: onDark ? Colors.white : C.danger),
              const SizedBox(width: 8),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.inter(13, 600, onDark ? Colors.white : C.ink)),
                  if (size.isNotEmpty)
                    Text('‎$size‎',
                        style: T.inter(11.5, 400, onDark ? Colors.white.withValues(alpha: .8) : C.muted)),
                ]),
              ),
              const SizedBox(width: 8),
              Icon(Icons.open_in_new_rounded, size: 16, color: onDark ? Colors.white : C.muted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The reply box: attach, words, send. Picked photos show above it.
class _Composer extends StatelessWidget {
  final TextEditingController text;
  final List<SupportUpload> files;
  final bool busy;
  final VoidCallback onAttach;
  final ValueChanged<int> onRemove;
  final VoidCallback onSend;
  const _Composer({
    required this.text,
    required this.files,
    required this.busy,
    required this.onAttach,
    required this.onRemove,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('hs-composer'),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: C.line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 8, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (files.isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 10, bottom: 4),
                  child: PendingFiles(files: files, onRemove: busy ? null : onRemove, size: 60),
                ),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                IconButton(
                  tooltip: context.tr('hs_attach'),
                  onPressed: busy || files.length >= supportMaxFiles ? null : onAttach,
                  icon: const Icon(Icons.add_photo_alternate_outlined, color: C.g700),
                ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('hs-reply'),
                    controller: text,
                    enabled: !busy,
                    minLines: 1,
                    maxLines: 5,
                    maxLength: 5000,
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      hintText: context.tr('hs_reply_hint'),
                      counterText: '',
                      isDense: true,
                      filled: true,
                      fillColor: C.ground,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                      enabledBorder:
                          OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: const BorderSide(color: C.g600, width: 1.5)),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filled(
                  key: const ValueKey('hs-reply-send'),
                  tooltip: context.tr('hs_send'),
                  style: IconButton.styleFrom(backgroundColor: C.g700, fixedSize: const Size(44, 44)),
                  onPressed: busy ? null : onSend,
                  icon: busy
                      ? const SizedBox(
                          width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: C.disabledFg))
                      : const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                ),
              ]),
            ]),
          ),
        ),
      );
}

/// In place of the reply box on a closed ticket.
class _ClosedPanel extends StatelessWidget {
  final VoidCallback onNew;
  const _ClosedPanel({required this.onNew});
  @override
  Widget build(BuildContext context) => Container(
        key: const ValueKey('hs-closed'),
        width: double.infinity,
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: C.line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.l, 14, Sp.l, 14),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.lock_outline_rounded, size: 18, color: C.muted),
                const SizedBox(width: 6),
                Text(context.tr('hs_closed_banner'), style: T.inter(14, 700, C.ink)),
              ]),
              const SizedBox(height: 4),
              Text(context.tr('hs_closed_sub'), style: T.sub, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onNew,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  label: Text(context.tr('hs_open_new')),
                ),
              ),
            ]),
          ),
        ),
      );
}
