import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../live/live_stream.dart';
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// The camera picture (with the strip already drawn on it by the phone).
class LivePreview extends StatelessWidget {
  /// Puts a Camera off button on the picture: viewers then see the score
  /// screen, which the club's relay sends to the same live.
  final VoidCallback? onCameraOff;
  const LivePreview({super.key, this.onCameraOff});
  @override
  Widget build(BuildContext context) {
    final live = LiveStream.instance;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: C.ink,
          child: Stack(fit: StackFit.expand, children: [
            if (live.textureId != null) Texture(textureId: live.textureId!),
            if (onCameraOff != null)
              PositionedDirectional(
                top: 6,
                end: 6,
                child: Material(
                  color: Colors.black.withValues(alpha: .55),
                  shape: const StadiumBorder(),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: onCameraOff,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.videocam_off_outlined, size: 18, color: Colors.white),
                        const SizedBox(width: 6),
                        Text(context.tr('phone_cam_off'), style: T.inter(13, 600, Colors.white)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// This phone's live with the camera off: the club's relay sends the score
/// screen to the same live, and Camera on brings the picture back.
class PhoneScoreBar extends StatelessWidget {
  final bool sending; // the relay says the score screen is on air
  final bool slow; // asked for a while ago and still not on air
  final bool busy; // the camera is coming on
  final bool compact; // phone sideways: one thin line
  final VoidCallback? onCameraOn; // null where this phone can't film
  final VoidCallback onStop;
  const PhoneScoreBar({
    super.key,
    required this.sending,
    required this.onStop,
    this.onCameraOn,
    this.slow = false,
    this.busy = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final title = context.tr(sending ? 'phone_score_on_air' : 'phone_score_starting');
    final sub = context.tr(slow && !sending ? 'phone_score_slow' : 'phone_score_sub');
    final subFg = slow && !sending ? const Color(0xFFFFC56B) : C.gold;
    final lead = sending
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: C.danger, borderRadius: BorderRadius.circular(10)),
            child: Text('● ${context.tr('on_air')}', style: T.inter(12, 700, Colors.white)),
          )
        : const SizedBox(
            width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white));
    return Material(
      color: C.g900,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: EdgeInsets.fromLTRB(compact ? 10 : 14, compact ? 2 : 8, 8, compact ? 2 : 8),
        child: Row(children: [
          lead,
          const SizedBox(width: 10),
          Expanded(
            child: compact
                ? Text('$title · $sub',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(13, 600, Colors.white))
                : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 600, Colors.white)),
                    Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: T.inter(12, 400, subFg)),
                  ]),
          ),
          const SizedBox(width: 8),
          if (onCameraOn != null)
            FilledButton.icon(
              key: const ValueKey('phone_camera_on'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: C.g900,
                minimumSize: Size(0, compact ? 34 : 40),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                textStyle: T.inter(13, 700, C.g900),
              ),
              onPressed: busy ? null : onCameraOn,
              icon: busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.videocam_outlined, size: 18),
              label: Text(context.tr('phone_cam_on')),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 6),
            child: Material(
              color: C.danger,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onStop,
                child: Tooltip(
                  message: context.tr('end_stream'),
                  child: const SizedBox(width: 40, height: 40, child: Icon(Icons.stop_rounded, size: 20, color: Colors.white)),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// ON AIR timer, connection, mute, switch camera and stop.
class LiveControls extends StatefulWidget {
  final bool dark; // on the green app bar (sideways layout)
  final VoidCallback onStop;
  /// The camera is coming back on: the phone waits for the club's relay to
  /// let go of the live (it was sending the score screen).
  final bool handing;
  const LiveControls({super.key, required this.onStop, this.dark = false, this.handing = false});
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
      case _ when widget.handing:
        badge = context.tr('phone_cam_on_wait');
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
            // Beside the three buttons (46 each) on a narrow column the
            // badge shrinks rather than pushing them off the edge.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(0.0, box.maxWidth - 3 * 46 - 8)),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: live.state == LiveState.live ? C.danger : C.warn,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(badge, style: T.inter(12, 700, Colors.white)),
                ),
              ),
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

/// Not streaming: the last few overs ball by ball, and what's needed.
class RecentOversPanel extends StatelessWidget {
  final Innings inn;
  final String? need; // "Need 35 off 14"
  final String? needSub;
  final String? footer;
  /// With a bounded height, list as many overs as fit (newest first)
  /// instead of three, so the space is used rather than left empty.
  final bool fill;
  const RecentOversPanel({super.key, required this.inn, this.need, this.needSub, this.footer, this.fill = false});

  @override
  Widget build(BuildContext context) {
    // Each over is one fixed-height row, so the count that fits is exact.
    final rowH = math.max(26.0, MediaQuery.textScalerOf(context).scale(13) * 1.3) + 6;
    final done = inn.overs.length;
    List<(int, List<Ball>)> latest(int max) {
      final overs = <(int, List<Ball>)>[];
      if (inn.thisOver.isNotEmpty) overs.add((done + 1, inn.thisOver));
      for (var i = done - 1; i >= 0 && overs.length < max; i--) {
        overs.add((i + 1, inn.overs[i]));
      }
      return overs;
    }

    Widget list(List<(int, List<Ball>)> overs) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (overs.isEmpty) Text('—', style: T.sub),
            for (final (n, balls) in overs)
              SizedBox(
                height: rowH,
                child: Row(
                  children: [
                    SizedBox(width: 48, child: Text(context.tr('ov_n', {'n': n}), style: T.inter(13, 600, C.ink))),
                    Expanded(child: OverBalls([for (final b in balls) b.label], size: 26, gap: 4)),
                    const SizedBox(width: 8),
                    Text('${balls.fold<int>(0, (s, b) => s + b.total)}', style: T.inter(13, 600, C.muted)),
                  ],
                ),
              ),
          ],
        );

    final card = AppCard(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: Text(context.tr('recent_overs').toUpperCase(), style: T.label)),
                  Text(context.tr('runs_col'), style: T.help),
                ],
              ),
              const SizedBox(height: 6),
              if (fill)
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) => list(latest(math.max(1, (box.maxHeight / rowH).floor()))),
                  ),
                )
              else
                list(latest(3)),
              if (footer != null) ...[
                const SizedBox(height: 4),
                Text(footer!, style: T.sub, maxLines: 2, overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (fill) Expanded(child: card) else card,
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
