import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../live/graphics.dart';
import '../../live/graphics_painter.dart';
import '../../live/sponsors.dart';
import '../../models/models.dart';
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'stream_graphics.dart';
import '../../widgets/touch.dart' show withTick;

/// The big stream panel over the keypad, while a camera streams the match.
///
/// - Nothing on: the cards as big tiles, one tap to show. Cards that can't
///   show yet are dimmed and say when they can.
/// - Up next (amber): a preview of the card the app suggests, the seconds
///   before it comes on, Show now and Skip, and other cards to pick instead.
/// - On stream (red): a preview of what viewers see, a ring counting down to
///   when it hides, Hide now, Keep on and Next.
/// - Camera down: the tiles wait, and the panel says why.
class StreamDock extends StatefulWidget {
  final GraphicsDirector director;
  final MatchRecord match;
  final int innings;

  /// The camera link's state, live too while the studio sends the live
  /// without a camera; null when this phone streams.
  final CameraStatus? camera;

  /// The height left for the panel under the score, so it never pushes
  /// the score off the screen: it picks the size that fits. Null: no limit.
  final double? room;

  const StreamDock({
    super.key,
    required this.director,
    required this.match,
    required this.innings,
    this.camera,
    this.room,
  });

  @override
  State<StreamDock> createState() => _StreamDockState();
}

// Panel colours, as in the approved drawings.
const _redBg = Color(0xFFFFF5F5), _redLine = Color(0xFFF3B8B8), _redSoft = Color(0xFFF3D0D0);
const _ambBg = Color(0xFFFFFBEF), _ambLine = Color(0xFFEBCB8B), _ambInk = Color(0xFF7A4800);
const _ambBar = Color(0xFFC99A0E), _ambSoft = Color(0xFFF1E2B5), _sugLine = Color(0xFFF6C453);
const _faint = Color(0xFF8A9691);

class _StreamDockState extends State<StreamDock> {
  GraphicKind? _why; // a dimmed tile the scorer tapped: say when it can show
  Timer? _whyTimer;

  GraphicsDirector get d => widget.director;
  MatchRecord get m => widget.match;
  int get n => widget.innings;
  Innings get inn => m.inningsAt(n);

  /// Very short screens start with the panel folded, so the score shows.
  bool _open(BuildContext context) => d.panelOpen ?? _level >= 0;

  // How much of the panel fits: 2 everything, 1 without the tile row under
  // a preview (one row of tiles when nothing is on), 0 folded to one line.
  // Wide screens put eight tiles in a row.
  int _level = 2;
  double _need = 0; // the panel's height at [_level], by the sums above
  bool _wide = false;
  bool get _full => _level >= 2;

  /// Picks [_level] from the room under the score.
  void _fit(BuildContext context, double width) {
    _wide = width >= 560;
    final room = widget.room;
    if (room == null) {
      _level = 2;
      return;
    }
    final ts = MediaQuery.textScalerOf(context).scale(1);
    const frame = 14.0 + 16; // outer padding, panel padding and border
    const head = 48.0;
    final tileRow = 60 + 30 * ts + 12 * ts; // icon, two lines of name, the "when" line
    final inner = width - 24 - 22;
    final pw = math.min(inner * .45, 260.0);
    final hint = 26 + 33 * ts;
    double preview(double extra) => math.max(pw * 9 / 16, 19.5 * ts + 2 + 32.2 * ts + extra);
    const buttons = 58.0;
    final pick = 16 + 14.3 * ts;
    final rows = _wide ? 1 : 2;
    final double full, part;
    if (d.showing != null) {
      final p = preview(54) + (d.seriesAt > 0 ? 13 : 0);
      part = frame + head + p + buttons;
      full = part + 10 + tileRow;
    } else if (d.suggested != null && !_paused) {
      part = frame + head + preview(16) + buttons;
      full = part + pick + tileRow;
    } else {
      // Same rule as the note under the tiles in _idle.
      final extra = (_paused ? d.suggested != null : _why != null) ? hint : 0;
      part = frame + head + tileRow + extra;
      full = frame + head + tileRow * rows + 8 * (rows - 1) + extra;
    }
    _level = room >= full ? 2 : room >= part ? 1 : -1;
    _need = _level == 2 ? full : part;
    // Opened by hand: at least the short panel, even if the page scrolls.
    if (d.panelOpen == true && _level < 1) _level = 1;
  }

  bool get _paused {
    final c = widget.camera;
    return c != null && c != CameraStatus.live;
  }

  @override
  void dispose() {
    _whyTimer?.cancel();
    super.dispose();
  }

  /// The tiles, in the order for this innings: seven cards and More.
  List<GraphicKind> get _tiles => n.isOdd
      ? const [
          GraphicKind.chase,
          GraphicKind.predictor,
          GraphicKind.batting,
          GraphicKind.bowling,
          GraphicKind.over,
          GraphicKind.partnership,
          GraphicKind.batter,
        ]
      : const [
          GraphicKind.batting,
          GraphicKind.bowling,
          GraphicKind.projected,
          GraphicKind.predictor,
          GraphicKind.over,
          GraphicKind.partnership,
          GraphicKind.batter,
        ];

