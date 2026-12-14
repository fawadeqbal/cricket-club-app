import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../services/support.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import 'support_chat_screen.dart';

/// Help and support: a big "New ticket" button, then this person's tickets
/// newest first, each with its number, status, last line and a dot while
/// support's reply is unread. Pull to refresh.
class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key});
  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  final _center = SupportCenter.instance;

  @override
  void initState() {
    super.initState();
    if (!_center.loaded) {
      unawaited(_center.attach(context.read<AppState>()));
    } else {
      unawaited(_center.refresh());
    }
  }

  void _new() => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const NewTicketScreen()));

  void _open(SupportTicket t) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SupportChatScreen(ticketId: t.id)));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('hs_title'))),
      body: ListenableBuilder(
        listenable: _center,
        builder: (context, _) {
          final list = _center.tickets;
          return Column(children: [
            if (_center.stale) InfoBanner(context.tr('hs_offline')),
            Expanded(
              child: BallRefresh(
                onRefresh: _center.refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(Sp.l, Sp.l, Sp.l, Sp.xxl),
                  children: [
                    if (!_center.loaded)
                      for (var i = 0; i < 4; i++)
                        const Padding(padding: EdgeInsets.only(bottom: 8), child: Skeleton(height: 84))
                    else if (list.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 40),
                        child: EmptyState(
                          icon: Icons.support_agent_rounded,
                          title: context.tr('hs_empty'),
                          subtitle: context.tr('hs_empty_sub'),
                          action: FilledButton.icon(
                            onPressed: _new,
                            icon: const Icon(Icons.edit_outlined, size: 20),
                            label: Text(context.tr('hs_new')),
                          ),
                        ),
                      )
                    else ...[
                      _Hero(onNew: _new),
                      const SizedBox(height: 20),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
                        child: SectionLabel(context.tr('hs_yours')),
                      ),
                      ListGroup(children: [
                        for (final t in list) TicketRow(ticket: t, onTap: () => _open(t)),
                      ]),
                    ],
                    if (_center.demo && _center.loaded)
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: Text(context.tr('hs_demo'), style: T.help, textAlign: TextAlign.center),
                      ),
                  ],
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

/// The dark card at the top: what this is for, and the New ticket button.
class _Hero extends StatelessWidget {
  final VoidCallback onNew;
  const _Hero({required this.onNew});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(R.card)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: Colors.white.withValues(alpha: .12), shape: BoxShape.circle),
              child: const Icon(Icons.support_agent_rounded, color: C.gold, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr('hs_hero_title'), style: T.grotesk(18, 700, Colors.white)),
                const SizedBox(height: 2),
                Text(context.tr('hs_hero_body'), style: T.inter(13, 400, Colors.white.withValues(alpha: .85))),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: C.gold, foregroundColor: C.g900),
              onPressed: onNew,
              icon: const Icon(Icons.edit_outlined, size: 20),
              label: Text(context.tr('hs_new'), style: T.inter(15, 700, C.g900)),
            ),
          ),
        ]),
      );
}

/// One ticket in the list.
class TicketRow extends StatelessWidget {
  final SupportTicket ticket;
  final VoidCallback? onTap;
  final DateTime? now;
  const TicketRow({super.key, required this.ticket, this.onTap, this.now});

  @override
  Widget build(BuildContext context) {
    final t = ticket;
    final lang = context.watch<AppState>().lang;
    final unread = t.unread > 0;
    final preview = t.preview.isEmpty
        ? context.tr('hs_a_file')
        : t.lastFrom == 'admin'
            ? '${context.tr('hs_support')}: ${t.preview}'
            : '${context.tr('hs_you')}: ${t.preview}';
    return Material(
      color: unread ? C.g50 : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CategoryIcon(t.category),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Text(t.subject,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: T.inter(15, unread ? 700 : 600, C.ink).copyWith(height: 1.3)),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(supportWhen(context, lang, t.lastMessageAt, now: now),
                        style: T.inter(12, unread ? 600 : 400, unread ? C.g700 : C.muted)),
                  ),
                ]),
                const SizedBox(height: 3),
                Row(children: [
                  Expanded(
                    child: Text(preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: unread ? T.sub.copyWith(color: C.ink) : T.sub),
                  ),
                  if (unread) ...[
                    const SizedBox(width: 8),
                    Container(
                      key: const ValueKey('unread-dot'),
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(color: C.g600, shape: BoxShape.circle),
                    ),
                  ],
                ]),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  StatusChip(t.status),
                  Text(context.tr('hs_number', {'n': t.number}), style: T.inter(12, 500, C.muted)),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// When something was said: "5m ago", "3:40 PM", "Tue", "4 Dec".
