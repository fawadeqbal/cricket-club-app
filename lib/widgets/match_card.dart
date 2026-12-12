import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../services/weather.dart';
import '../screens/links.dart';
import '../theme/tokens.dart';
import 'motion.dart';
import 'touch.dart';

/// Where a match is, as its card shows it.
enum MatchPhase { upcoming, live, inningsBreak, result, abandoned }

/// One team's row on a match card.
class MatchSideView {
  final String name, short;
  final Color color;

  /// Runs and wickets ("127/4"), or empty before the side bats.
  final String score;

  /// Overs ("15.0 ov"), shown next to [score].
  final String overs;

  /// Grey text in place of a score: "Yet to bat", "8 W · 2 L".
  final String note;
  final bool batting, won, dim, unknown;

  /// The saved team, so a tap on the badge or name opens it.
  final String? teamId;
  const MatchSideView({
    this.teamId,
    required this.name,
    required this.short,
    required this.color,
    this.score = '',
    this.overs = '',
    this.note = '',
    this.batting = false,
    this.won = false,
    this.dim = false,
    this.unknown = false,
  });
}

/// A small coloured tag under the teams: "Needs a date", "Result only".
class MatchTag {
  final String text;
  final Color bg, fg;
  final IconData? icon;
  const MatchTag(this.text, this.bg, this.fg, {this.icon});
}

/// Everything one match card shows. Built from a club match with
/// [MatchCardData.ofMatch], or by a tournament screen from a fixture.
class MatchCardData {
  final MatchPhase phase;

  /// "T20 · Club Cup · Semi-final".
  final String topLine;
  final List<MatchSideView> sides;

  /// One sentence on what is happening: the chase, the result.
  final String status;
  final DateTime startsAt;
  final bool noDate;
  final String ground;
  final int overs;
  final List<MatchTag> tags;

  /// The club match behind the card: a tap on the score opens its
  /// scorecard, a long press its actions.
  final String? matchId;
  const MatchCardData({
    this.matchId,
    required this.phase,
    required this.topLine,
    required this.sides,
    this.status = '',
    required this.startsAt,
    this.noDate = false,
    this.ground = '',
    this.overs = 20,
    this.tags = const [],
  });