  bool _can(GraphicKind k) => OverlayGraphic.available(k, m, n);

  /// The card after [k]: one waiting, or the next tile that can show.
  GraphicKind? _nextAfter(GraphicKind k) {
    for (final q in d.queue) {
      if (q != k && _can(q)) return q;
    }
    final all = [..._tiles, GraphicKind.wicket, GraphicKind.summary];
    final i = all.indexOf(k);
    for (var j = 1; j <= all.length; j++) {
      final c = all[(i + j) % all.length];
      if (c != k && _can(c)) return c;
    }
    return null;
  }

  /// Four tiles for a row under a preview: [first] at the front.
  List<GraphicKind> _four(GraphicKind first, {bool includeFirst = true}) {
    final rest = [
      for (final k in _tiles)
        if (k != first && _can(k)) k,
      for (final k in _tiles)
        if (k != first && !_can(k)) k,
    ];
    return [if (includeFirst) first, ...rest].take(_wide ? 8 : 4).toList();
  }

  void _tapLocked(GraphicKind k) {
    _whyTimer?.cancel();
    setState(() => _why = k);
    _whyTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _why = null);
    });
  }

  void _show(GraphicKind k) {
    if (!_can(k)) return _tapLocked(k);
    d.show(k, player: inn.striker);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) {
        if (d.paused != _paused) {
          final p = _paused;
          WidgetsBinding.instance.addPostFrameCallback((_) => d.setPaused(p));
        }
        _fit(context, MediaQuery.sizeOf(context).width);
        final Widget body;
        final room = widget.room;
        if (!_open(context) && room != null && room >= 60 + 90 * MediaQuery.textScalerOf(context).scale(1)) {
          // Folded with room above: the match at a glance fills it.
          return SizedBox(
            height: room,
            child: Column(children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: MatchGlance(match: m, innings: n),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 8), child: _folded(context)),
            ]),
          );
        } else if (!_open(context)) {
          body = _folded(context);
        } else if (room != null && room - _need >= 46 * MediaQuery.textScalerOf(context).scale(1)) {
          // The panel fits with room to spare: the match at a glance takes
          // the rest, so there is no empty gap above the panel.
          final panel = d.showing != null
              ? _onAir(context)
              : d.suggested != null && !_paused
                  ? _upNext(context)
                  : _idle(context);
          return SizedBox(
            height: room,
            child: Column(children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: MatchGlance(match: m, innings: n),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 8), child: panel),
            ]),
          );
        } else if (d.showing != null) {
          body = _onAir(context);
        } else if (d.suggested != null && !_paused) {
          body = _upNext(context);
        } else {
          body = _idle(context);
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: AnimatedSwitcher(duration: const Duration(milliseconds: 200), child: body),
        );
      },
    );
  }

  // ------------------------------------------------------------ panels

  Widget _panel({required Key key, required Color bg, required Color line, required List<Widget> children}) =>
      Container(
        key: key,
        padding: const EdgeInsets.fromLTRB(10, 2, 4, 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
      );

  Widget _head(String text, Color color, {IconData? icon, String? sub, Widget? end}) => SizedBox(
        height: 48, // the Auto and fold buttons are full thumb size
        child: Row(children: [
          if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 5)],
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: text.toUpperCase(), style: T.inter(11, 700, color).copyWith(letterSpacing: 1)),
                if (sub != null) TextSpan(text: '  ·  $sub', style: T.inter(11, 500, C.muted)),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (end != null) ...[const SizedBox(width: 8), end],
          const SizedBox(width: 2),
          _foldButton(context, open: true, color: color),
        ]),
      );

  Widget _foldButton(BuildContext context, {required bool open, required Color color}) => Semantics(
        button: true,
        label: context.tr(open ? 'gfx_fold' : 'gfx_unfold'),
        child: InkResponse(
          onTap: () => d.togglePanel(open),
          radius: 22,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(open ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_up, size: 22, color: color),
          ),
        ),
      );

  /// The panel folded to one line: what is on or next, its main button,
  /// and the arrow to open it again.
  Widget _folded(BuildContext context) {
    final on = d.showing, next = _paused ? null : d.suggested;
    final (Color bg, Color line, Color fg, IconData icon, String text, Widget? action) = on != null
        ? (
            _redBg,
            _redLine,
            C.danger,
            d.kept ? Icons.push_pin : Icons.circle,
            d.kept
                ? context.tr('gfx_fold_kept', {'card': graphicName(context, on)})
                : context.tr('gfx_fold_on', {'card': graphicName(context, on), 's': d.secondsLeft}),
            _pill(context.tr('gfx_hide_now'), d.hide, C.danger),
          )
        : next != null
            ? (
                _ambBg,
                _ambLine,
                _ambInk,
                Icons.schedule,
                d.suggestedAt == null
                    ? context.tr('gfx_fold_next_wait', {'card': graphicName(context, next)})
                    : context.tr('gfx_fold_next', {'card': graphicName(context, next), 's': d.secondsLeft}),
                _pill(context.tr('gfx_skip'), d.skip, _ambInk),
              )
            : (
                C.ground,
                C.line,
                C.muted,
                Icons.live_tv_outlined,
                context.tr(_paused ? 'gfx_fold_paused' : 'gfx_fold_idle'),
                null,
              );
    return Material(
      key: const ValueKey('folded'),
      color: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: line)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => d.togglePanel(false),
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(children: [
            Icon(icon, size: on != null && !d.kept ? 10 : 16, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(13.5, 600, C.ink)),
            ),
            ?action,
            _foldButton(context, open: false, color: fg),
          ]),
        ),
      ),
    );
  }

  // Looks 34 high; the tap area is a full 48.
  Widget _pill(String label, VoidCallback onTap, Color color) => Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            padding: const EdgeInsets.only(left: 6),
            alignment: Alignment.center,
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              decoration: ShapeDecoration(color: color, shape: const StadiumBorder()),
              child: Text(label, style: T.inter(12.5, 700, Colors.white)),
            ),
          ),
        ),
      );

  Widget _idle(BuildContext context) {
    final paused = _paused;
    final tiles = _tiles;
    final first = _wide ? tiles : _full ? tiles.take(4).toList() : tiles.take(3).toList();
    final second = _wide || !_full ? const <GraphicKind>[] : tiles.skip(4).toList();
    final waiting = d.suggested;
    final target = inn.rules.target;
    return _panel(
      key: const ValueKey('idle'),
      bg: C.ground,
      line: C.line,
      children: [
        _head(
          context.tr('gfx_stream_head'),
          C.muted,
          sub: paused
              ? context.tr('gfx_paused')
              : target != null
                  ? context.tr('gfx_chasing', {'n': target})
                  : context.tr('gfx_tap_to_show'),
          end: _autoButton(context),
        ),
        _row([
          for (final k in first) _tile(context, k, off: paused || !_can(k)),
          if (_wide || !_full) _moreTile(context, off: paused),
        ]),
        if (second.isNotEmpty) ...[
          const SizedBox(height: 8),
          _row([
            for (final k in second) _tile(context, k, off: paused || !_can(k)),
            _moreTile(context, off: paused),
          ]),
        ],
        // The bar at the top already says the camera is down and the head
        // says paused, so a note here only for a card that is waiting.
        if (paused && waiting != null)
          _hint(
            icon: Icons.wifi_tethering_error,
            bg: const Color(0xFFFFF4D6),
            fg: const Color(0xFF5A3B00),
            bold: context.tr(widget.camera == CameraStatus.waiting ? 'gfx_cam_waiting' : 'gfx_cam_down'),
            rest: context.tr('gfx_cam_down_waiting', {'card': graphicName(context, waiting)}),
          )
        else if (!paused && _why != null)
          _hint(
            icon: graphicIcon(_why!),
            bg: C.ink,
            fg: Colors.white,
            bold: context.tr('gfx_not_ready', {'card': graphicName(context, _why!)}),
            rest: context.tr('gfx_why_${_lock(_why!)}'),
          ),
      ],
    );
  }

  Widget _upNext(BuildContext context) {
    final k = d.suggested!;
    final (icon, head) = switch (d.why) {
      UpNextWhy.over => (Icons.timer_outlined, context.tr('gfx_why_over_done', {'n': inn.overs.length})),
      UpNextWhy.fiveOvers => (Icons.show_chart, context.tr('gfx_why_5', {'n': inn.overs.length})),
      UpNextWhy.wicket => (Icons.sports_cricket, context.tr('gfx_why_wicket')),
      UpNextWhy.milestone => (Icons.celebration_outlined, context.tr(_runsOf(d) >= 100 ? 'gfx_why_100' : 'gfx_why_50')),
      UpNextWhy.inningsBreak => (Icons.free_breakfast_outlined, context.tr('gfx_why_break')),
      UpNextWhy.matchEnd => (Icons.emoji_events_outlined, context.tr('gfx_why_end')),
      UpNextWhy.asked => (Icons.schedule, ''),
    };
    final counting = d.suggestedAt != null;
    final end = d.why == UpNextWhy.matchEnd;
    return _panel(
      key: const ValueKey('next'),
      bg: _ambBg,
      line: _ambLine,
      children: [
        _head(
          head.isEmpty ? context.tr('gfx_up_next_head') : '$head · ${context.tr('gfx_up_next_head')}',
          _ambInk,
          icon: icon,
          end: Text(
            counting ? context.tr('gfx_shows_in', {'s': d.secondsLeft}) : context.tr('gfx_waiting_you'),
            style: T.inter(12, 600, _ambInk),
          ),
        ),
        _preview(
          context,
          k,
          player: null,
          extra: Container(
            height: 6,
            margin: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(color: _ambSoft, borderRadius: BorderRadius.circular(3)),
            alignment: AlignmentDirectional.centerStart,
            child: FractionallySizedBox(
              widthFactor: counting ? 1 - d.progress : 0,
              child: Container(decoration: BoxDecoration(color: _ambBar, borderRadius: BorderRadius.circular(3))),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(children: [
          _btn(context.tr('gfx_show_now'), () => d.show(k), bg: C.g700, fg: Colors.white),
          const SizedBox(width: 8),
          _btn(context.tr('gfx_skip'), d.skip),
        ]),
        if (_full) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 0, 6),
            child: Text(context.tr(end ? 'gfx_then' : 'gfx_or_pick').toUpperCase(),
                style: T.inter(11, 700, C.muted).copyWith(letterSpacing: 1)),
          ),
          _row([
            for (final (i, t) in _four(k, includeFirst: false).indexed)
              _tile(context, t, off: !_can(t), state: i == 0 ? _TileState.suggested : _TileState.plain),
          ]),
        ],
      ],
    );
  }

  Widget _onAir(BuildContext context) {
    final k = d.showing!;
    final kept = d.kept;
    final at = d.seriesAt;
    final next = at > 0 && at < d.series.length ? d.series[at] : _nextAfter(k);
    final String head;
    final String right;
    if (kept) {
      head = context.tr('gfx_kept_head');
      right = context.tr('gfx_on_for', {'t': _clock(d.secondsOn)});
    } else if (at > 0) {
      head = context.tr('gfx_break_head');
      right = context.tr('gfx_card_of', {'i': at, 'n': d.series.length});
    } else {
      head = context.tr('gfx_on_head');
      right = context.tr('gfx_hides_in', {'s': d.secondsLeft});
    }
    final ring = kept
        ? Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(color: C.danger, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: const Icon(Icons.push_pin, size: 18, color: C.danger),
            ),
          )
        : SizedBox(
            width: 46,
            height: 46,
            child: CustomPaint(
              painter: _Ring(d.progress),
              child: Center(child: Text('${d.secondsLeft}s', style: T.grotesk(13, 700, C.ink))),
            ),
          );
    final note = kept
        ? context.tr('gfx_kept_note')
        : at > 0 && next != null
            ? context.tr('gfx_then_card', {'card': graphicName(context, next)})
            : context.tr(d.canKeep ? 'gfx_keep_note' : 'gfx_sponsor_note');
    return _panel(
      key: const ValueKey('on'),
      bg: _redBg,
      line: _redLine,
      children: [
        _head(head, C.danger,
            icon: kept ? Icons.push_pin : Icons.circle,
            end: Text(right, style: T.inter(12, 500, C.muted))),
        _preview(
          context,
          k,
          player: d.player,
          extra: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              ring,
              const SizedBox(width: 8),
              Expanded(
                child: Text(note,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: T.inter(11, 400, C.muted).copyWith(height: 1.35)),
              ),
            ]),
          ),
          steps: at > 0 ? (at, d.series.length) : null,
        ),
        const SizedBox(height: 10),
        Row(children: [
          _btn(context.tr(at > 0 ? 'gfx_stop' : 'gfx_hide_now'), d.hide, bg: C.danger, fg: Colors.white, icon: Icons.close),
          const SizedBox(width: 8),
          if (kept)
            _btn(context.tr('gfx_unpin'), d.unpin)
          // A sponsor's card goes after a few seconds: no keeping it on.
          else if (d.canKeep)
            _btn(context.tr('gfx_keep_on'), d.keep, icon: Icons.push_pin_outlined),
          if (next != null) ...[
            const SizedBox(width: 8),
            _btn(
                context.tr(at > 0 ? 'gfx_now_card' : 'gfx_next_card',
                    {'card': context.tr('gfx_${next.name}_short')}),
                () => _show(next)),
          ],
        ]),
        if (_full) ...[
          const SizedBox(height: 10),
          _row([
            for (final t in _four(k)) _tile(context, t, off: !_can(t), state: t == k ? _TileState.on : _TileState.plain),
          ]),
        ],
      ],
    );
  }

  // ------------------------------------------------------------ parts

  int _runsOf(GraphicsDirector d) {
    final id = d.suggested == GraphicKind.batter ? inn.log.lastOrNull?.striker : null;
    return id == null ? 0 : inn.batters[id]?.runs ?? 0;
  }

  static String _clock(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  Widget _autoButton(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => showAutoShowSheet(context, d),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.settings_outlined, size: 15, color: C.g700),
            const SizedBox(width: 4),
            Text(context.tr('gfx_auto'), style: T.inter(13, 600, C.g700)),
          ]),
        ),
      );

  Widget _row(List<Widget> tiles) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, t) in tiles.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: t),
        ],
        for (var i = tiles.length; i < (_wide ? 8 : 4); i++) ...[
          const SizedBox(width: 8),
          const Expanded(child: SizedBox()),
        ],
      ]);

  Widget _tile(BuildContext context, GraphicKind k, {bool off = false, _TileState state = _TileState.plain}) {
    final (bg, border, width) = switch (state) {
      _TileState.on => (_redBg, C.danger, 2.0),
      _TileState.suggested => (_ambBg, _sugLine, 2.0),
      _TileState.plain => (Colors.white, C.line, 1.0),
    };
    final lock = off && !_paused && !_can(k) ? context.tr('gfx_lock_${_lock(k)}') : null;
    return Semantics(
      button: true,
      enabled: !off,
      label: graphicName(context, k),
      child: Opacity(
        opacity: off ? .42 : 1,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12), side: BorderSide(color: border, width: width)),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _paused ? null : () => state == _TileState.on ? d.hide() : _show(k),
            child: _tileBody(
              context,
              Icon(graphicIcon(k), size: 20, color: C.ink),
              graphicTint(k),
              graphicName(context, k),
              lock,
            ),
          ),
        ),
      ),
    );
  }

  Widget _moreTile(BuildContext context, {bool off = false}) => Opacity(
        opacity: off ? .42 : 1,
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: C.line),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: off ? null : () => showMoreCards(context, d, m, n),
            child: _tileBody(context, const Icon(Icons.add, size: 20, color: C.ink), C.ground, context.tr('gfx_more'), null),
          ),
        ),
      );

  Widget _tileBody(BuildContext context, Widget icon, Color tint, String name, String? lock) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(10)),
            child: icon,
          ),
          const SizedBox(height: 5),
          WordSafeText(name, textAlign: TextAlign.center, style: T.inter(11.5, 600, C.ink).copyWith(height: 1.2)),
          if (lock != null)
            Text(lock,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.inter(10, 500, C.muted)),
        ]),
      );

  /// Why [k] can't show yet: 2nd, 1st, limited, ball, over or wkt.
  String _lock(GraphicKind k) {
    final limited = inn.rules.overs > 0 && !MatchRecord.isSuperOver(n);
    final chasing = inn.rules.target != null;
    return switch (k) {
      GraphicKind.chase || GraphicKind.predictor =>
        !limited ? 'limited' : !chasing ? '2nd' : 'done',
      GraphicKind.projected => !limited ? 'limited' : chasing ? '1st' : inn.isComplete ? 'done' : 'over',
      GraphicKind.over => 'over',
      GraphicKind.wicket => 'wkt',
      _ => 'ball',
    };
  }

  Widget _hint({required IconData icon, required Color bg, required Color fg, required String bold, required String rest}) =>
      Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: '$bold ', style: T.inter(12, 700, fg)),
                TextSpan(text: rest, style: T.inter(12, 400, fg)),
              ]),
              style: const TextStyle(height: 1.35),
            ),
          ),
        ]),
      );

  Widget _btn(String label, VoidCallback onTap, {Color bg = Colors.white, Color fg = C.ink, IconData? icon}) =>
      Expanded(
        child: Semantics(
          button: true,
          child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: bg == Colors.white ? const BorderSide(color: C.line) : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              alignment: Alignment.center,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 4)],
                  Text(label, maxLines: 1, style: T.inter(13, 600, fg)),
                ]),
              ),
            ),
          ),
        ),
        ),
      );

  /// The card as viewers see it, its name and what it shows now.
  Widget _preview(BuildContext context, GraphicKind k,
      {String? player, required Widget extra, (int, int)? steps}) {
    return LayoutBuilder(builder: (context, c) {
      final w = math.min(c.maxWidth * .45, 260.0);
      return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(width: w, child: GraphicPreview(kind: k, match: m, innings: n, player: player)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(graphicName(context, k), maxLines: 1, overflow: TextOverflow.ellipsis, style: T.grotesk(15, 600, C.ink)),
            const SizedBox(height: 2),
            Text(graphicDetail(context, k, m, n, player: player),
                maxLines: 2, overflow: TextOverflow.ellipsis, style: T.inter(11.5, 400, C.muted)),
            extra,
            if (steps != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  for (var i = 1; i <= steps.$2; i++)
                    Container(
                      width: 22,
                      height: 5,
                      margin: const EdgeInsetsDirectional.only(end: 6),
                      decoration: BoxDecoration(
                        color: i <= steps.$1 ? C.danger : _redSoft,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ]),
              ),
          ]),
        ),
      ]);
    });
  }
}

