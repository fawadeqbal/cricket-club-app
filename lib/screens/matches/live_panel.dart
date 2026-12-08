import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../live/live_stream.dart';
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// The camera picture (with the strip already drawn on it by the phone).
class LivePreview extends StatelessWidget {
  const LivePreview({super.key});
  @override
  Widget build(BuildContext context) {
    final live = LiveStream.instance;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: C.ink,
          child: live.textureId == null ? const SizedBox() : Texture(textureId: live.textureId!),
        ),
      ),
    );
  }
}

/// ON AIR timer, connection, mute, switch camera and stop.
class LiveControls extends StatefulWidget {
  final bool dark; // on the green app bar (sideways layout)
  final VoidCallback onStop;
  const LiveControls({super.key, required this.onStop, this.dark = false});
  @override
  State<LiveControls> createState() => _LiveControlsState();
}

class _LiveControlsState extends State<LiveControls> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _clock(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0
        ? '$h:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}'
        : '${two(d.inMinutes)}:${two(d.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final live = LiveStream.instance;
    final fg = widget.dark ? Colors.white : C.ink;
    final sub = widget.dark ? const Color(0xFFCFE7DC) : C.muted;
    final String badge;
    switch (live.state) {
      case LiveState.live:
        badge = '● ${context.tr('on_air')} ${_clock(DateTime.now().difference(live.liveSince ?? DateTime.now()))}';
      case LiveState.connecting:
        badge = context.tr('connecting');
      case LiveState.reconnecting:
        badge = live.retryAttempt <= 0
            ? context.tr('reconnecting')
            : live.retryMax > 0
                ? context.tr('retry_n', {'n': live.retryAttempt, 'max': live.retryMax})
                // Was on air: it keeps trying until the scorer stops.
                : context.tr('retry_open', {'n': live.retryAttempt});
      default:
        badge = '● ${context.tr('on_air')}';
    }
    final mbps = live.bitrate / 1000000;
    // Auto quality keeps frames flowing; "weak" means it is sending less
    // than the picked quality (lower bitrate or a smaller picture).
    final good = live.qMax > 0
        ? !live.qualityLowered && live.qualityShare >= .7
        : mbps >= live.settings.bitrate / 1000000 * .6;
    final res = live.qHeight > 0 ? '${live.qHeight}p · ' : '';
    final quality = live.qualityLowered
        ? context.tr('auto_lowered', {'p': live.qHeight})
        : '${context.tr(good ? 'good_conn' : 'weak_conn')} · $res${mbps.toStringAsFixed(1)} Mbps';
    Widget btn(IconData icon, String tip, VoidCallback onTap, {bool red = false}) => Padding(
      padding: const EdgeInsetsDirectional.only(start: 6),
      child: Material(
        color: red ? C.danger : (widget.dark ? Colors.white.withValues(alpha: .14) : Colors.white),
        shape: CircleBorder(side: red || widget.dark ? BorderSide.none : const BorderSide(color: C.line)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Tooltip(
            message: tip,
            child: SizedBox(width: 40, height: 40, child: Icon(icon, size: 20, color: red ? Colors.white : fg)),
          ),
        ),
      ),
    );
    final reason = live.state == LiveState.reconnecting ? live.retryReason : null;
    var hint = LiveStream.reasonHint(reason);
    // Already on air before the drop: the key worked, so don't blame it.
    if (reason != null && live.retryMax == 0 && hint != 'no_internet') hint = 'conn_lost';
    Widget reasonText(int lines) => Tooltip(
      message: reason!,
      child: Text(
        hint != null ? context.tr(hint) : reason,
        style: T.inter(12, 500, widget.dark ? sub : C.warn),
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 440;
        final row = Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: live.state == LiveState.live ? C.danger : C.warn,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(badge, style: T.inter(12, 700, Colors.white)),
            ),
            const SizedBox(width: 8),
            if (live.state == LiveState.live && live.bitrate > 0)
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: good ? C.success : C.warn),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        quality,
                        style: T.inter(12, 500, sub),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              )
            else if (reason != null && !narrow)
              Expanded(child: reasonText(2))
            else
              const Spacer(),
            btn(
              live.muted ? Icons.mic_off : Icons.mic_none,
              context.tr(live.muted ? 'unmute_mic' : 'mute_mic'),
              live.toggleMute,
            ),
            btn(Icons.cameraswitch_outlined, context.tr('switch_camera'), live.switchCamera),
            btn(Icons.stop_rounded, context.tr('end_stream'), widget.onStop, red: true),
          ],
        );
        if (reason == null || !narrow) return row;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            row,
            Padding(padding: const EdgeInsets.only(top: 4), child: reasonText(2)),
          ],
        );
      },
    );
  }
}

