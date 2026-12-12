import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/strings.dart';
import '../../live/graphics.dart';
import '../../live/sponsors.dart';
import '../../models/models.dart';
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../widgets/charts.dart';
import '../../widgets/ds.dart';
import '../../widgets/touch.dart' show withTick;

// ------------------------------------------------------------------ settings

/// When graphics come on by themselves.
enum AutoRule { manual, inningsBreak, everyOver, every5Overs, eachWicket, milestone, matchEnd }

/// Why a card is up next, for the panel's heading.
enum UpNextWhy { asked, over, fiveOvers, wicket, milestone, inningsBreak, matchEnd }

/// The scorer's choices for stream graphics, kept on the phone.
class GraphicsSettings {
  int seconds;
  bool askFirst;
  final Map<GraphicKind, AutoRule> auto;
  GraphicsSettings({this.seconds = 15, this.askFirst = false, Map<GraphicKind, AutoRule>? auto})
      : auto = auto ?? Map.of(defaults);

  /// The rule each graphic can have, and the one it starts with.
  static const defaults = {
    GraphicKind.batting: AutoRule.inningsBreak,
    GraphicKind.bowling: AutoRule.inningsBreak,
    GraphicKind.projected: AutoRule.every5Overs,
    GraphicKind.chase: AutoRule.every5Overs,
    GraphicKind.predictor: AutoRule.manual,
    GraphicKind.over: AutoRule.everyOver,
    GraphicKind.partnership: AutoRule.manual,
    GraphicKind.batter: AutoRule.milestone,
    GraphicKind.wicket: AutoRule.eachWicket,
    GraphicKind.summary: AutoRule.matchEnd,
    GraphicKind.sponsor: AutoRule.every5Overs,
  };

  /// The automatic rule [kind] can switch to (manual is the other choice).
  static AutoRule? autoFor(GraphicKind kind) => switch (kind) {
        GraphicKind.batting || GraphicKind.bowling => AutoRule.inningsBreak,
        GraphicKind.projected || GraphicKind.chase || GraphicKind.predictor => AutoRule.every5Overs,
        GraphicKind.over => AutoRule.everyOver,
        GraphicKind.batter => AutoRule.milestone,
        GraphicKind.wicket => AutoRule.eachWicket,
        GraphicKind.summary => AutoRule.matchEnd,
        GraphicKind.sponsor => AutoRule.every5Overs,
        GraphicKind.partnership => null,
      };

  static const _key = 'stream_graphics_v1';

  static Future<GraphicsSettings> load() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getStringList(_key);
    final s = GraphicsSettings();
    if (raw == null) return s;
    for (final e in raw) {
      final kv = e.split('=');
      if (kv.length != 2) continue;
      if (kv[0] == 'seconds') {
        s.seconds = int.tryParse(kv[1]) ?? 15;
      } else if (kv[0] == 'ask') {
        s.askFirst = kv[1] == '1';
      } else {
        final k = GraphicKind.values.where((g) => g.name == kv[0]).firstOrNull;
        final r = AutoRule.values.where((a) => a.name == kv[1]).firstOrNull;
        if (k != null && r != null) s.auto[k] = r;
      }
    }
    return s;
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, [
      'seconds=$seconds',
      'ask=${askFirst ? 1 : 0}',
      for (final e in auto.entries) '${e.key.name}=${e.value.name}',
    ]);
  }
}

// ------------------------------------------------------------------ director

/// What is on the stream, what is coming up and for how long. The scoring
/// screen asks it for the graphic to send, and tells it after each change
/// of the score so it can suggest the automatic ones.
class GraphicsDirector extends ChangeNotifier {
  final VoidCallback onAir; // the graphic on the stream changed
  GraphicsDirector({required this.onAir});

  GraphicsSettings settings = GraphicsSettings();
  bool _loaded = false;

  GraphicKind? showing;
  String? player; // whose batter card is on or up next
  DateTime? until; // null while kept on
  GraphicKind? suggested;
  String? _suggestedPlayer;
  final Map<GraphicKind, String> _queuedPlayer = {};
  DateTime? suggestedAt; // when it comes on by itself; null to wait for a tap
  DateTime? shownAt; // when the card on air came on
  UpNextWhy why = UpNextWhy.asked; // why [suggested] is up next
  final Map<GraphicKind, UpNextWhy> _queuedWhy = {};
  /// The innings-break cards, shown one after the other ("1 of 2").
  List<GraphicKind> series = const [];
  /// The camera is down: nothing comes on by itself until it is back.
  bool paused = false;
  final List<GraphicKind> _queue = [];
  Timer? _tick;

