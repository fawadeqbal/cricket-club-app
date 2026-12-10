import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../scoring/commentary.dart';
import '../../scoring/engine.dart';
import '../../theme/tokens.dart';
import '../../widgets/charts.dart';
import '../../widgets/ds.dart';
import 'fan_note_card.dart';

/// What the Commentary tab shows.
enum CommentaryFilter { all, boundaries, wickets, overs, fans }

/// Ball-by-ball commentary, newest first: who bowled to whom, the result
/// and a broadcast-style line, with a small field showing where the shot
/// went. Tap a ball with a shot to see it bigger, next to the batter's other
/// shots. Milestones and end-of-over cards sit between the balls.
class CommentaryView extends StatefulWidget {
  final MatchRecord match;
  final String Function(BuildContext context, int n) inningsLabel;
  const CommentaryView({super.key, required this.match, required this.inningsLabel});

  @override
  State<CommentaryView> createState() => _CommentaryViewState();
}

class _CommentaryViewState extends State<CommentaryView> {
  CommentaryFilter filter = CommentaryFilter.all;
  final _open = <String>{}; // balls shown with the big field

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final m = widget.match;
    if (m.innings.isEmpty || m.innings.every((e) => e.isEmpty)) {
      return EmptyState(icon: Icons.chat_bubble_outline, title: context.tr('yet_to_start'), subtitle: '');
    }
    final anyShots = [for (final e in m.innings) ...e].whereType<Ball>().any((b) => b.dir != null);
    // Fans' comments by innings and the ball they came after, newest first.
    final fans = <int, Map<int, List<FanNote>>>{};
    for (final f in m.fanNotes) {
      if (!f.out) ((fans[f.inn] ??= {})[f.after] ??= []).add(f);
    }
    for (final byBall in fans.values) {
      for (final list in byBall.values) {
        list.sort((a, b) => (b.at ?? DateTime(0)).compareTo(a.at ?? DateTime(0)));
      }
    }
    if (filter == CommentaryFilter.fans && fans.isEmpty) filter = CommentaryFilter.all; // the last one was taken out
    final rows = <Widget>[_filters(context, fans.isNotEmpty)];
    final withFans = filter == CommentaryFilter.all || filter == CommentaryFilter.fans;
    for (var n = m.innings.length - 1; n >= 0; n--) {
      final i = m.inningsAt(n);
      if (i.log.isEmpty) continue;
      final side = m.battingSide(n);
      final lines = CommentaryBuilder(
        matchId: m.id,
        lang: app.lang,
        name: m.playerName,
        leftHanded: (id) => m.leftHanded(id, app.data.matches),
        teamName: m.team(side),
      ).build(i, n);
      final ballsIn = <Widget>[];
      // A comment placed after a ball since undone sits after the last one.
      final notes = <int, List<FanNote>>{};
      for (final e in (fans[n] ?? const <int, List<FanNote>>{}).entries) {
        (notes[e.key < lines.length ? e.key : lines.length - 1] ??= []).addAll(e.value);
      }
      for (final l in lines.reversed) {
        if (withFans) {
          for (final f in notes[l.index] ?? const <FanNote>[]) {
            ballsIn.add(FanNoteCard(note: f, after: filter == CommentaryFilter.fans ? l.over : null));
          }
        }
        if (filter == CommentaryFilter.fans) continue;
        if (l.endOfOver != null && (filter == CommentaryFilter.all || filter == CommentaryFilter.overs)) {
          ballsIn.add(_OverCard(line: l));
        }
        if (filter == CommentaryFilter.overs) continue;
        final show = switch (filter) {
          CommentaryFilter.all => true,
          CommentaryFilter.boundaries => l.isBoundary,
          CommentaryFilter.wickets => l.isWicket,
          CommentaryFilter.overs || CommentaryFilter.fans => false,
        };
        if (!show) continue;
        if (filter == CommentaryFilter.all) {
          for (final t in l.milestones) {
            ballsIn.add(_Milestone(t));
          }
        }
        final key = '${l.innings}/${l.index}';
        final shots = <Shot>[
          for (final o in lines)
            if (o.log.striker == l.log.striker && o.ball.dir != null && o.index != l.index && _offBat(o.ball) > 0)
              (o.ball.dir!, _offBat(o.ball), o.ball.dist),
        ];
        ballsIn.add(_BallRow(
          line: l,
          anyShots: anyShots,
          open: _open.contains(key),
          batterShots: shots,
          onTap: l.spot == null
              ? null
              : () => setState(() => _open.contains(key) ? _open.remove(key) : _open.add(key)),
        ));
      }
      // Comments from before the first ball.
      if (withFans) {
        for (final f in notes[-1] ?? const <FanNote>[]) {
          ballsIn.add(FanNoteCard(note: f, after: filter == CommentaryFilter.fans ? '' : null));
        }
      }
      if (ballsIn.isEmpty) continue;
      rows.add(SectionBand(
        '${m.team(side)} · ${widget.inningsLabel(context, n)}',
        trailing: Text('${i.score}/${i.wickets}', style: T.inter(13, 500, C.tabInactive)),
      ));
      rows.add(Container(color: Colors.white, child: Column(children: ballsIn)));
    }
    if (rows.length == 1) {
      rows.add(Padding(
        padding: const EdgeInsets.all(24),
        child: Text(context.tr('comm_none_yet'), style: T.sub, textAlign: TextAlign.center),
      ));
    }
    return ListView(children: rows);
  }

  static int _offBat(Ball b) =>
      b.extra == Extra.none || (b.extra == Extra.noBall && b.nbRunsAs == Extra.none) ? b.runs : 0;

  Widget _filters(BuildContext context, bool anyFans) => Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final f in CommentaryFilter.values)
              if (f != CommentaryFilter.fans || anyFans) ...[
              ChoiceChip(
                label: Text(context.tr('comm_f_${f.name}')),
                selected: filter == f,
                showCheckmark: false,
                selectedColor: C.g700,
                labelStyle: T.inter(13, 600, filter == f ? Colors.white : C.keyDefault),
                side: BorderSide(color: filter == f ? C.g700 : C.line),
                onSelected: (_) => setState(() => filter = f),
              ),
              const SizedBox(width: 6),
            ],
          ]),
        ),
      );
}