enum _TileState { plain, on, suggested }

/// The countdown ring: red for the time left.
class _Ring extends CustomPainter {
  final double left;
  _Ring(this.left);

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final ctr = size.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4;
    canvas.drawCircle(ctr, r - 2, p..color = _redSoft);
    canvas.drawArc(Rect.fromCircle(center: ctr, radius: r - 2), -math.pi / 2, 2 * math.pi * left, false,
        p..color = C.danger);
  }

  @override
  bool shouldRepaint(_Ring old) => old.left != left;
}

/// A small picture of a stream card, drawn the same way as on the stream,
/// over a dark field where the camera picture would be.
class GraphicPreview extends StatelessWidget {
  final GraphicKind kind;
  final MatchRecord match;
  final int innings;
  final String? player;
  const GraphicPreview({super.key, required this.kind, required this.match, required this.innings, this.player});

  @override
  Widget build(BuildContext context) {
    final g = OverlayGraphic.build(kind, match, innings, playerId: player ?? match.inningsAt(innings).striker);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF26302D)),
        ),
        clipBehavior: Clip.antiAlias,
        child: CustomPaint(painter: _PreviewPainter(g?.toJson())),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  final Map<String, dynamic>? g;
  _PreviewPainter(this.g);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF3E6B4F), Color(0xFF2B4F38), Color(0xFF1E3A28)],
        ).createShader(rect),
    );
    if (g == null) return;
    canvas.save();
    canvas.scale(size.width / 1280, size.height / 720);
    GraphicPainter(canvas).draw(g!);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => old.g.toString() != g.toString();
}