  static const suggestDelay = Duration(seconds: 3);

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final loaded = await GraphicsSettings.load();
    if (_disposed) return;
    settings = loaded;
    notifyListeners();
  }

  bool _disposed = false;

  void saveSettings() {
    settings.save();
    notifyListeners();
  }

  bool get kept => showing != null && until == null;

  /// Whether the big stream panel is open, or folded to one line.
  /// Null until the scorer chooses: open, except on very short screens.
  bool? panelOpen;
  void togglePanel(bool openNow) {
    panelOpen = !openNow;
    notifyListeners();
  }

  /// The cards still waiting after the one up next or on air.
  List<GraphicKind> get queue => List.unmodifiable(_queue);

  /// Where [showing] is in the innings-break [series], from 1, or 0.
  int get seriesAt => showing == null ? 0 : series.indexOf(showing!) + 1;

  /// Stops or restarts the automatic cards while the camera is down. A card
  /// on air stays; a card up next waits for the camera and then counts again.
  void setPaused(bool v) {
    if (paused == v) return;
    paused = v;
    if (suggested != null) suggestedAt = v || settings.askFirst ? null : DateTime.now().add(suggestDelay);
    _run();
  }

  /// Seconds the card has been on air, for a kept card.
  int get secondsOn => shownAt == null ? 0 : DateTime.now().difference(shownAt!).inSeconds;

  /// How long the card on air stays: the scorer's choice, and never more
  /// than [Sponsors.cardSeconds] for a sponsor (Facebook's rule).
  int get _length => showing == GraphicKind.sponsor
      ? math.min(settings.seconds, Sponsors.cardSeconds)
      : settings.seconds;

  /// A sponsor's card can't be kept on: it would become a banner.
  bool get canKeep => showing != GraphicKind.sponsor;

  /// Lets a kept card go after the usual time.
  void unpin() {
    if (showing == null || until != null) return;
    until = DateTime.now().add(Duration(seconds: _length));
    _run();
  }

  /// Seconds left on air, or before a suggestion comes on.
  int get secondsLeft {
    final t = showing != null ? until : suggestedAt;
    if (t == null) return 0;
    return math.max(0, (t.difference(DateTime.now()).inMilliseconds / 1000).ceil());
  }

  /// 1 when it just came on, 0 when it goes.
  double get progress {
    final now = DateTime.now();
    if (showing != null && until != null) {
      return (until!.difference(now).inMilliseconds / (_length * 1000)).clamp(0.0, 1.0);
    }
    if (suggested != null && suggestedAt != null) {
      return (suggestedAt!.difference(now).inMilliseconds / suggestDelay.inMilliseconds).clamp(0.0, 1.0);
    }
    return 0;
  }

  /// Puts [k] on now. [player] pins a batter card to one batter.
  void show(GraphicKind k, {String? player}) {
    _queue.remove(k);
    var who = player ?? _queuedPlayer.remove(k);
    if (suggested == k) {
      who ??= _suggestedPlayer;
      suggested = null;
      suggestedAt = null;
      _suggestedPlayer = null;
    }
    this.player = who;
    if (!series.contains(k)) series = const [];
    if (showing == GraphicKind.sponsor && k != GraphicKind.sponsor) Sponsors.instance.advance();
    showing = k;
    shownAt = DateTime.now();
    until = DateTime.now().add(Duration(seconds: _length));
    _run();
    onAir();
  }

  void keep() {
    if (showing == null || !canKeep) return;
    until = null;
    _run();
  }

  void hide() {
    if (showing == null) return;
    // The next sponsor's turn next time.
    if (showing == GraphicKind.sponsor) Sponsors.instance.advance();
    showing = null;
    player = null;
    until = null;
    shownAt = null;
    onAir();
    _next();
  }

  void skip() {
    suggested = null;
    suggestedAt = null;
    _suggestedPlayer = null;
    _next();
  }

  /// Suggests the graphics the scorer's rules call for after the score
  /// changed to innings [n] of [m].
  void afterChange(MatchRecord m, int n) {
    final inn = m.inningsAt(n);
    final last = inn.log.isEmpty ? null : inn.log.last;
    final wants = <GraphicKind>[];
    final whys = <GraphicKind, UpNextWhy>{};
    bool on(GraphicKind k, AutoRule r) => settings.auto[k] == r && OverlayGraphic.available(k, m, n);
    if (n == 0 && inn.isComplete) {
      for (final k in [GraphicKind.batting, GraphicKind.bowling]) {
        if (on(k, AutoRule.inningsBreak)) wants.add(k);
      }
      for (final k in wants) {
        whys[k] = UpNextWhy.inningsBreak;
      }
      if (wants.length > 1) series = List.of(wants);
    } else if (n.isOdd && inn.isComplete) {
      if (on(GraphicKind.summary, AutoRule.matchEnd)) {
        wants.add(GraphicKind.summary);
        whys[GraphicKind.summary] = UpNextWhy.matchEnd;
      }
    } else if (last != null && last.endOfOver && !inn.isComplete) {
      final overs = inn.legalBalls ~/ inn.rules.ballsPerOver;
      for (final k in [GraphicKind.projected, GraphicKind.chase, GraphicKind.predictor, GraphicKind.sponsor]) {
        if (overs % 5 == 0 && on(k, AutoRule.every5Overs)) {
          wants.add(k);
          whys[k] = UpNextWhy.fiveOvers;
        }
      }
      if (on(GraphicKind.over, AutoRule.everyOver) && wants.isEmpty) {
        wants.add(GraphicKind.over);
        whys[GraphicKind.over] = UpNextWhy.over;
      }
    }
    // A wicket: the batter who is out. A fifty or hundred: that batter.
    String? who;
    if (last != null && !inn.isComplete) {
      final out = last.ball.wicket;
      if (out != null && out.countsAsWicket && on(GraphicKind.wicket, AutoRule.eachWicket)) {
        wants.insert(0, GraphicKind.wicket);
        whys[GraphicKind.wicket] = UpNextWhy.wicket;
      } else if (settings.auto[GraphicKind.batter] == AutoRule.milestone) {
        final c = inn.batters[last.striker];
        final off = last.ball.offBat; // a fifty can come off a no ball too
        if (c != null && off > 0 && [50, 100].any((t) => c.runs >= t && c.runs - off < t)) {
          wants.insert(0, GraphicKind.batter);
          whys[GraphicKind.batter] = UpNextWhy.milestone;
          who = c.id;
        }
      }
    }
    for (final k in wants) {
      if (k != showing && k != suggested && !_queue.contains(k)) {
        _queue.add(k);
        _queuedWhy[k] = whys[k] ?? UpNextWhy.asked;
        if (k == GraphicKind.batter && who != null) _queuedPlayer[k] = who;
      }
    }
    if (showing == null && suggested == null) _next();
    notifyListeners();
  }

  /// Puts [k] up next, as if a rule had called for it.
  void suggest(GraphicKind k) {
    if (k == showing || k == suggested || _queue.contains(k)) return;
    _queue.add(k);
    if (showing == null && suggested == null) _next();
    notifyListeners();
  }

  /// Takes back anything waiting, after an undo.
  void clearQueue() {
    _queue.clear();
    _queuedPlayer.clear();
    _queuedWhy.clear();
    series = const [];
    _suggestedPlayer = null;
    suggested = null;
    suggestedAt = null;
    notifyListeners();
  }

  void _next() {
    if (_queue.isEmpty || showing != null) {
      _run();
      return;
    }
    suggested = _queue.removeAt(0);
    _suggestedPlayer = _queuedPlayer.remove(suggested);
    why = _queuedWhy.remove(suggested) ?? UpNextWhy.asked;
    suggestedAt = settings.askFirst || paused ? null : DateTime.now().add(suggestDelay);
    _run();
  }

  /// Ticks while something counts down, so the bar moves.
  void _run() {
    final counting = (showing != null && until != null) || (suggested != null && suggestedAt != null);
    if (!counting) {
      _tick?.cancel();
      _tick = null;
      notifyListeners();
      return;
    }
    _tick ??= Timer.periodic(const Duration(milliseconds: 250), (_) => _onTick());
    notifyListeners();
  }

  void _onTick() {
    final now = DateTime.now();
    if (showing != null && until != null && !now.isBefore(until!)) {
      hide();
      return;
    }
    if (showing == null && suggested != null && suggestedAt != null && !now.isBefore(suggestedAt!)) {
      show(suggested!);
      return;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    super.dispose();
  }
}

