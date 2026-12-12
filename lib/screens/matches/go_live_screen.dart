import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/features.dart';
import '../../data/app_state.dart';
import '../../data/repository.dart';
import '../../l10n/strings.dart';
import '../../live/live_stream.dart';
import '../../live/overlay.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import 'live_destinations.dart';
import '../../widgets/touch.dart' show withTick;

/// Setup before going live: which connected page or profile, phone position
/// and what the strip shows. Pops `true` once the camera is on and connecting.
class GoLiveScreen extends StatefulWidget {
  final String matchId;
  final int innings;
  const GoLiveScreen({super.key, required this.matchId, required this.innings});
  @override
  State<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends State<GoLiveScreen> {
  LiveSettings? s;
  bool busy = false;
  String? err;

  @override
  void initState() {
    super.initState();
    LiveSettings.load(repo: context.read<AppState>().repo).then((v) {
      if (!mounted) return;
      setState(() {
        s = v;
      });
    });
  }

  Future<void> _go() async {
    final st = s!;
    final dest = st.current;
    if (dest == null || !dest.usable) {
      setState(() => err = context.trr('pick_destination'));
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
    final app = context.read<AppState>();
    await st.save();
    // A connected page: the server starts this match's live video on it,
    // public as soon as the video arrives.
    st.liveUrl = null;
    if (dest.connected) {
      final m = app.data.matches.firstWhere((x) => x.id == widget.matchId);
      final t = app.tournament(m.tournamentId);
      try {
        st.liveUrl = await app.repo?.fbStreamUrl(
          dest.id,
          '${m.teamA} vs ${m.teamB}',
          [if (t != null) t.name, m.format, if (m.ground.isNotEmpty) m.ground, app.club.name].join(' · '),
        );
        if (st.liveUrl == null) throw StateError('offline');
      } catch (e) {
        if (!mounted) return;
        final why = e is ServerMessage ? e.message : context.trr('fbl_connect_failed');
        setState(() {
          busy = false;
          err = context.trr('fbl_stream_failed', {'reason': why});
        });
        return;
      }
      if (!mounted) return;
    }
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
        // The Pro badge sits with the name: the bar keeps only back and title.
        title: Row(children: [
          Flexible(child: Text(context.tr('go_live_fb'), overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 10),
          const StatusBadge.pro(),
        ]),
      ),
      body: st == null
          ? ListView(padding: const EdgeInsets.all(16), children: [Skeleton.card(height: 180), const SizedBox(height: 12), Skeleton.card()])
          : ListView(padding: const EdgeInsets.all(16), children: [
              StripPreview(match: m, innings: widget.innings, club: app.club.name),
              const SizedBox(height: 16),
              Text(context.tr('post_on').toUpperCase(), style: T.label),
              const SizedBox(height: 6),
              DestinationList(settings: st, onChanged: () => setState(() => err = null)),
              const SizedBox(height: 4),
              Text(context.tr('phone_on_tripod').toUpperCase(), style: T.label),
              const SizedBox(height: 6),
              Segmented(
                options: [context.tr('sideways'), context.tr('upright')],
                index: st.upright ? 1 : 0,
                onChanged: (i) => setState(() => st.upright = i == 1),
              ),
              const SizedBox(height: 16),
              Text(context.tr('picture').toUpperCase(), style: T.label),
              const SizedBox(height: 6),
              ChoiceChips<int>(
                options: [(480, context.tr('res_480')), (720, '720p'), (1080, '1080p')],
                value: st.res,
                onChanged: (v) => setState(() => st.res = v),
              ),
              if (Features.overlaySwitches) ...[
                const SizedBox(height: 16),
                ListGroup(children: [
                  SwitchListTile(
                    value: st.strip,
                    onChanged: withTick((v) => setState(() => st.strip = v)),
                    title: Text(context.tr('score_strip'), style: T.title),
                    subtitle: Text(context.tr('score_strip_sub'), style: T.sub),
                  ),
                  SwitchListTile(
                    value: st.popups,
                    onChanged: withTick(st.strip ? (v) => setState(() => st.popups = v) : null),
                    title: Text(context.tr('popups'), style: T.title),
                    subtitle: Text(context.tr('popups_sub'), style: T.sub),
                  ),
                ]),
              ],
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
    final d = OverlayData.fromMatch(match, innings,
        club: club, clubPic: PicRef.club(context.read<AppState>().club.id));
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