/// One line on what [k] shows right now, under its name.
String graphicDetail(BuildContext context, GraphicKind k, MatchRecord m, int n, {String? player}) {
  final inn = m.inningsAt(n);
  String nm(String id) => m.playerName(id);
  final team = m.team(m.battingSide(n));
  switch (k) {
    case GraphicKind.batting:
      return context.tr('gfx_d_batting', {'team': team, 's': '${inn.score}/${inn.wickets}'});
    case GraphicKind.bowling:
      return context.tr('gfx_d_bowling', {'n': inn.bowlers.values.where((b) => b.legalBalls > 0).length});
    case GraphicKind.over:
      if (inn.overs.isEmpty) break;
      final o = inn.overs.last;
      final runs = o.fold<int>(0, (a, b) => a + b.total);
      final w = o.where((b) => b.wicket?.countsAsWicket ?? false).length;
      final base = context.tr('gfx_d_over', {'n': inn.overs.length, 'r': runs});
      return w == 0 ? base : '$base · ${context.tr(w == 1 ? 'gfx_wkt' : 'gfx_wkts', {'n': w})}';
    case GraphicKind.projected:
      if (inn.legalBalls == 0) break;
      return context.tr('gfx_d_projected', {'n': OverlayGraphic.projectAt(inn, inn.runRate)});
    case GraphicKind.chase:
      if (inn.runsNeeded == null || inn.ballsLeft == null) break;
      return context.tr('gfx_d_chase', {'r': inn.runsNeeded!, 'b': inn.ballsLeft!});
    case GraphicKind.predictor:
      final p = OverlayGraphic.winChance(m, n);
      if (p == null) break;
      return context.tr('gfx_d_predictor', {'team': team, 'p': p});
    case GraphicKind.partnership:
      if (inn.partnerships.isEmpty) break;
      final p = inn.partnerships.last;
      return '${nm(p.a)} & ${nm(p.b)} · ${p.runs} (${p.balls})';
    case GraphicKind.batter:
      final id = player ?? inn.striker;
      final c = id == null ? null : inn.batters[id];
      if (c == null) break;
      return '${nm(c.id)} ${c.runs}${c.isOut ? '' : '*'} (${c.balls}) · '
          '${context.tr('gfx_fours_sixes', {'f': c.fours, 's': c.sixes})}';
    case GraphicKind.wicket:
      if (inn.fow.isEmpty) break;
      final c = inn.batters[inn.fow.last.player];
      if (c == null) break;
      return '${nm(c.id)} ${c.runs} (${c.balls}) · ${inn.fow.last.score}/${inn.fow.last.wicket}';
    case GraphicKind.summary:
      if (m.result.isNotEmpty) return m.result;
    case GraphicKind.sponsor:
      // Whose turn it is, and how many take turns.
      final s = Sponsors.instance.current;
      if (s == null) break;
      final n = Sponsors.instance.onStream.length;
      return n > 1 ? context.tr('gfx_d_sponsor', {'name': s.name, 'n': n}) : s.name;
  }
  return graphicSub(context, k, m);
}