  /// The card for one of the club's matches.
  factory MatchCardData.ofMatch(BuildContext context, AppState s, MatchRecord m, {String? topLine}) {
    final phase = matchPhase(m);
    final t = m.tournamentId == null ? null : s.tournament(m.tournamentId);
    final kind = m.kind == 'practice' ? context.tr('practice') : m.format;
    final top = topLine ?? [kind, if (t != null) t.name].where((x) => x.isNotEmpty).join(' · ');

    // Scores by side: the innings each side batted in the main match.
    final score = <String, String>{}, overs = <String, String>{};
    if (m.isManual) {
      for (final side in ['A', 'B']) {
        final line = m.manualLine(side);
        final cut = line.indexOf(' (');
        score[side] = cut < 0 ? line : line.substring(0, cut);
        overs[side] = cut < 0 ? '' : '${line.substring(cut + 2, line.length - 1)} ${context.tr('ov')}';
      }
    } else {
      for (var n = 0; n < m.innings.length && n < 2; n++) {
        final i = m.inningsAt(n);
        if (n == m.innings.length - 1 && i.legalBalls == 0 && i.score == 0 && phase == MatchPhase.live) {
          continue; // the chase hasn't had a ball yet
        }
        final side = m.battingSide(n);
        score[side] = '${i.score}/${i.wickets}';
        overs[side] = '${i.oversText} ${context.tr('ov')}';
      }
    }
    final winner = m.isManual ? m.manualScore!['winner'] as String? : m.winnerSide;
    final battingNow = phase == MatchPhase.live && m.innings.isNotEmpty ? m.battingSide(m.innings.length - 1) : null;

    MatchSideView side(String k) {
      final name = m.team(k);
      final team = _teamOf(s, k == 'A' ? m.teamAId : m.teamBId, name);
      String note = '';
      if (score[k] == null || score[k]!.isEmpty) {
        note = switch (phase) {
          MatchPhase.upcoming => name.isEmpty ? '' : _formText(context, s, name),
          MatchPhase.live || MatchPhase.inningsBreak => context.tr('yet_to_bat'),
          _ => m.isManual ? '' : context.tr('did_not_bat'),
        };
      }
      final done = phase == MatchPhase.result;
      return MatchSideView(
        teamId: team?.id,
        name: name.isEmpty ? context.tr('not_decided') : name,
        short: team?.shortName ?? shortNameOf(name.isEmpty ? '?' : name),
        color: name.isEmpty ? C.disabledBg : Color(_colorOf(team, name)),
        score: score[k] ?? '',
        overs: overs[k] ?? '',
        note: note,
        batting: battingNow == k,
        won: done && winner == k,
        dim: (done && winner != null && winner != k && winner != 'tie' && winner != 'nr') ||
            (phase == MatchPhase.live && battingNow != null && battingNow != k && score[k] != null) ||
            (phase == MatchPhase.inningsBreak && score[k] == null),
        unknown: name.isEmpty,
      );
    }

    String status = '';
    switch (phase) {
      case MatchPhase.upcoming:
        break;
      case MatchPhase.live:
        status = _liveLine(context, m);
      case MatchPhase.inningsBreak:
        final n = m.innings.length - 1;
        status = context.tr('ib_need', {'team': m.team(m.battingSide(n + 1)), 'r': m.inningsAt(n).score + 1});
      case MatchPhase.result:
        final pom = m.awards['pom'];
        status = [
          if (m.result.isNotEmpty)
            m.result
          else if (winner == 'A' || winner == 'B')
            context.tr('mc_won', {'team': m.team(winner!)})
          else if (winner == 'tie')
            context.tr('tie'),
          if (pom != null) context.tr('mc_pom', {'name': m.playerName(pom)}),
        ].join(' · ');
      case MatchPhase.abandoned:
        status = context.tr('no_result');
    }

    final tags = <MatchTag>[
      if (m.isManual) MatchTag(context.tr('result_only_tag'), C.voidBg, C.muted),
    ];
    return MatchCardData(
      matchId: m.id,
      phase: phase,
      topLine: top,
      sides: [side('A'), side('B')],
      status: status,
      startsAt: m.startsAt,
      noDate: m.details['no_date'] == '1',
      ground: m.ground,
      overs: m.overs,
      tags: tags,
    );
  }

  MatchCardData copyWith({List<MatchTag>? tags, String? status, String? topLine, String? matchId}) => MatchCardData(
        matchId: matchId ?? this.matchId,
        phase: phase,
        topLine: topLine ?? this.topLine,
        sides: sides,
        status: status ?? this.status,
        startsAt: startsAt,
        noDate: noDate,
        ground: ground,
        overs: overs,
        tags: tags ?? this.tags,
      );
}

/// The phase of a club match.
MatchPhase matchPhase(MatchRecord m) {
  switch (m.status) {
    case MatchStatus.upcoming:
      return MatchPhase.upcoming;
    case MatchStatus.completed:
      final nr = m.isManual ? m.manualScore!['winner'] == 'nr' : (m.result.isEmpty && m.winnerSide == null);
      return nr ? MatchPhase.abandoned : MatchPhase.result;
    case MatchStatus.live:
      final n = m.innings.length - 1;
      if (n >= 0 && n.isEven && m.inningsAt(n).isComplete) return MatchPhase.inningsBreak;
      return MatchPhase.live;
  }
}

Team? _teamOf(AppState s, String? id, String name) {
  for (final t in s.data.teams) {
    if ((id != null && t.id == id) || (name.isNotEmpty && t.name == name)) return t;
  }
  return null;
}