// ------------------------------------------------------------------ labels

String graphicName(BuildContext context, GraphicKind k) => context.tr('gfx_${k.name}');
String graphicSub(BuildContext context, GraphicKind k, MatchRecord m) =>
    context.tr('gfx_${k.name}_sub', {'n': m.overs});

IconData graphicIcon(GraphicKind k) => switch (k) {
      GraphicKind.batting => Icons.sports_cricket,
      GraphicKind.bowling => Icons.sports_baseball_outlined,
      GraphicKind.over => Icons.timer_outlined,
      GraphicKind.projected => Icons.show_chart,
      GraphicKind.chase => Icons.flag_outlined,
      GraphicKind.predictor => Icons.balance,
      GraphicKind.partnership => Icons.handshake_outlined,
      GraphicKind.batter => Icons.person_outline,
      GraphicKind.wicket => Icons.close,
      GraphicKind.summary => Icons.emoji_events_outlined,
      GraphicKind.sponsor => Icons.campaign_outlined,
    };

Color graphicTint(GraphicKind k) => switch (k) {
      GraphicKind.batting => const Color(0xFFDCEFE6),
      GraphicKind.bowling => const Color(0xFFFDE2E1),
      GraphicKind.predictor || GraphicKind.chase || GraphicKind.batter => const Color(0xFFDDE7FA),
      GraphicKind.wicket => const Color(0xFFFDE2E1),
      GraphicKind.partnership => const Color(0xFFEDE4FA),
      _ => const Color(0xFFFFF1D6),
    };