// ------------------------------------------------------------------ auto sheet

Future<void> showAutoShowSheet(BuildContext context, GraphicsDirector d) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (_) => AutoShowSheet(director: d),
    );

/// When cards come on by themselves, in plain words, how long they stay and
/// whether to ask first.
class AutoShowSheet extends StatelessWidget {
  final GraphicsDirector director;
  const AutoShowSheet({super.key, required this.director});

  /// Each switch and the cards it turns on.
  static const rules = <(String, List<GraphicKind>, AutoRule)>[
    ('over', [GraphicKind.over], AutoRule.everyOver),
    ('5', [GraphicKind.projected, GraphicKind.chase], AutoRule.every5Overs),
    ('wicket', [GraphicKind.wicket], AutoRule.eachWicket),
    ('break', [GraphicKind.batting, GraphicKind.bowling], AutoRule.inningsBreak),
    ('50', [GraphicKind.batter], AutoRule.milestone),
    ('end', [GraphicKind.summary], AutoRule.matchEnd),
    ('sponsor', [GraphicKind.sponsor], AutoRule.every5Overs),
  ];

  @override
  Widget build(BuildContext context) {
    final d = director;
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(context.tr('gfx_auto_title'), style: T.grotesk(19, 600, C.ink)),
            const SizedBox(height: 4),
            // Each switch names the cards it brings on; nothing else to read.
            for (final (key, kinds, rule) in rules)
              // No sponsors in the money book: nothing to turn on.
              if (key != 'sponsor' || Sponsors.instance.all.isNotEmpty)
              _switch(
                context,
                context.tr('gfx_auto_$key'),
                context.tr('gfx_auto_${key}_sub'),
                kinds.every((k) => d.settings.auto[k] == rule),
                (v) {
                  for (final k in kinds) {
                    d.settings.auto[k] = v ? rule : AutoRule.manual;
                  }
                  d.saveSettings();
                },
              ),
            Container(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEEF2F0)))),
              child: Row(children: [
                Expanded(child: Text(context.tr('gfx_keep_for'), style: T.inter(14.5, 500, C.ink))),
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  style: const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: [for (final s in [10, 15, 30]) ButtonSegment(value: s, label: Text('${s}s'))],
                  selected: {d.settings.seconds},
                  onSelectionChanged: (v) {
                    d.settings.seconds = v.first;
                    d.saveSettings();
                  },
                ),
              ]),
            ),
            _switch(context, context.tr('gfx_ask_first'), null, d.settings.askFirst, (v) {
              d.settings.askFirst = v;
              d.saveSettings();
            }),
          ]),
        ),
      ),
    );
  }

  Widget _switch(BuildContext context, String title, String? sub, bool on, ValueChanged<bool> onChanged) => Container(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFEEF2F0)))),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(title, style: T.inter(14.5, 500, C.ink)),
          subtitle: sub == null ? null : Text(sub, style: T.inter(11.5, 400, C.muted)),
          value: on,
          onChanged: withTick(onChanged),
        ),
      );
}