/// A team's colour and short name for its badge: its own when the club
/// saved the team, else a steady colour picked from the name.
(Color, String) teamBadge(AppState s, String? id, String name) {
  final t = _teamOf(s, id, name);
  if (name.isEmpty && t == null) return (C.disabledBg, '?');
  return (Color(_colorOf(t, name)), t?.shortName ?? shortNameOf(name));
}

/// The team's colour, unless it was left on the default green and isn't
/// the club's own side: then one picked from the name, so two opponents
/// never look alike.
int _colorOf(Team? t, String name) {
  if (t != null && (t.isOwn || t.color != 0xFF0F5C46)) return t.color;
  final c = _colorFor(name);
  return c == 0xFF0F5C46 && !(t?.isOwn ?? false) ? 0xFF3949AB : c;
}

const _palette = [0xFF0F5C46, 0xFF7B3FA0, 0xFFC62828, 0xFF1F6FB2, 0xFFE2641C, 0xFF00897B, 0xFF5D4037, 0xFF3949AB];

/// A steady colour for a team with none of its own.
int _colorFor(String name) {
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return _palette[h % _palette.length];
}

/// "8 W · 2 L" from the club's finished matches, or empty when none.
String _formText(BuildContext context, AppState s, String name) {
  var w = 0, l = 0;
  for (final m in s.data.matches) {
    if (m.status != MatchStatus.completed) continue;
    final k = m.teamA == name ? 'A' : (m.teamB == name ? 'B' : null);
    if (k == null) continue;
    final win = m.isManual ? m.manualScore!['winner'] as String? : m.winnerSide;
    if (win == k) w++;
    if (win == m.other(k)) l++;
  }
  return w + l == 0 ? '' : context.tr('mc_form', {'w': w, 'l': l});
}

String _liveLine(BuildContext context, MatchRecord m) {
  if (m.innings.isEmpty) return '';
  final n = m.innings.length - 1;
  final i = m.inningsAt(n);
  final so = MatchRecord.isSuperOver(n) ? '${context.tr('super_over')} · ' : '';
  if (n.isOdd && i.runsNeeded != null && i.ballsLeft != null) {
    final rr = i.requiredRate;
    return '$so${context.tr('mc_need', {'team': m.team(m.battingSide(n)), 'r': i.runsNeeded!, 'b': i.ballsLeft!})}'
        '${rr == null ? '' : ' · ${context.tr('mc_rrr', {'x': rr.toStringAsFixed(1)})}'}';
  }
  final parts = <String>[
    if (so.isNotEmpty) so.substring(0, so.length - 3) else context.tr('mc_first_innings'),
    context.tr('mc_crr', {'x': i.runRate.toStringAsFixed(2)}),
  ];
  for (final id in [i.striker, i.nonStriker]) {
    if (id == null) continue;
    final c = i.batters[id];
    if (c != null) parts.add('${m.playerName(id).split(' ').first} ${c.runs}*');
  }
  return parts.join(' · ');
}

/// The one match card used on every list: Home, Matches, Tournaments.
/// Top: format, tournament and status. Middle: the two teams. Then one line
/// on what is happening, and a footer with the ground and a weather chip
/// that says what matters for cricket. [action] adds a row at the bottom
/// (Open scorer, I'm in).
///
/// A tap anywhere opens the match; only the score (the scorecard) and the
/// weather chip (the forecast) open something of their own. The card shrinks
/// a little under a finger, and a long press opens the match's actions
/// ([onLongPress], or by default [showMatchQuickActions]).
class StandardMatchCard extends StatelessWidget {
  final MatchCardData data;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Widget? action;

  /// Off for a card that only shows (a preview, a picture to share).
  final bool links;

  /// The time now, for the countdown and the forecast (tests).
  final DateTime? now;
  const StandardMatchCard(
      {super.key, required this.data, this.onTap, this.onLongPress, this.action, this.now, this.links = true});

