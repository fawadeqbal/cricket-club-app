import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/charts.dart';

/// Whether the scorer asks where each scoring shot went (for wagon wheels).
/// Off unless the scorer turns it on: it adds one tap per scoring shot.
class ShotDirections {
  static const _key = 'record_shot_direction';
  static Future<bool> load() async => (await SharedPreferences.getInstance()).getBool(_key) ?? false;
  static Future<void> save(bool on) async => (await SharedPreferences.getInstance()).setBool(_key, on);
}

/// Asks where a shot for [runs] went: one tap on the field. Returns degrees
/// clockwise from straight past the bowler, or null when skipped.
Future<int?> pickShotDirection(BuildContext context, int runs, {List<(int, int)> earlier = const []}) =>
    showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => ShotPicker(runs: runs, earlier: earlier),
    );

class ShotPicker extends StatefulWidget {
  final int runs;
  final List<(int, int)> earlier; // this batter's shots so far, drawn faintly
  const ShotPicker({super.key, required this.runs, this.earlier = const []});

  @override
  State<ShotPicker> createState() => _ShotPickerState();
}

class _ShotPickerState extends State<ShotPicker> {
  int? picked;

  /// Degrees clockwise from straight up for a tap at [p] in a box of [size].
  static int angleAt(Offset p, Size size) {
    final d = p - Offset(size.width / 2, size.height / 2);
    final deg = math.atan2(d.dx, -d.dy) * 180 / math.pi;
    return ((deg + 360) % 360).round() % 360;
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    // As big as fits: the whole sheet stays within about 80% of the screen.
    final w = math.max(160.0, math.min(math.min(screen.width - 48, 340.0), screen.height * .8 - 190));
    final runs = widget.runs;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: Text(context.tr('shot_where', {'r': runs}), style: T.grotesk(18, 700, C.ink)),
            ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('gfx_skip'))),
          ]),
          Text(context.tr('shot_help'), style: T.sub),
          const SizedBox(height: 12),
          Text(context.tr('shot_straight'), style: T.inter(12, 600, C.muted)),
          const SizedBox(height: 4),
          Semantics(
            label: context.tr('shot_field'),
            child: GestureDetector(
              onTapDown: (e) {
                final a = angleAt(e.localPosition, Size(w, w));
                setState(() => picked = a);
                // A short moment to see the line, then score the ball.
                final nav = Navigator.of(context);
                Future.delayed(const Duration(milliseconds: 180), () {
                  if (mounted) nav.pop(a);
                });
              },
              child: SizedBox(
                width: w,
                height: w,
                child: CustomPaint(
                  painter: WagonPainter([for (final s in widget.earlier) (s.$1, s.$2)], highlight: picked),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(context.tr('shot_behind'), style: T.inter(12, 600, C.muted)),
        ]),
      ),
    );
  }
}