/// Before going live: invites the scorer to stream, with ✕ to say no.
class GoLiveCard extends StatelessWidget {
  final VoidCallback onGoLive, onHide;
  final bool isPro;
  const GoLiveCard({super.key, required this.onGoLive, required this.onHide, required this.isPro});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: C.g50,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFF9FB5AB), width: 1.5),
    ),
    child: Stack(
      children: [
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const IconCircle(Icons.videocam_outlined),
                const SizedBox(height: 8),
                Text(context.tr('stream_this'), style: T.title, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(context.tr('stream_this_sub'), style: T.sub, textAlign: TextAlign.center),
                const SizedBox(height: 10),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: C.danger),
                  onPressed: onGoLive,
                  icon: const Icon(Icons.circle, size: 10),
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(context.tr('go_live')),
                      if (!isPro) ...[const SizedBox(width: 6), const StatusBadge.pro()],
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(context.tr('not_streaming_hint'), style: T.help, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
        PositionedDirectional(
          top: 0,
          end: 0,
          child: IconButton(
            tooltip: context.tr('not_streaming'),
            icon: const Icon(Icons.close, color: C.muted, size: 20),
            onPressed: onHide,
          ),
        ),
      ],
    ),
  );
}

/// Not streaming: the last few overs ball by ball, and what's needed.
class RecentOversPanel extends StatelessWidget {
  final Innings inn;
  final String? need; // "Need 35 off 14"
  final String? needSub;
  final String? footer;
  const RecentOversPanel({super.key, required this.inn, this.need, this.needSub, this.footer});

  @override
  Widget build(BuildContext context) {
    final overs = <(int, List<Ball>)>[];
    final done = inn.overs.length;
    if (inn.thisOver.isNotEmpty) overs.add((done + 1, inn.thisOver));
    for (var i = done - 1; i >= 0 && overs.length < 3; i--) {
      overs.add((i + 1, inn.overs[i]));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text(context.tr('recent_overs').toUpperCase(), style: T.label)),
                  Text(context.tr('runs_col'), style: T.help),
                ],
              ),
              const SizedBox(height: 6),
              if (overs.isEmpty) Text('—', style: T.sub),
              for (final (n, balls) in overs)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(width: 48, child: Text(context.tr('ov_n', {'n': n}), style: T.inter(13, 600, C.ink))),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final b in balls) ...[Transform.scale(scale: .8, child: BallChip(b.label))],
                            ],
                          ),
                        ),
                      ),
                      Text('${balls.fold<int>(0, (s, b) => s + b.total)}', style: T.inter(13, 600, C.muted)),
                    ],
                  ),
                ),
              if (footer != null) ...[
                const SizedBox(height: 4),
                Text(footer!, style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        ),
        if (need != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: C.g700, borderRadius: BorderRadius.circular(10)),
            child: Row(
              children: [
                Expanded(child: Text(need!, style: T.grotesk(16, 700, Colors.white))),
                if (needSub != null) Text(needSub!, style: T.inter(12, 500, const Color(0xFFCFE7DC))),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