  VoidCallback? _longPress(BuildContext context) {
    if (onLongPress != null) return onLongPress;
    if (!links || data.matchId == null) return null;
    return () {
      final m = context.read<AppState>().data.matches.where((x) => x.id == data.matchId).firstOrNull;
      if (m != null) showMatchQuickActions(context, m);
    };
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final lang = Localizations.localeOf(context).languageCode;
    final card = Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(R.card + 2),
        border: Border.all(color: C.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // A match still to come leads with its day and time; the badge
            // counts down to it.
            Row(children: [
              Expanded(
                child: d.phase == MatchPhase.upcoming
                    ? Text.rich(
                        TextSpan(children: [
                          TextSpan(
                              text: _whenText(context, d, lang, now),
                              style: T.inter(13.5, 700, d.noDate ? C.muted : C.ink)),
                          if (d.topLine.isNotEmpty)
                            TextSpan(text: '  ·  ${d.topLine}', style: T.inter(12, 600, C.muted)),
                        ]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Text(d.topLine, style: T.inter(12, 600, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              const SizedBox(width: 8),
              _PhaseBadge(d, now: now),
            ]),
            // Each side row carries 2 above and below for a bigger tap area.
            const SizedBox(height: 6),
            for (final (i, sd) in d.sides.indexed) ...[
              if (i > 0) const SizedBox(height: 3),
              _SideRow(sd,
                  onScore: links && sd.score.isNotEmpty ? scorecardLink(context, d.matchId) : null),
            ],
            if (d.tags.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [for (final t in d.tags) _Tag(t)]),
            ],
            if (d.phase != MatchPhase.upcoming && d.status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 10),
                child: Text(d.status,
                    style: T.inter(13, 600, _statusColor(d.phase)), maxLines: 2, overflow: TextOverflow.ellipsis),
              )
            else
              const SizedBox(height: 8),
          ]),
        ),
        // No ground and no date leaves the footer nothing to show.
        if (d.ground.isNotEmpty || !d.noDate) _Footer(d, now: now, lang: lang, links: links),
        if (action != null) ...[
          const Divider(height: 1, thickness: 1, color: C.line),
          Padding(padding: const EdgeInsets.fromLTRB(14, 8, 12, 8), child: action),
        ],
      ]),
    );
    final hold = _longPress(context);
    if (onTap == null && hold == null) return card;
    return PressScale(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(R.card + 2),
          onTap: onTap,
          onLongPress: hold == null
              ? null
              : () {
                  if (onLongPress != null) Haptic.hold();
                  hold();
                },
          child: card,
        ),
      ),
    );
  }
}

const _amberFg = Color(0xFFB26A00), _amberBg = Color(0xFFFFF3DC);
const _blueFg = Color(0xFF1F6FB2), _blueBg = Color(0xFFE5F1FB);

Color _statusColor(MatchPhase p) => switch (p) {
      MatchPhase.live => C.danger,
      MatchPhase.inningsBreak => _amberFg,
      MatchPhase.abandoned => _blueFg,
      _ => C.g700,
    };

class _PhaseBadge extends StatelessWidget {
  final MatchCardData d;
  final DateTime? now;
  const _PhaseBadge(this.d, {this.now});
  @override
  Widget build(BuildContext context) {
    final at = now ?? DateTime.now();
    final today = !d.noDate && DateUtils.isSameDay(d.startsAt, at);
    final (text, bg, fg) = switch (d.phase) {
      MatchPhase.upcoming => (
          _countdown(context, d, at) ?? context.tr(today ? 'mc_today' : 'mc_upcoming'),
          C.g50,
          C.g700
        ),
      MatchPhase.live => (context.tr('mc_live'), C.danger, Colors.white),
      MatchPhase.inningsBreak => (context.tr('mc_break'), _amberBg, _amberFg),
      MatchPhase.result => (context.tr('mc_result'), C.voidBg, C.muted),
      MatchPhase.abandoned => (context.tr('mc_abandoned'), _blueBg, _blueFg),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (d.phase == MatchPhase.live) ...[
          const LivePulse(),
          const SizedBox(width: 5),
        ],
        Text(text.toUpperCase(), style: T.inter(10.5, 700, fg).copyWith(letterSpacing: 0.5)),
      ]),
    );
  }
}