String supportWhen(BuildContext context, String lang, DateTime at, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final sameDay = at.year == t.year && at.month == t.month && at.day == t.day;
  if (sameDay) {
    return t.difference(at).inMinutes < 60 ? context.since(at, now: t, suffix: true) : clockText(lang, at);
  }
  if (t.difference(at).inDays < 6) return DateFormat.E(lang).format(at);
  return DateFormat.MMMd(lang).format(at);
}

/// A ticket's state as a small tinted label.
class StatusChip extends StatelessWidget {
  final String status;
  const StatusChip(this.status, {super.key});

  static (Color, Color) colors(String status) => switch (status) {
        'open' => (const Color(0xFFE3ECFB), C.four),
        'in_progress' => (const Color(0xFFEEE7FB), const Color(0xFF5B3BA8)),
        'waiting_on_user' => (C.dueBg, C.dueFg),
        'resolved' => (C.paidBg, C.paidFg),
        _ => (C.voidBg, C.muted),
      };

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = colors(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Text(context.tr('hs_st_$status'), style: T.inter(11.5, 700, fg)),
    );
  }
}

IconData categoryIcon(String c) => switch (c) {
      'account' => Icons.person_outline_rounded,
      'billing' => Icons.receipt_long_outlined,
      'scoring' => Icons.sports_cricket_outlined,
      'live' => Icons.sensors_rounded,
      'bug' => Icons.bug_report_outlined,
      'other' => Icons.more_horiz_rounded,
      _ => Icons.help_outline_rounded,
    };

class CategoryIcon extends StatelessWidget {
  final String category;
  const CategoryIcon(this.category, {super.key});
  @override
  Widget build(BuildContext context) => IconCircle(categoryIcon(category));
}

// ------------------------------------------------------------ new ticket

/// A new ticket: what it's about, a subject, the message and up to five
/// photos. Send opens the conversation.
class NewTicketScreen extends StatefulWidget {
  final String? category;

  /// Files to start with, such as a screenshot shared into the app.
  final List<SupportUpload> files;
  const NewTicketScreen({super.key, this.category, this.files = const []});
  @override
  State<NewTicketScreen> createState() => _NewTicketScreenState();
}

class _NewTicketScreenState extends State<NewTicketScreen> {
  late String _category = widget.category ?? 'general';
  final _subject = TextEditingController();
  final _message = TextEditingController();
  late final _files = <SupportUpload>[...widget.files.take(supportMaxFiles)];
  String? _subjectError, _messageError;
  bool _busy = false;

  bool get _dirty => _subject.text.trim().isNotEmpty || _message.text.trim().isNotEmpty || _files.isNotEmpty;

  @override
  void dispose() {
    _subject.dispose();
    _message.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final picked = await pickSupportFiles(context, room: supportMaxFiles - _files.length);
    if (picked.isNotEmpty && mounted) setState(() => _files.addAll(picked));
  }

