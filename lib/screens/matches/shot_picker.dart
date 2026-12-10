import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../scoring/commentary.dart';
import '../../theme/tokens.dart';
import '../../widgets/charts.dart';
import 'package:provider/provider.dart';

/// Whether the scorer asks where each scoring shot went (for wagon wheels).
/// Off unless the scorer turns it on: it adds one tap per scoring shot.
class ShotDirections {
  static const _key = 'record_shot_direction';
  static Future<bool> load() async => (await SharedPreferences.getInstance()).getBool(_key) ?? false;
  static Future<void> save(bool on) async => (await SharedPreferences.getInstance()).setBool(_key, on);
}

/// Where a shot went: degrees clockwise from straight past the bowler (as
/// on the picture), how far in percent of the way to the rope (null for a
/// boundary), and the batter's hand as the scorer left it.
class ShotPick {
  final int dir;
  final int? dist;
  final bool leftHanded;
  const ShotPick(this.dir, this.dist, this.leftHanded);
}

/// Asks where a shot for [runs] went: one tap on the field, a drag to
/// fine-tune. Returns null when skipped.
Future<ShotPick?> pickShotDirection(
  BuildContext context,
  int runs, {
  List<Shot> earlier = const [],
  String batter = '',
  bool leftHanded = false,
}) =>
    showModalBottomSheet<ShotPick>(
      context: context,
      // Dragging on the field fine-tunes the shot, so the sheet itself
      // doesn't drag; Skip or a tap outside closes it.
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (_) => ShotPicker(runs: runs, earlier: earlier, batter: batter, leftHanded: leftHanded),
    );

class ShotPicker extends StatefulWidget {
  final int runs;
  final List<Shot> earlier; // this batter's shots so far, drawn faintly
  final String batter;
  final bool leftHanded;
  const ShotPicker({
    super.key,
    required this.runs,
    this.earlier = const [],
    this.batter = '',
    this.leftHanded = false,
  });

  @override
  State<ShotPicker> createState() => _ShotPickerState();
}

class _ShotPickerState extends State<ShotPicker> {
  int? dir, dist;
  late bool lefty = widget.leftHanded;
  Timer? _close;

  /// Degrees clockwise from straight up, and percent of the way to the rope,
  /// for a touch at [p] on a field of [size].
  static (int, int) at(Offset p, Size size) {
    final d = p - Offset(size.width / 2, size.height / 2);
    final deg = math.atan2(d.dx, -d.dy) * 180 / math.pi;
    final r = size.width / 2 * .97;
    return (((deg + 360) % 360).round() % 360, (d.distance / r * 100).round().clamp(4, 100));
  }

  bool get boundary => widget.runs >= 4;

  void _touch(Offset p, double w) {
    _close?.cancel();
    final (a, d) = at(p, Size(w, w));
    setState(() {
      dir = a;
      dist = d;
    });
  }

  // A moment to read the name, then the sheet closes by itself. Touching the
  // field again or the left-handed switch keeps it open.
  void _lifted() {
    _close?.cancel();
    _close = Timer(const Duration(milliseconds: 900), _done);
  }

  void _done() {
    _close?.cancel();
    if (!mounted || dir == null) return;
    Navigator.of(context).pop(ShotPick(dir!, boundary ? null : dist, lefty));
  }

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    final screen = MediaQuery.sizeOf(context);
    // As big as fits: the whole sheet stays within about 85% of the screen.
    final w = math.max(180.0, math.min(math.min(screen.width - 40, 360.0), screen.height * .85 - 260));
    final runs = widget.runs;
    final spot = dir == null ? null : fieldSpot(dir!, dist: boundary ? null : dist, runs: runs, leftHanded: lefty);
    final name = spot == null ? '' : spotName(spot, lang);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: Text(context.tr('shot_where', {'r': runs}), style: T.grotesk(18, 700, C.ink)),
            ),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('gfx_skip'))),
          ]),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.tr(boundary ? 'shot_help' : 'shot_help_fielded'), style: T.sub),
          ),
          const SizedBox(height: 10),
          Text('▲ ${context.tr('shot_straight')}', style: T.inter(12, 600, C.muted)),
          const SizedBox(height: 4),
          Semantics(
            label: context.tr('shot_field'),
            value: name,
            // Raw pointer events: the line follows the finger at once.
            child: Listener(
              onPointerDown: (e) => _touch(e.localPosition, w),
              onPointerMove: (e) => _touch(e.localPosition, w),
              onPointerUp: (_) => _lifted(),
              child: SizedBox(
                key: const ValueKey('shot_field'),
                width: w,
                height: w,
                child: CustomPaint(
                  painter: WagonPainter(
                    widget.earlier,
                    highlight: dir == null ? null : (dir!, runs, boundary ? null : dist),
                    labels: lang,
                    leftHanded: lefty,
                    faint: true,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 8, 8),
            decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(R.card)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(
                    spot == null ? context.tr('shot_tap_first') : _cap(name),
                    style: T.inter(15, 700, spot == null ? C.muted : C.g700),
                  ),
                  if (spot != null)
                    Text(
                      [
                        if (!boundary) context.tr(spot.deep ? 'shot_deep' : 'shot_inner'),
                        if (widget.batter.isNotEmpty)
                          context.tr(lefty ? 'shot_bats_left' : 'shot_bats_right', {'name': widget.batter}),
                      ].join(' · '),
                      style: T.inter(12, 500, C.muted),
                    ),
                ]),
              ),
              FilledButton(onPressed: dir == null ? null : _done, child: Text(context.tr('done'))),
            ]),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: Text(
                widget.earlier.isEmpty ? '' : context.tr('shot_earlier_faint'),
                style: T.inter(12, 500, C.muted),
              ),
            ),
            FilterChip(
              avatar: const Icon(Icons.swap_horiz, size: 18),
              label: Text(context.tr('shot_left_handed')),
              selected: lefty,
              showCheckmark: false,
              onSelected: (v) {
                _close?.cancel();
                setState(() => lefty = v);
              },
            ),
          ]),
        ]),
      ),
    );
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}