class _SideRow extends StatelessWidget {
  final MatchSideView sd;
  /// A tap on the score opens the scorecard. The team side of the row
  /// belongs to the card, so a tap there opens the match like the rest.
  final VoidCallback? onScore;
  const _SideRow(this.sd, {this.onScore});
  @override
  Widget build(BuildContext context) {
    final nameColor = sd.unknown || sd.dim ? C.muted : C.ink;
    final team = Row(children: [
      Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: sd.color, shape: BoxShape.circle),
        child: Text(sd.unknown ? '?' : sd.short.characters.take(3).toString(),
            style: T.inter(sd.short.length > 2 ? 9 : 10, 800, Colors.white), maxLines: 1),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(sd.name,
                style: T.inter(14.5, sd.dim || sd.unknown ? 500 : 600, nameColor), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (sd.batting) ...[
            const SizedBox(width: 6),
            const LivePulse(color: C.danger),
          ],
          if (sd.won) ...[
            const SizedBox(width: 6),
            const Icon(Icons.emoji_events, size: 15, color: Color(0xFFE0A400)),
          ],
        ]),
      ),
    ]);
    final score = Row(mainAxisSize: MainAxisSize.min, children: [
      if (sd.score.isNotEmpty) ...[
        ScoreCountUp(sd.score,
            style: T.grotesk(16, sd.dim ? 600 : 700, sd.dim ? C.muted : C.ink)
                .copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        if (sd.overs.isNotEmpty)
          SizedBox(
            width: 56,
            child: Text(sd.overs, textAlign: TextAlign.end, style: T.inter(12, 500, C.muted), maxLines: 1),
          ),
      ],
    ]);
    return Row(children: [
      Expanded(
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: team),
        ),
      ),
      const SizedBox(width: 8),
      if (sd.score.isNotEmpty)
        TapZone(onTap: onScore, label: sd.score, slop: const EdgeInsets.symmetric(vertical: 2), child: score)
      else if (sd.note.isNotEmpty)
        Flexible(
            child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(sd.note,
              textAlign: TextAlign.end, style: T.inter(13, 500, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
        )),
    ]);
  }
}

class _Tag extends StatelessWidget {
  final MatchTag t;
  const _Tag(this.t);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: t.bg, borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (t.icon != null) ...[Icon(t.icon, size: 14, color: t.fg), const SizedBox(width: 4)],
          Flexible(child: Text(t.text, style: T.inter(12, 600, t.fg), overflow: TextOverflow.ellipsis)),
        ]),
      );
}

/// "Sat 13 Dec · 2:30 PM" for a match still to come.
String _whenText(BuildContext context, MatchCardData d, String lang, DateTime? now) {
  if (d.noDate) return context.tr('date_not_set');
  final today = DateUtils.isSameDay(d.startsAt, now ?? DateTime.now());
  final day = today ? context.tr('today') : DateFormat('EEE d MMM', lang).format(d.startsAt);
  return '$day · ${clockText(lang, d.startsAt)}';
}

/// "in 3 hours", "in 2 days" until a match starts, or null once it is due.
String? _countdown(BuildContext context, MatchCardData d, DateTime at) {
  if (d.noDate) return null;
  final left = d.startsAt.difference(at);
  if (left.isNegative) return null;
  final days = DateUtils.dateOnly(d.startsAt).difference(DateUtils.dateOnly(at)).inDays;
  if (left.inMinutes < 15) return context.tr('starting_soon');
  if (left.inHours < 1) return context.tr('mc_in_mins', {'n': left.inMinutes});
  if (days < 1) return context.tr('mc_in_hours', {'n': left.inHours});
  return days == 1 ? context.tr('mc_in_day') : context.tr('mc_in_days', {'n': days});
}