  Future<void> _send() async {
    final subject = _subject.text.trim(), message = _message.text.trim();
    setState(() {
      _subjectError = subject.isEmpty ? context.trr('hs_need_subject') : null;
      _messageError = message.isEmpty ? context.trr('hs_need_message') : null;
    });
    if (_subjectError != null || _messageError != null || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await SupportCenter.instance.open(
        subject: subject,
        body: message,
        category: _category,
        files: List.of(_files),
      );
      if (!mounted) return;
      toast(context,
          r.filesFailed ? context.trr('hs_files_failed') : context.trr('hs_sent', {'n': r.thread.number}));
      unawaited(Navigator.pushReplacement(
          context, MaterialPageRoute<void>(builder: (_) => SupportChatScreen(ticketId: r.thread.id))));
    } catch (e) {
      if (mounted) toast(context, context.trr(SupportError.from(e).key));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty || _busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final ok = await confirmDialog(context,
            title: context.trr('hs_discard'),
            body: context.trr('hs_discard_body'),
            yes: context.trr('hs_discard_yes'),
            danger: true);
        // Navigator.pop leaves even though this scope says it can't.
        if (ok && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(context.tr('hs_new'))),
        body: ListView(padding: const EdgeInsets.fromLTRB(Sp.l, Sp.l, Sp.l, Sp.xxl), children: [
          FieldBlock(
            label: context.tr('hs_cat'),
            child: ChoiceChips<String>(
              options: [for (final c in supportCategories) (c, context.tr('hs_cat_$c'))],
              value: _category,
              onChanged: _busy ? (_) {} : (c) => setState(() => _category = c),
            ),
          ),
          const SizedBox(height: 20),
          FieldBlock(
            label: context.tr('hs_subject'),
            child: TextField(
              key: const ValueKey('hs-subject'),
              controller: _subject,
              enabled: !_busy,
              maxLength: 140,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              onChanged: (_) {
                if (_subjectError != null) setState(() => _subjectError = null);
              },
              decoration: InputDecoration(
                  hintText: context.tr('hs_subject_hint'), errorText: _subjectError, counterText: ''),
            ),
          ),
          const SizedBox(height: 16),
          FieldBlock(
            label: context.tr('hs_message'),
            child: TextField(
              key: const ValueKey('hs-message'),
              controller: _message,
              enabled: !_busy,
              minLines: 5,
              maxLines: 12,
              maxLength: 5000,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              onChanged: (_) {
                if (_messageError != null) setState(() => _messageError = null);
              },
              decoration: InputDecoration(
                hintText: context.tr('hs_message_hint'),
                hintMaxLines: 3,
                errorText: _messageError,
                counterText: '',
                alignLabelWithHint: true,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(children: [
            Text(context.tr('hs_photos'), style: T.inter(14, 600, C.ink)),
            const SizedBox(width: 8),
            Flexible(child: Text(context.tr('hs_photos_sub'), style: T.help, overflow: TextOverflow.ellipsis)),
          ]),
          const SizedBox(height: 8),
          PendingFiles(
            files: _files,
            onRemove: _busy ? null : (i) => setState(() => _files.removeAt(i)),
            onAdd: _busy || _files.length >= supportMaxFiles ? null : _add,
            size: 84,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            key: const ValueKey('hs-send'),
            onPressed: _busy ? null : _send,
            icon: _busy
                ? const SizedBox(
                    width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: C.disabledFg))
                : const Icon(Icons.send_rounded, size: 20),
            label: Text(context.tr(_busy ? 'hs_sending' : 'hs_send')),
          ),
        ]),
      ),
    );
  }
}

/// Photos picked but not sent: thumbnails with a remove button, and an
/// add tile while there's room.
class PendingFiles extends StatelessWidget {
  final List<SupportUpload> files;
  final ValueChanged<int>? onRemove;
  final VoidCallback? onAdd;
  final double size;
  const PendingFiles({super.key, required this.files, this.onRemove, this.onAdd, this.size = 64});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: size + 8,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.only(top: 8), children: [
          for (final (i, f) in files.indexed) ...[
            Stack(clipBehavior: Clip.none, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: size,
                  height: size,
                  child: f.isImage
                      ? Image.memory(f.bytes, fit: BoxFit.cover, gaplessPlayback: true,
                          errorBuilder: (_, _, _) => _FileTile(name: f.name, size: size))
                      : _FileTile(name: f.name, size: size),
                ),
              ),
              if (onRemove != null)
                PositionedDirectional(
                  top: -8,
                  end: -8,
                  child: Semantics(
                    button: true,
                    label: context.tr('hs_remove_photo'),
                    child: InkResponse(
                      onTap: () => onRemove!(i),
                      radius: 18,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: C.ink,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(width: 12),
          ],
          if (onAdd != null)
            Semantics(
              button: true,
              label: context.tr('hs_attach'),
              child: InkWell(
                onTap: onAdd,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: C.inputBorder, width: 1.5),
                  ),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.add_photo_alternate_outlined, color: C.g700, size: 26),
                    if (size >= 72) ...[
                      const SizedBox(height: 4),
                      Text(context.tr('hs_add_photo'), style: T.inter(12, 600, C.g700)),
                    ],
                  ]),
                ),
              ),
            ),
        ]),
      );
}