// ------------------------------------------------------------------ more

Future<void> showMoreCards(BuildContext context, GraphicsDirector d, MatchRecord m, int n) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (_) => MoreCardsSheet(director: d, match: m, innings: n),
    );

/// Every card as a big tile with what it shows now, for the More tile.
class MoreCardsSheet extends StatelessWidget {
  final GraphicsDirector director;
  final MatchRecord match;
  final int innings;
  const MoreCardsSheet({super.key, required this.director, required this.match, required this.innings});

  @override
  Widget build(BuildContext context) {
    final d = director;
    final inn = match.inningsAt(innings);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(context.tr('gfx_all_cards'), style: T.grotesk(19, 600, C.ink))),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(context);
                  showAutoShowSheet(context, d);
                },
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: Text(context.tr('gfx_auto')),
              ),
            ]),
            Text(context.tr('gfx_all_cards_sub'), style: T.inter(12.5, 400, C.muted)),
            const SizedBox(height: 12),
            for (final k in graphicOrder(innings)) _card(context, k, inn),
          ]),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, GraphicKind k, Innings inn) {
    final d = director;
    final can = OverlayGraphic.available(k, match, innings);
    final on = d.showing == k;
    final rule = d.settings.auto[k] ?? AutoRule.manual;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Opacity(
        opacity: can ? 1 : .5,
        child: Material(
          color: on ? _redBg : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: on ? C.danger : C.line, width: on ? 2 : 1),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: !can
                ? null
                : () {
                    on ? d.hide() : d.show(k, player: inn.striker);
                    Navigator.pop(context);
                  },
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                SizedBox(width: 128, child: GraphicPreview(kind: k, match: match, innings: innings)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(color: graphicTint(k), borderRadius: BorderRadius.circular(6)),
                        child: Icon(graphicIcon(k), size: 14, color: C.ink),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(graphicName(context, k),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 600, C.ink)),
                      ),
                    ]),
                    const SizedBox(height: 3),
                    Text(
                      can ? graphicDetail(context, k, match, innings) : graphicSub(context, k, match),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: T.inter(11.5, 400, C.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      on
                          ? context.tr('gfx_on_head')
                          : rule == AutoRule.manual
                              ? context.tr('gfx_manual')
                              : '${context.tr('gfx_auto')} · ${context.tr('gfx_rule_${rule.name}')}',
                      style: T.inter(11, 600, on ? C.danger : rule == AutoRule.manual ? C.muted : C.g700),
                    ),
                  ]),
                ),
                Icon(on ? Icons.close : Icons.play_arrow_rounded, color: on ? C.danger : can ? C.g700 : _faint),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ glance

