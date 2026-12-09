import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../live/live_stream.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/tap_guard.dart';
import 'go_live_screen.dart' show StreamKeyHelpScreen;

const _kinds = ['page', 'profile', 'group'];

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

IconData _kindIcon(String kind) => switch (kind) {
      'profile' => Icons.person_outline,
      'group' => Icons.groups_outlined,
      _ => Icons.flag_outlined,
    };

/// The saved destinations, one picked. Tap the pencil to edit, or add a new
/// one. Saves to the phone straight away.
class DestinationList extends StatefulWidget {
  final LiveSettings settings;
  final VoidCallback? onChanged;
  const DestinationList({super.key, required this.settings, this.onChanged});
  @override
  State<DestinationList> createState() => _DestinationListState();
}

class _DestinationListState extends State<DestinationList> {
  LiveSettings get s => widget.settings;

  Future<void> _edit([LiveDestination? d]) async {
    final changed = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => DestinationEditScreen(settings: s, dest: d)));
    if (changed == true && mounted) {
      setState(() {});
      widget.onChanged?.call();
    }
  }

  Future<void> _pick(LiveDestination d) async {
    setState(() => s.currentId = d.id);
    await s.save();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final cur = s.current;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (s.destinations.isEmpty)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(12)),
          child: Text(context.tr('no_destinations'), style: T.sub),
        )
      else
        ListGroup(children: [
          for (final d in s.destinations)
            ListTile(
              onTap: () => _pick(d),
              leading: Icon(
                d.id == cur?.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: d.id == cur?.id ? C.g700 : C.muted,
              ),
              title: Row(children: [
                Icon(_kindIcon(d.kind), size: 18, color: C.g700),
                const SizedBox(width: 6),
                Flexible(child: Text(destinationTitle(context, d), style: T.title, overflow: TextOverflow.ellipsis)),
              ]),
              subtitle: Text(
                  d.connected
                      ? context.tr('fbl_connected_aud', {'aud': audienceLabel(context, d)})
                      : '${_kindLabel(context, d.kind)} · ${d.masked}',
                  style: T.sub),
              // A connected page is managed in More › Facebook live.
              trailing: d.connected
                  ? null
                  : IconButton(
                      tooltip: context.tr('edit_destination'),
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _edit(d),
                    ),
            ),
        ]),
      const SizedBox(height: 8),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () => _edit(),
          icon: const Icon(Icons.add),
          label: Text(context.tr('add_destination')),
        ),
      ),
    ]);
  }
}

/// Add or change one destination: name, page/profile/group, stream key.
/// Pops `true` when something was saved or deleted.
class DestinationEditScreen extends StatefulWidget {
  final LiveSettings settings;
  final LiveDestination? dest;
  const DestinationEditScreen({super.key, required this.settings, this.dest});
  @override
  State<DestinationEditScreen> createState() => _DestinationEditScreenState();
}

class _DestinationEditScreenState extends State<DestinationEditScreen> {
  late final name = TextEditingController(text: widget.dest?.name ?? '');
  late final key = TextEditingController(text: widget.dest?.key ?? '');
  late String kind = widget.dest?.kind ?? 'page';
  bool showKey = false;
  String? err;

  late final String _newId = LiveDestination.newId();

  Future<void> _save() => once(this, _doSave);

  Future<void> _doSave() async {
    if (key.text.trim().isEmpty) {
      setState(() => err = context.trr('stream_key_needed'));
      return;
    }
    final d = widget.dest ?? LiveDestination(id: _newId);
    d
      ..name = name.text.trim()
      ..kind = kind
      ..key = key.text.trim();
    await widget.settings.saveDestination(d);
    if (mounted) Navigator.pop(context, true);
  }

  Future<void> _delete() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(context.tr('delete_destination_q')),
        content: Text(context.tr('delete_destination_body')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.tr('cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.danger),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('delete_destination')),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await widget.settings.deleteDestination(widget.dest!.id);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(context.tr(widget.dest == null ? 'add_destination' : 'edit_destination')),
          actions: [
            if (widget.dest != null)
              IconButton(
                tooltip: context.tr('delete_destination'),
                icon: const Icon(Icons.delete_outline),
                onPressed: _delete,
              ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text(context.tr('post_on').toUpperCase(), style: T.label),
          const SizedBox(height: 6),
          Segmented(
            options: [for (final k in _kinds) _kindLabel(context, k)],
            index: _kinds.indexOf(kind).clamp(0, 2),
            onChanged: (i) => setState(() => kind = _kinds[i]),
          ),
          const SizedBox(height: 16),
          FieldBlock(
            label: context.tr('dest_name'),
            child: TextField(
              controller: name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(hintText: context.tr('dest_name_hint')),
            ),
          ),
          const SizedBox(height: 12),
          FieldBlock(
            label: context.tr('stream_key'),
            child: TextField(
              controller: key,
              obscureText: !showKey,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                hintText: context.tr('stream_key_hint'),
                suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: context.tr(showKey ? 'hide_key' : 'show_key'),
                    icon: Icon(showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    onPressed: () => setState(() => showKey = !showKey),
                  ),
                  IconButton(
                    tooltip: context.tr('paste_key'),
                    icon: const Icon(Icons.content_paste),
                    onPressed: () async {
                      final c = await Clipboard.getData('text/plain');
                      if (c?.text != null) setState(() => key.text = c!.text!.trim());
                    },
                  ),
                ]),
              ),
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () async {
                final pasted = await Navigator.push<String>(
                    context, MaterialPageRoute(builder: (_) => const StreamKeyHelpScreen()));
                if (pasted != null && pasted.isNotEmpty) setState(() => key.text = pasted);
              },
              child: Text(context.tr('stream_key_how')),
            ),
          ),
          Text(context.tr('dest_once_help'), style: T.help),
          if (err != null) ...[
            const SizedBox(height: 12),
            Text(err!, style: T.err),
          ],
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _save,
            child: Text(context.tr('save')),
          ),
        ]),
      );
}

/// From More: manage the saved Facebook destinations outside a match.
class LiveDestinationsScreen extends StatefulWidget {
  const LiveDestinationsScreen({super.key});
  @override
  State<LiveDestinationsScreen> createState() => _LiveDestinationsScreenState();
}

class _LiveDestinationsScreenState extends State<LiveDestinationsScreen> {
  LiveSettings? s;

  @override
  void initState() {
    super.initState();
    LiveSettings.load(repo: context.read<AppState>().repo).then((v) {
      if (mounted) setState(() => s = v);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(context.tr('fb_destinations'))),
        body: s == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.all(16), children: [
                Text(context.tr('fb_destinations_sub'), style: T.sub),
                const SizedBox(height: 12),
                DestinationList(settings: s!),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: C.dueBg, borderRadius: BorderRadius.circular(10)),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Icon(Icons.lock_outline, size: 18, color: Color(0xFF5C3600)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(context.tr('key_private'), style: T.inter(13, 500, const Color(0xFF5C3600)))),
                  ]),
                ),
              ]),
      );
}