class _FileTile extends StatelessWidget {
  final String name;
  final double size;
  const _FileTile({required this.name, required this.size});
  @override
  Widget build(BuildContext context) => Container(
        color: C.g100,
        padding: const EdgeInsets.all(6),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          const Icon(Icons.insert_drive_file_outlined, color: C.g700),
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(10, 500, C.g700)),
        ]),
      );
}

/// Asks gallery or camera, then gives back what was picked (at most
/// [room]), made small enough to send. Files support can't take are left
/// out with a message.
Future<List<SupportUpload>> pickSupportFiles(BuildContext context, {int room = supportMaxFiles}) async {
  if (room <= 0) {
    toast(context, context.trr('hs_err_too_many'));
    return const [];
  }
  final src = await showAppSheet<ImageSource>(
    context,
    SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.l),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.trr('hs_attach'), style: T.h2),
          const SizedBox(height: Sp.s),
          ListGroup(children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.trr('hs_pick_gallery')),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(context.trr('hs_pick_camera')),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ]),
        ]),
      ),
    ),
  );
  if (src == null) return const [];
  try {
    final picker = ImagePicker();
    final List<XFile> picked;
    if (src == ImageSource.camera || room == 1) {
      final f = await picker.pickImage(source: src, maxWidth: 2000, maxHeight: 2000, imageQuality: 85);
      picked = [?f];
    } else {
      picked = await picker.pickMultiImage(maxWidth: 2000, maxHeight: 2000, imageQuality: 85, limit: room);
    }
    final out = <SupportUpload>[];
    String? problem;
    for (final f in picked.take(room)) {
      final type = SupportUpload.typeOf(f.name) ?? f.mimeType;
      if (type == null || !supportFileTypes.values.contains(type)) {
        problem = 'hs_err_type';
        continue;
      }
      final Uint8List bytes = await f.readAsBytes();
      if (bytes.length > supportMaxBytes) {
        problem = 'hs_err_too_big';
        continue;
      }
      out.add(SupportUpload(name: f.name, bytes: bytes, type: type));
    }
    if (picked.length > room) problem = 'hs_err_too_many';
    if (problem != null && context.mounted) toast(context, context.trr(problem));
    return out;
  } catch (e) {
    debugPrint('pick support file: $e');
    if (context.mounted) toast(context, context.trr('hs_pick_failed'));
    return const [];
  }
}

/// Opens a file of a message: a picture full screen, anything else in the
/// phone's viewer through a short-lived link.
Future<void> openSupportFile(BuildContext context, SupportFile f) async {
  final center = SupportCenter.instance;
  final bytes = center.localBytes(f.path);
  if (f.isImage && bytes != null) {
    return _viewer(context, Image.memory(bytes, fit: BoxFit.contain));
  }
  if (center.filesAsBytes) {
    final data = await center.fileBytes(f.path);
    if (!context.mounted) return;
    if (data == null) return toast(context, context.trr('hs_file_failed'));
    if (f.isImage) return _viewer(context, Image.memory(data, fit: BoxFit.contain));
    // Other files go to the phone's apps (a viewer, Files, WhatsApp ...).
    await SharePlus.instance.share(ShareParams(files: [XFile.fromData(data, name: f.name, mimeType: f.type)]));
    return;
  }
  final url = await center.signedUrl(f.path);
  if (!context.mounted) return;
  if (url == null) {
    return toast(context, context.trr(center.demo ? 'hs_file_demo' : 'hs_file_failed'));
  }
  if (f.isImage) return _viewer(context, Image.network(url, fit: BoxFit.contain));
  final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) toast(context, context.trr('hs_file_failed'));
}

Future<void> _viewer(BuildContext context, Widget image) => Navigator.push(
      context,
      GrowRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black),
          body: InteractiveViewer(maxScale: 5, child: Center(child: image)),
        ),
      ),
    );