class _Footer extends StatelessWidget {
  final MatchCardData d;
  final DateTime? now;
  final String lang;
  final bool links;
  const _Footer(this.d, {this.now, required this.lang, this.links = true});
  @override
  Widget build(BuildContext context) {
    final at = now ?? DateTime.now();
    final finished = d.phase == MatchPhase.result || d.phase == MatchPhase.abandoned;
    final place = [
      if (d.ground.isNotEmpty) d.ground,
      if (finished && !d.noDate) DateFormat('d MMM', lang).format(d.startsAt),
    ].join(' · ');
    final noResult = d.phase == MatchPhase.abandoned;
    // The footer only shows when it has something to say: a ground, a date
    // on a finished match, or a weather chip. Never an empty row.
    return ListenableBuilder(
      listenable: WeatherStore.instance,
      builder: (context, _) {
        final w = d.noDate ? null : WeatherStore.instance.weather;
        final cue = w == null
            ? null
            : cricketCue(w, d.startsAt, matchLength(d.overs), now: at, finished: finished, noResult: noResult);
        if (place.isEmpty && cue == null) return const SizedBox.shrink();
        return Container(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.line))),
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
          constraints: const BoxConstraints(minHeight: 36),
          child: Row(children: [
            if (place.isNotEmpty) ...[
              const Icon(Icons.place_outlined, size: 15, color: C.muted),
              const SizedBox(width: 4),
            ],
            Expanded(
                child: Text(place, style: T.inter(12, 500, C.muted), maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (cue != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: TapZone(
                    onTap: links ? forecastLink(context) : null,
                    label: context.tr('qa_forecast'),
                    slop: EdgeInsets.zero,
                    child: WeatherCueChip(cue, lang: lang),
                  ),
                ),
              ),
          ]),
        );
      },
    );
  }
}

/// The small filled button in a match card's action row: Open scorer,
/// Start. Sized to sit in a slim row, not to fill it.
class MatchCardButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const MatchCardButton({super.key, required this.label, this.onPressed});
  @override
  Widget build(BuildContext context) => FilledButton(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 34),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
          textStyle: T.inter(13.5, 600),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(R.button - 2)),
        ),
        onPressed: onPressed,
        child: Text(label, maxLines: 1),
      );
}

/// The small weather chip on a match card.
class WeatherCueChip extends StatelessWidget {
  final CricketCue cue;
  final String lang;
  const WeatherCueChip(this.cue, {super.key, required this.lang});
  @override
  Widget build(BuildContext context) {
    String deg(double t) => '${t.round()}';
    String hour(DateTime t) => clockText(lang, t).replaceAll(':00', '');
    final (IconData icon, Color iconColor, String text, Color bg, Color fg) = switch (cue.kind) {
      CueKind.rainNow => (Icons.umbrella, const Color(0xFF2F8FD8), context.tr('cue_rain_now'), _blueBg, _blueFg),
      CueKind.rain => (
          Icons.water_drop_outlined,
          const Color(0xFF2F8FD8),
          context.tr('cue_rain', {'p': cue.rain, 't': hour(cue.at!)}),
          _blueBg,
          _blueFg
        ),
      CueKind.hot => (Icons.thermostat, const Color(0xFFE2641C), context.tr('cue_hot', {'t': deg(cue.temp)}), _amberBg, _amberFg),
      CueKind.dew => (Icons.water_drop, const Color(0xFF4FA3E8), context.tr('cue_dew', {'t': hour(cue.at!)}), _blueBg, _blueFg),
      CueKind.good => (Icons.wb_sunny, const Color(0xFFF5B301), context.tr('cue_good', {'t': deg(cue.temp)}), C.g50, C.g700),
      CueKind.played => (Icons.wb_cloudy_outlined, C.muted, context.tr('cue_played', {'t': deg(cue.temp)}), C.voidBg, C.muted),
      CueKind.rainedOff => (Icons.umbrella, const Color(0xFF2F8FD8), context.tr('cue_rained_off'), _blueBg, _blueFg),
    };
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(6, 3, 9, 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: iconColor),
        const SizedBox(width: 5),
        Flexible(child: Text(text, style: T.inter(12, 600, fg), maxLines: 1, overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}