/// The graphics in the order the scorer sees them for innings [n].
List<GraphicKind> graphicOrder(int n) => n.isOdd
    ? const [
        GraphicKind.chase,
        GraphicKind.predictor,
        GraphicKind.batting,
        GraphicKind.bowling,
        GraphicKind.partnership,
        GraphicKind.batter,
        GraphicKind.wicket,
        GraphicKind.over,
        GraphicKind.summary,
        GraphicKind.projected,
      ]
    : const [
        GraphicKind.batting,
        GraphicKind.bowling,
        GraphicKind.projected,
        GraphicKind.partnership,
        GraphicKind.batter,
        GraphicKind.wicket,
        GraphicKind.over,
        GraphicKind.summary,
        GraphicKind.chase,
        GraphicKind.predictor,
      ];

/// The batter a card would be about now: the striker.
String? _striker(MatchRecord m, int n) => m.inningsAt(n).striker;

// ------------------------------------------------------------------ rail

/// One slim row above the keypad: quick graphics, or what is on air with
/// Keep and Hide, or what comes up next with Skip and Show. The menu
/// button opens every graphic and the automatic rules.
class StreamRail extends StatelessWidget {
  final GraphicsDirector director;
  final MatchRecord match;
  final int innings;
  const StreamRail({super.key, required this.director, required this.match, required this.innings});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: director,
      builder: (context, _) {
        final d = director;
        Widget body;
        if (d.showing != null) {
          body = _bar(
            context,
            color: C.danger,
            key: const ValueKey('on'),
            lead: const Icon(Icons.circle, size: 10, color: Colors.white),
            title: _name(context, d.showing!),
            count: d.kept ? null : '${d.secondsLeft}s',
            sub: context.tr('gfx_on_stream'),
            actions: [
              if (!d.kept && d.canKeep) _pill(context, context.tr('gfx_keep'), d.keep, icon: Icons.push_pin_outlined),
              _pill(context, context.tr('gfx_hide'), d.hide, solid: true),
            ],
          );
        } else if (d.suggested != null) {
          body = _bar(
            context,
            color: C.warn,
            key: const ValueKey('next'),
            lead: const Icon(Icons.timer_outlined, size: 16, color: Colors.white),
            title: _name(context, d.suggested!),
            count: d.suggestedAt == null ? null : '${d.secondsLeft}s',
            sub: context.tr('gfx_up_next'),
            actions: [
              _pill(context, context.tr('gfx_skip'), d.skip),
              _pill(context, context.tr('gfx_show'), () => d.show(d.suggested!), solid: true),
            ],
          );
        } else {
          final kinds = [
            for (final k in graphicOrder(innings))
              if (OverlayGraphic.available(k, match, innings)) k
          ];
          body = Row(key: const ValueKey('idle'), children: [
            const SizedBox(width: 4),
            const Icon(Icons.circle, size: 8, color: C.danger),
            const SizedBox(width: 6),
            Text(context.tr('gfx_stream').toUpperCase(), style: T.inter(11, 700, C.muted).copyWith(letterSpacing: .8)),
            const SizedBox(width: 8),
            Expanded(
              child: kinds.isEmpty
                  ? Text(context.tr('gfx_none_yet'), style: T.help, maxLines: 1, overflow: TextOverflow.ellipsis)
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: [
                        for (final k in kinds.take(4)) ...[
                          _chip(context, k, () => d.show(k, player: _striker(match, innings))),
                          const SizedBox(width: 6),
                        ],
                      ]),
                    ),
            ),
          ]);
        }
        return Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: Row(children: [
            Expanded(
              child: AnimatedSwitcher(duration: const Duration(milliseconds: 200), child: body),
            ),
            const SizedBox(width: 8),
            Semantics(
              button: true,
              label: context.tr('gfx_all'),
              child: InkResponse(
                onTap: () => showGraphicsSheet(context, director, match, innings),
                radius: 24,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.line)),
                  child: const Icon(Icons.menu, size: 20, color: C.ink),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }

  // Short names on small phones, so the countdown and buttons fit.
  String _name(BuildContext context, GraphicKind k) => MediaQuery.sizeOf(context).width < 400
      ? context.tr('gfx_${k.name}_short')
      : graphicName(context, k);

  Widget _chip(BuildContext context, GraphicKind k, VoidCallback onTap) => Material(
        color: Colors.white,
        shape: const StadiumBorder(side: BorderSide(color: C.line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.fromLTRB(6, 0, 12, 0),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(color: graphicTint(k), borderRadius: BorderRadius.circular(8)),
                child: Icon(graphicIcon(k), size: 16, color: C.ink),
              ),
              const SizedBox(width: 6),
              Text(context.tr('gfx_${k.name}_short'), style: T.inter(14, 600, C.ink)),
            ]),
          ),
        ),
      );

  Widget _bar(BuildContext context,
      {required Color color,
      required Key key,
      required Widget lead,
      required String title,
      String? count,
      required String sub,
      required List<Widget> actions}) {
    return ClipRRect(
      key: key,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 44,
        color: color,
        child: Stack(children: [
          Positioned.fill(
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              child: FractionallySizedBox(
                widthFactor: director.progress,
                child: Container(height: 3, color: Colors.white.withValues(alpha: .55)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
            child: Row(children: [
              lead,
              const SizedBox(width: 8),
              Flexible(
                child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 700, Colors.white)),
              ),
              // The countdown always shows; the "on stream" words only with room.
              if (count != null) Text(' · $count', style: T.inter(14, 700, Colors.white)),
              if (MediaQuery.sizeOf(context).width >= 400)
                Flexible(
                  child: Text('  $sub',
                      maxLines: 1, overflow: TextOverflow.clip, style: T.inter(12, 500, Colors.white70)),
                ),
              const SizedBox(width: 6),
              ...actions,
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _pill(BuildContext context, String label, VoidCallback onTap, {bool solid = false, IconData? icon}) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Material(
          color: solid ? Colors.white : Colors.white.withValues(alpha: .18),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 36, minWidth: 48),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.center,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[Icon(icon, size: 14, color: Colors.white), const SizedBox(width: 4)],
                Text(label, style: T.inter(13, 700, solid ? C.ink : Colors.white)),
              ]),
            ),
          ),
        ),
      );
}