class _BallRow extends StatelessWidget {
  final CommentaryLine line;
  final bool anyShots, open;
  final List<Shot> batterShots;
  final VoidCallback? onTap;
  const _BallRow({
    required this.line,
    required this.anyShots,
    required this.open,
    required this.batterShots,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l = line;
    final b = l.ball;
    final resultColor = l.isWicket
        ? C.danger
        : b.boundary && b.runs == 6
            ? C.six
            : b.boundary && b.runs == 4
                ? C.four
                : C.ink;
    final prefix = l.head.endsWith(l.result) ? l.head.substring(0, l.head.length - l.result.length) : '${l.head} ';
    final shot = b.dir == null ? null : (b.dir!, b.runs, b.boundary ? null : b.dist);
    final lang = context.watch<AppState>().lang;
    return Material(
      color: l.isWicket ? const Color(0xFFFFF6F6) : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: l.isWicket ? C.danger : Colors.transparent, width: 4),
              bottom: const BorderSide(color: Color(0xFFEEF2F0)),
            ),
          ),
          padding: const EdgeInsetsDirectional.fromSTEB(10, 12, 12, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 44,
                child: Column(children: [
                  Text(l.over, style: T.grotesk(13, 600, C.muted)),
                  const SizedBox(height: 6),
                  BallChip(b.label, size: 30),
                ]),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: prefix),
                      TextSpan(text: l.result, style: TextStyle(color: resultColor, fontWeight: FontWeight.w800)),
                      if (l.log.freeHit)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: Container(
                            margin: const EdgeInsetsDirectional.only(start: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(color: C.gold, borderRadius: BorderRadius.circular(4)),
                            child: Text(context.tr('free_hit_tag'), style: T.inter(10.5, 700, C.ink)),
                          ),
                        ),
                    ]),
                    style: T.inter(14.5, 600, C.ink),
                  ),
                  const SizedBox(height: 3),
                  Text(l.body, style: T.inter(14, 400, const Color(0xFF2C3A35)).copyWith(height: 1.45)),
                  if (l.dismissal != null)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(color: C.overBg, borderRadius: BorderRadius.circular(8)),
                      child: Text(l.dismissal!,
                          textDirection: TextDirection.ltr, style: T.inter(12.5, 600, C.overFg)),
                    ),
                ]),
              ),
              if (shot != null || anyShots) ...[
                const SizedBox(width: 8),
                Opacity(
                  opacity: shot == null ? .3 : 1,
                  child: Semantics(
                    label: l.spot == null ? null : spotName(l.spot!, lang),
                    child: WagonWheel(shots: [?shot], size: 44),
                  ),
                ),
              ],
            ]),
            if (open && shot != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 52, top: 12),
                child: Row(children: [
                  SizedBox(
                    width: 150,
                    height: 150,
                    child: CustomPaint(painter: WagonPainter(batterShots, highlight: shot, faint: true)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_cap(spotName(l.spot!, lang)), style: T.inter(14, 700, C.ink)),
                      const SizedBox(height: 4),
                      Text(
                        [
                          context.tr(b.runs == 1 ? 'comm_run' : 'comm_runs', {'n': b.runs}),
                          if (!b.boundary && b.dist != null) context.tr(l.spot!.deep ? 'shot_deep' : 'shot_inner'),
                        ].join(' · '),
                        style: T.inter(12.5, 500, C.muted),
                      ),
                      const SizedBox(height: 6),
                      Text(context.tr('comm_wheel_key'), style: T.inter(12, 400, C.muted).copyWith(height: 1.5)),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

class _Milestone extends StatelessWidget {
  final String text;
  const _Milestone(this.text);
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          color: C.dueCardBg,
          border: BorderDirectional(start: BorderSide(color: C.gold, width: 4)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          const Icon(Icons.star_rounded, color: C.gold, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: T.inter(13.5, 600, C.dueFg))),
        ]),
      );
}

class _OverCard extends StatelessWidget {
  final CommentaryLine line;
  const _OverCard({required this.line});
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          color: C.g50,
          border: Border(bottom: BorderSide(color: C.line)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(line.endOfOver!, style: T.inter(13.5, 700, C.g700)),
          if (line.overDetail != null) ...[
            const SizedBox(height: 3),
            Text(line.overDetail!, style: T.inter(12.5, 500, C.muted).copyWith(height: 1.5)),
          ],
          if (line.overBalls.isNotEmpty) ...[
            const SizedBox(height: 6),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Directionality.of(context) == TextDirection.rtl ? Alignment.centerRight : Alignment.centerLeft,
                child: OverBalls(line.overBalls, size: 22, gap: 4),
              ),
            ),
          ],
        ]),
      );
}
