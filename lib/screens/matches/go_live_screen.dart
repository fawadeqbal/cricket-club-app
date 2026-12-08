import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../live/live_stream.dart';
import '../../live/overlay.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Setup before going live: where to post, stream key, phone position and
/// what the strip shows. Pops `true` once the camera is on and connecting.
class GoLiveScreen extends StatefulWidget {
  final String matchId;
  final int innings;
  const GoLiveScreen({super.key, required this.matchId, required this.innings});
  @override
  State<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends State<GoLiveScreen> {
  LiveSettings? s;
  final key = TextEditingController();
  bool busy = false;
  String? err;

  @override
  void initState() {
    super.initState();
    LiveSettings.load().then((v) {
      if (!mounted) return;
      setState(() {
        s = v;
        key.text = v.streamKey;
      });
    });
  }

  Future<void> _go() async {
    final st = s!;
    st.streamKey = key.text.trim();
    if (st.streamKey.isEmpty) {
      setState(() => err = context.trr('stream_key_needed'));
      return;
    }
    if (!LiveStream.supported) {
      setState(() => err = context.trr('live_android_only'));
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    await st.save();
    final live = LiveStream.instance;
    try {
      if (!await live.askPermissions()) {
        setState(() {
          busy = false;
          err = context.trr('camera_denied');
        });
        return;
      }
      await live.open(widget.matchId, st);
      await live.start();
      if (mounted) Navigator.pop(context, true);
    } on PlatformException catch (e) {
      await live.close();
      if (!mounted) return;
      setState(() {
        busy = false;
        err = context.trr('camera_failed', {'reason': e.message ?? e.code});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = s;
    final app = context.watch<AppState>();
    final m = app.data.matches.firstWhere((x) => x.id == widget.matchId);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('go_live_fb')),
        actions: const [Padding(padding: EdgeInsets.only(right: 12), child: Center(child: StatusBadge.pro()))],
      ),
      body: st == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              StripPreview(match: m, innings: widget.innings, club: app.club.name),
              const SizedBox(height: 16),
              Text(context.tr('post_on').toUpperCase(), style: T.label),
              const SizedBox(height: 6),
              Segmented(
                options: [context.tr('dest_page'), context.tr('dest_profile'), context.tr('dest_group')],
                index: const ['page', 'profile', 'group'].indexOf(st.destination).clamp(0, 2),
                onChanged: (i) => setState(() => st.destination = const ['page', 'profile', 'group'][i]),
              ),
              const SizedBox(height: 16),
              FieldBlock(
                label: context.tr('stream_key'),
                child: TextField(
                  controller: key,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    hintText: context.tr('stream_key_hint'),
                    suffixIcon: IconButton(
                      tooltip: context.tr('paste_key'),
                      icon: const Icon(Icons.content_paste),
                      onPressed: () async {
                        final c = await Clipboard.getData('text/plain');
                        if (c?.text != null) setState(() => key.text = c!.text!.trim());
                      },
                    ),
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
              const SizedBox(height: 4),
              Text(context.tr('phone_on_tripod').toUpperCase(), style: T.label),
              const SizedBox(height: 6),
              Segmented(
                options: [context.tr('sideways'), context.tr('upright')],
                index: st.upright ? 1 : 0,
                onChanged: (i) => setState(() => st.upright = i == 1),
              ),
              const SizedBox(height: 6),
              Text(context.tr('tripod_help'), style: T.help),
              const SizedBox(height: 16),
              Text(context.tr('picture').toUpperCase(), style: T.label),
              const SizedBox(height: 6),
              ChoiceChips<bool>(
                options: const [(false, '720p'), (true, '1080p')],
                value: st.hd,
                onChanged: (v) => setState(() => st.hd = v),
              ),
              const SizedBox(height: 16),
              ListGroup(children: [
                SwitchListTile(
                  value: st.strip,
                  onChanged: (v) => setState(() => st.strip = v),
                  title: Text(context.tr('score_strip'), style: T.title),
                  subtitle: Text(context.tr('score_strip_sub'), style: T.sub),
                ),
                SwitchListTile(
                  value: st.popups,
                  onChanged: st.strip ? (v) => setState(() => st.popups = v) : null,
                  title: Text(context.tr('popups'), style: T.title),
                  subtitle: Text(context.tr('popups_sub'), style: T.sub),
                ),
              ]),
              if (err != null) ...[
                const SizedBox(height: 12),
                Text(err!, style: T.err),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: C.danger, minimumSize: const Size.fromHeight(48)),
                onPressed: busy ? null : _go,
                icon: busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.circle, size: 12),
                label: Text(context.tr('go_live_start')),
              ),
            ]),
    );
  }
}

/// The strip drawn over a stand-in picture, so the scorer sees what viewers
/// will see before the camera is on.
class StripPreview extends StatelessWidget {
  final MatchRecord match;
  final int innings;
  final String club;
  const StripPreview({super.key, required this.match, required this.innings, required this.club});

  @override
  Widget build(BuildContext context) {
    final d = OverlayData.fromMatch(match, innings, club: club);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(fit: StackFit.expand, children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFA9CCE2), Color(0xFF33433E), Color(0xFF4F8E3B), Color(0xFF5A9B45)],
                stops: [0, .3, .4, 1],
              ),
            ),
          ),
          CustomPaint(painter: OverlayPainter(d)),
        ]),
      ),
    );
  }
}

/// Step by step: where to find the Facebook stream key. Pops with the pasted
/// key, if the scorer pastes one here.
class StreamKeyHelpScreen extends StatelessWidget {
  const StreamKeyHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    Widget step(int n, String t, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: C.g700,
              child: Text('$n', style: T.inter(13, 700, Colors.white)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t, style: T.title),
                const SizedBox(height: 2),
                Text(sub, style: T.sub),
              ]),
            ),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('key_help_title'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(context.tr('key_help_intro'), style: T.body.copyWith(height: 1.45)),
        const SizedBox(height: 12),
        AppCard(
          child: Column(children: [
            step(1, context.tr('key_step1'), context.tr('key_step1_sub')),
            step(2, context.tr('key_step2'), context.tr('key_step2_sub')),
            step(3, context.tr('key_step3'), context.tr('key_step3_sub')),
            step(4, context.tr('key_step4'), context.tr('key_step4_sub')),
            step(5, context.tr('key_step5'), context.tr('key_step5_sub')),
          ]),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () => launchUrl(Uri.parse('https://www.facebook.com/live/producer'),
              mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new),
          label: Text(context.tr('open_live_producer')),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.dueBg, borderRadius: BorderRadius.circular(10)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.lock_outline, size: 18, color: Color(0xFF5C3600)),
            const SizedBox(width: 8),
            Expanded(child: Text(context.tr('key_private'), style: T.inter(13, 500, const Color(0xFF5C3600)))),
          ]),
        ),
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () async {
            final c = await Clipboard.getData('text/plain');
            if (!context.mounted) return;
            final text = c?.text?.trim() ?? '';
            if (text.isNotEmpty) toast(context, context.trr('key_pasted'));
            Navigator.pop(context, text);
          },
          child: Text(context.tr('paste_key')),
        ),
      ]),
    );
  }
}