// ------------------------------------------------------------------ sheet

Future<void> showGraphicsSheet(BuildContext context, GraphicsDirector d, MatchRecord m, int n) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (_) => GraphicsSheet(director: d, match: m, innings: n),
    );

/// Every graphic with Show, its automatic rule, how long cards stay and
/// whether to ask before automatic ones come on.
class GraphicsSheet extends StatelessWidget {
  final GraphicsDirector director;
  final MatchRecord match;
  final int innings;
  const GraphicsSheet({super.key, required this.director, required this.match, required this.innings});

  @override
  Widget build(BuildContext context) {
    final d = director;
    return ListenableBuilder(
      listenable: d,
      builder: (context, _) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .8,
        maxChildSize: .95,
        builder: (context, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Row(children: [
              Expanded(child: Text(context.tr('gfx_title'), style: T.grotesk(20, 700, C.ink))),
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
            const SizedBox(height: 4),
            Text(context.tr('gfx_help'), style: T.sub),
            const SizedBox(height: 8),
            for (final k in graphicOrder(innings)) _row(context, k),
            const Divider(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('gfx_ask_first'), style: T.title),
              subtitle: Text(context.tr('gfx_ask_first_sub'), style: T.sub),
              value: d.settings.askFirst,
              onChanged: withTick((v) {
                d.settings.askFirst = v;
                d.saveSettings();
              }),
            ),
            const SizedBox(height: 4),
            Text(context.tr('gfx_where'), style: T.help),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, GraphicKind k) {
    final d = director;
    final can = OverlayGraphic.available(k, match, innings);
    final rule = d.settings.auto[k] ?? AutoRule.manual;
    final autoRule = GraphicsSettings.autoFor(k);
    final on = d.showing == k;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFEEF2F0)))),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: graphicTint(k), borderRadius: BorderRadius.circular(10)),
          child: Icon(graphicIcon(k), size: 22, color: C.ink),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(graphicName(context, k), style: T.title),
            Text(graphicSub(context, k, match), style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (autoRule != null) ...[
              const SizedBox(height: 4),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () {
                  d.settings.auto[k] = rule == AutoRule.manual ? autoRule : AutoRule.manual;
                  d.saveSettings();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: rule == AutoRule.manual ? C.ground : C.g50, borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    rule == AutoRule.manual
                        ? context.tr('gfx_manual')
                        : '${context.tr('gfx_auto')} · ${context.tr('gfx_rule_${rule.name}')}',
                    style: T.inter(12, 600, rule == AutoRule.manual ? C.muted : C.g700),
                  ),
                ),
              ),
            ],
          ]),
        ),
        const SizedBox(width: 8),
        on
            ? OutlinedButton(onPressed: d.hide, child: Text(context.tr('gfx_hide')))
            : FilledButton(
                onPressed: can
                    ? () {
                        d.show(k, player: _striker(match, innings));
                        Navigator.pop(context);
                      }
                    : null,
                child: Text(can ? context.tr('gfx_show') : context.tr('gfx_later')),
              ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ live info

/// Fills the space between the score and the keypad with the game so far:
/// the last overs, a small chart and quick facts. The chart is left out
/// when the screen is short.
class LiveInfoPanel extends StatefulWidget {
  final MatchRecord match;
  final int innings;
  final bool showChart;
  /// Only the chart card, its plot [chartHeight] tall: the scorer puts it in
  /// whatever height is left under the rest, so the screen has no empty gap.
  final bool chartOnly;
  final double chartHeight;
  /// Only the two facts that don't fit the main grid (last 5 overs, dot
  /// balls), for a gap too short for the chart.
  final bool moreOnly;
  const LiveInfoPanel({
    super.key,
    required this.match,
    required this.innings,
    this.showChart = true,
    this.chartOnly = false,
    this.chartHeight = 130,
    this.moreOnly = false,
  });

  @override
  State<LiveInfoPanel> createState() => _LiveInfoPanelState();
}

class _LiveInfoPanelState extends State<LiveInfoPanel> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final m = widget.match, n = widget.innings;
    final inn = m.inningsAt(n);
    final bpo = inn.rules.ballsPerOver;
    final chase = inn.rules.target != null && inn.rules.overs > 0 && !MatchRecord.isSuperOver(n);
    final limited = inn.rules.overs > 0 && !MatchRecord.isSuperOver(n);

    // Runs and wickets in each completed over.
    final per = <int>[], wk = <int>{}, cum = <double>[0];
    var lastScore = 0, lastW = 0, fell = false;
    for (final l in inn.log) {
      if (l.wickets > lastW) fell = true;
      lastW = l.wickets;
      if (l.endOfOver) {
        per.add(l.score - lastScore);
        if (fell) wk.add(per.length - 1);
        fell = false;
        lastScore = l.score;
        cum.add(l.score.toDouble());
      }
    }

    final recent = [
      for (var i = per.length - 1; i >= 0 && i >= per.length - 4; i--) (i + 1, per[i], wk.contains(i))
    ];
    final tabs = [
      context.tr('gfx_tab_overs'),
      if (chase) context.tr('gfx_tab_chase') else context.tr('gfx_tab_rate'),
      if (chase) context.tr('gfx_tab_win') else if (limited) context.tr('gfx_tab_projected'),
    ];
    if (tab >= tabs.length) tab = 0;

    Widget chart() {
      if (per.isEmpty) {
        return SizedBox(height: widget.chartHeight - 10, child: Center(child: Text(context.tr('gfx_after_first_over'), style: T.sub)));
      }
      final overs = limited ? inn.rules.overs : math.max(per.length, 6);
      if (tab == 0) {
        return BarChart(
          height: widget.chartHeight,
          values: [for (final r in per) r.toDouble()],
          labels: [for (var i = 0; i < per.length; i++) '${i + 1}'],
          slots: overs,
          highlight: (i) => i == per.length - 1,
          highlightColor: ChartColors.gold,
          marks: wk,
        );
      }
      if (chase && tab == 1) {
        final first = m.inningsAt(n - 1);
        final fc = <double>[0];
        for (final l in first.log) {
          if (l.endOfOver) fc.add(l.score.toDouble());
        }
        final proj = OverlayGraphic.projectAt(inn, inn.runRate);
        return LineChart(
          height: widget.chartHeight,
          dots: false,
          slots: overs + 1,
          maxY: [inn.rules.target!.toDouble(), proj.toDouble(), ...fc].reduce(math.max) * 1.05,
          reference: (inn.rules.target!.toDouble(), '${context.tr('target')} ${inn.rules.target}'),
          referenceColor: C.danger,
          series: [
            LineSeries(fc, ChartColors.grey),
            LineSeries(cum, C.four, area: true, marks: {for (final i in wk) i + 1}),
          ],
          projections: inn.legalBalls == 0 ? const [] : [(proj.toDouble(), C.four, '$proj')],
        );
      }
      if (chase && tab == 2) {
        // The chase's win chance after each over.
        final first = m.inningsAt(n - 1);
        final pts = <double>[];
        for (final l in inn.log.where((l) => l.endOfOver)) {
          pts.add(OverlayGraphic.chanceFor(inn,
                  target: inn.rules.target!,
                  score: l.score,
                  wickets: l.wickets,
                  balls: l.legalBallsBefore + 1,
                  parPerBall: first.runRate / bpo)
              .toDouble());
        }
        return LineChart(
          height: widget.chartHeight,
          dots: false,
          slots: overs,
          maxY: 100,
          minY: 0,
          reference: (50, '50%'),
          referenceColor: C.muted,
          series: [LineSeries(pts, C.four, area: true, endLabel: '${pts.isEmpty ? '' : pts.last.round()}%')],
        );
      }
      if (tab == 1) {
        // Run rate after each over.
        final rr = [for (var i = 1; i < cum.length; i++) cum[i] / i];
        return LineChart(height: widget.chartHeight, slots: overs, series: [LineSeries(rr, C.g700, area: true)]);
      }
      final now = inn.runRate;
      return LineChart(
        height: widget.chartHeight,
        dots: false,
        slots: overs + 1,
        maxY: OverlayGraphic.projectAt(inn, now + 2) * 1.05,
        series: [LineSeries(cum, C.g700, area: true, marks: {for (final i in wk) i + 1})],
        projections: [
          (OverlayGraphic.projectAt(inn, now + 2).toDouble(), C.six, '${OverlayGraphic.projectAt(inn, now + 2)}'),
          (OverlayGraphic.projectAt(inn, now).toDouble(), C.g700, '${OverlayGraphic.projectAt(inn, now)}'),
        ],
      );
    }

    // Quick facts.
    final facts = <(String, String)>[];
    final fours = inn.batters.values.fold<int>(0, (a, b) => a + b.fours);
    final sixes = inn.batters.values.fold<int>(0, (a, b) => a + b.sixes);
    if (chase) {
      final pc = OverlayGraphic.winChance(m, n);
      if (pc != null && !inn.isComplete) {
        final side = pc >= 50 ? m.team(m.battingSide(n)) : m.team(m.battingSide(n - 1));
        facts.add((context.tr('gfx_win_chance'), '$side ${pc >= 50 ? pc : 100 - pc}%'));
      }
      if (inn.legalBalls > 0 && !inn.isComplete) {
        final proj = OverlayGraphic.projectAt(inn, inn.runRate);
        final t = inn.rules.target!;
        facts.add((
          context.tr('gfx_at_this_rate'),
          proj >= t ? context.tr('gfx_wins_by', {'p': proj, 'r': proj - t + 1}) : context.tr('gfx_short_by', {'p': proj, 'r': t - proj})
        ));
      }
    } else if (limited && inn.legalBalls > 0 && !inn.isComplete) {
      facts.add((context.tr('gfx_projected_now'), '${OverlayGraphic.projectAt(inn, inn.runRate)}'));
    }
    if (inn.fow.isNotEmpty) {
      final f = inn.fow.last;
      final c = inn.batters[f.player];
      facts.add((context.tr('gfx_last_wicket'), '${m.playerName(f.player)} ${c?.runs ?? 0} (${c?.balls ?? 0})'));
    }
    facts.add((context.tr('gfx_boundaries'), context.tr('gfx_fours_sixes', {'f': fours, 's': sixes})));
    final bw = inn.bowler == null ? null : inn.bowlers[inn.bowler];
    if (bw != null && facts.length < 4) {
      facts.add((m.playerName(bw.id), '${bw.overs(bpo)}-${bw.maidens}-${bw.runs}-${bw.wickets}'));
    }

    // Two more for a screen with room to spare.
    final more = <(String, String)>[];
    if (per.length >= 5) {
      final last = per.sublist(per.length - 5);
      final w = [for (var i = per.length - 5; i < per.length; i++) if (wk.contains(i)) i].length;
      more.add((context.tr('gfx_last5'), context.tr('gfx_last5_val', {'r': last.fold<int>(0, (a, b) => a + b), 'w': w})));
    }
    final bowled = [...inn.overs.expand((o) => o), ...inn.thisOver].where((b) => b.legal).toList();
    if (bowled.isNotEmpty) {
      final dots = bowled.where((b) => b.total == 0).length;
      more.add((context.tr('gfx_dots'), '$dots (${(dots * 100 / bowled.length).round()}%)'));
    }

    Widget grid(List<(String, String)> items) => LayoutBuilder(builder: (context, box) {
          final w = (box.maxWidth - 8) / 2;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (k, v) in items)
              Container(
                width: w,
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
                decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(8)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(k, style: T.inter(12, 400, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(v, style: T.inter(14, 700, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                ]),
              ),
          ]);
        });
    if (widget.moreOnly) return more.isEmpty ? const SizedBox.shrink() : grid(more);

    final chartCard = AppCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(
              tab == 0 ? context.tr('gfx_runs_per_over') : tabs[tab],
              style: T.inter(14, 600, C.ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(8)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, t) in tabs.indexed)
                // The tab looks 32 high; the tap area is a full 48.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => tab = i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Container(
                    constraints: const BoxConstraints(minHeight: 32),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: tab == i ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(t, style: T.inter(12, tab == i ? 700 : 500, tab == i ? C.g700 : C.muted)),
                  ),
                  ),
                ),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        chart(),
      ]),
    );
    if (widget.chartOnly) return chartCard;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (recent.isNotEmpty)
        Row(children: [
          for (final (i, (o, r, w)) in recent.indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(8)),
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '$r', style: T.grotesk(15, 700, C.ink)),
                    TextSpan(text: ' ${context.tr('gfx_ov_short', {'n': o})}', style: T.inter(12, 400, C.muted)),
                    if (w) TextSpan(text: ' · ${context.tr('gfx_wkt')}', style: T.inter(12, 600, C.danger)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
          for (var i = recent.length; i < 4; i++) ...[const SizedBox(width: 6), const Expanded(child: SizedBox())],
        ]),
      if (widget.showChart) ...[
        const SizedBox(height: 10),
        chartCard,
      ],
      const SizedBox(height: 10),
      grid(facts.take(4).toList()),
    ]);
  }
}

/// Runs of [balls] for the "this over" row.
int overRuns(List<Ball> balls) => balls.fold<int>(0, (a, b) => a + b.total);