/// The match at a glance, for the room the folded panel leaves: one big
/// line on where the game stands, then the quick facts, then the chart, as
/// much as fits.
class MatchGlance extends StatelessWidget {
  final MatchRecord match;
  final int innings;
  const MatchGlance({super.key, required this.match, required this.innings});

  @override
  Widget build(BuildContext context) {
    final m = match, n = innings;
    final inn = m.inningsAt(n);
    final ts = MediaQuery.textScalerOf(context).scale(1);
    final target = inn.rules.target;
    final limited = inn.rules.overs > 0 && !MatchRecord.isSuperOver(n);
    final team = m.team(m.battingSide(n));
    final String big, sub;
    int? chance;
    if (inn.isComplete) {
      big = m.result.isNotEmpty ? m.result : context.tr('glance_done', {'team': team, 's': '${inn.score}/${inn.wickets}'});
      sub = context.tr('glance_rate', {'r': inn.runRate.toStringAsFixed(2)});
    } else if (target != null && inn.runsNeeded != null && inn.ballsLeft != null) {
      big = context.tr('glance_need', {'r': inn.runsNeeded!, 'b': inn.ballsLeft!});
      sub = '${context.tr('rrr')} ${inn.requiredRate?.toStringAsFixed(2) ?? '-'} · '
          '${context.tr('crr')} ${inn.runRate.toStringAsFixed(2)}';
      chance = OverlayGraphic.winChance(m, n);
    } else if (limited && inn.legalBalls > 0) {
      big = context.tr('glance_projected', {'n': OverlayGraphic.projectAt(inn, inn.runRate)});
      sub = '${context.tr('crr')} ${inn.runRate.toStringAsFixed(2)} · '
          '${context.tr('glance_plus2', {'n': OverlayGraphic.projectAt(inn, inn.runRate + 2)})}';
    } else {
      big = '$team ${inn.score}/${inn.wickets}';
      sub = context.tr('glance_rate', {'r': inn.runRate.toStringAsFixed(2)});
    }
    final head = Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [C.g900, C.g700]),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(context.tr('glance_title').toUpperCase(),
            style: T.inter(10.5, 700, C.tabInactive).copyWith(letterSpacing: 1)),
        const SizedBox(height: 2),
        Text(big, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.grotesk(22, 700, Colors.white)),
        Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(12.5, 500, C.tabInactive)),
        if (chance != null) ...[
          const SizedBox(height: 8),
          _chance(context, m.team(m.battingSide(n)), m.team(m.battingSide(n - 1)), chance),
        ],
      ]),
    );
    return LayoutBuilder(builder: (context, c) {
      final headH = (chance != null ? 104 : 78) * ts + 8;
      if (c.maxHeight < headH) {
        // Little room: one line, if even that fits.
        if (c.maxHeight < 38 * ts) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [C.g900, C.g700]),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(children: [
              Flexible(
                child: Text(big, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.grotesk(15, 700, Colors.white)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(chance == null ? sub : '$sub · ${m.team(m.battingSide(n))} $chance%',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(12, 500, C.tabInactive)),
              ),
            ]),
          ),
        );
      }
      final factsH = 154 * ts;
      final left = c.maxHeight - headH - 10;
      // Never scrolls: it only keeps a line the sums missed from overflowing.
      return SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          head,
          if (left >= factsH) ...[
            const SizedBox(height: 10),
            LiveInfoPanel(match: m, innings: n, showChart: false),
          ] else if (left >= 60 * ts) ...[
            // Room for one row: the last five overs and dot balls.
            const SizedBox(height: 10),
            LiveInfoPanel(match: m, innings: n, moreOnly: true),
          ],
          if (left - factsH - 10 >= 70 + 64 * ts) ...[
            const SizedBox(height: 10),
            LiveInfoPanel(
                match: m, innings: n, chartOnly: true, chartHeight: math.min(left - factsH - 10 - 64 * ts, 260)),
          ],
        ]),
      );
    });
  }

  Widget _chance(BuildContext context, String bat, String bowl, int p) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Row(children: [
              Expanded(flex: math.max(p, 1), child: Container(height: 8, color: C.gold)),
              Expanded(flex: math.max(100 - p, 1), child: Container(height: 8, color: Colors.white24)),
            ]),
          ),
          const SizedBox(height: 4),
          // Long team names shorten, the percentages always show.
          Row(children: [
            Text('$p% ', style: T.inter(12, 700, Colors.white)),
            Flexible(
              child: Text(bat, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(12, 700, Colors.white)),
            ),
            const SizedBox(width: 12),
            const Spacer(),
            Flexible(
              child: Text(bowl,
                  maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: T.inter(12, 500, C.tabInactive)),
            ),
            Text(' ${100 - p}%', style: T.inter(12, 500, C.tabInactive)),
          ]),
        ],
      );
}
