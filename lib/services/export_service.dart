import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:excel/excel.dart' as xl;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/app_state.dart';
import '../models/models.dart';
import '../scoring/engine.dart';
import '../scoring/innings_facts.dart';
import '../stats/stats.dart';
import '../stats/tournament_report.dart';
import '../tournament/bracket.dart';
import '../widgets/ds.dart';
import 'fixtures_pdf.dart';

class StatementData {
  final String club;
  final DateTime from, to; // to is exclusive
  final int opening, totalIn, totalOut;
  final Map<String, (int fees, int match, int other)> byMember;
  final Map<String, int> supporters;
  final Map<String, int> outByCategory;
  final List<MoneyEntry> entries;
  StatementData({
    required this.club,
    required this.from,
    required this.to,
    required this.opening,
    required this.totalIn,
    required this.totalOut,
    required this.byMember,
    required this.supporters,
    required this.outByCategory,
    required this.entries,
  });
  int get closing => opening + totalIn - totalOut;

  String get period {
    final last = to.subtract(const Duration(days: 1));
    if (from.year == last.year && from.month == last.month) {
      return DateFormat.yMMMM().format(from);
    }
    return '${DateFormat.yMMMd().format(from)} – ${DateFormat.yMMMd().format(last)}';
  }

  static StatementData build(AppState s, DateTime from, DateTime to) {
    final inRange = s.liveEntries
        .where((e) => !e.date.isBefore(from) && e.date.isBefore(to))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final byMember = <String, (int, int, int)>{};
    final supporters = <String, int>{};
    final outCat = <String, int>{};
    for (final e in inRange) {
      if (e.isIn) {
        if (e.partyType == PartyType.member) {
          final c = byMember[e.partyName] ?? (0, 0, 0);
          byMember[e.partyName] = switch (e.category) {
            'Monthly fee' || 'Weekly fee' || 'Admission fee' => (c.$1 + e.amount, c.$2, c.$3),
            'Match fee' => (c.$1, c.$2 + e.amount, c.$3),
            _ => (c.$1, c.$2, c.$3 + e.amount),
          };
        } else {
          final label = e.partyType == PartyType.sponsor
              ? '${e.partyName} (sponsor)'
              : e.partyType == PartyType.donor
                  ? '${e.partyName} (donor)'
                  : e.partyName;
          supporters[label] = (supporters[label] ?? 0) + e.amount;
        }
      } else {
        outCat[e.category] = (outCat[e.category] ?? 0) + e.amount;
      }
    }
    return StatementData(
      club: s.club.name,
      from: from,
      to: to,
      opening: s.balanceBefore(from),
      totalIn: inRange.where((e) => e.isIn).fold<int>(0, (a, e) => a + e.amount),
      totalOut: inRange.where((e) => !e.isIn).fold<int>(0, (a, e) => a + e.amount),
      byMember: byMember,
      supporters: supporters,
      outByCategory: outCat,
      entries: inRange,
    );
  }

  String summaryText() {
    final b = StringBuffer()
      ..writeln('*$club – statement, $period*')
      ..writeln('Opening: PKR ${pkr(opening)}')
      ..writeln('Money in: PKR ${pkr(totalIn)}')
      ..writeln('Money out: PKR ${pkr(totalOut)}')
      ..writeln('*Closing balance: PKR ${pkr(closing)}*');
    if (outByCategory.isNotEmpty) {
      b.writeln('\nSpent on:');
      outByCategory.forEach((k, v) => b.writeln('• $k: ${pkr(v)}'));
    }
    if (supporters.isNotEmpty) {
      b.writeln('\nThank you to our supporters:');
      supporters.forEach((k, v) => b.writeln('• $k: ${pkr(v)}'));
    }
    return b.toString();
  }
}

class ExportService {
  static final _green = PdfColor.fromInt(0xFF157A5C);
  static final _dark = PdfColor.fromInt(0xFF0B3D2E);
  static final _shade = PdfColor.fromInt(0xFFEFF7F3);

  static Future<Uint8List> statementPdf(StatementData d) async {
    final doc = pw.Document(title: '${d.club} statement ${d.period}');
    pw.Widget band(String t) => pw.Container(
          width: double.infinity,
          color: _dark,
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          margin: const pw.EdgeInsets.only(top: 14, bottom: 4),
          child: pw.Text(t,
              style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold)),
        );
    pw.Widget table(List<String> head, List<List<String>> rows) => pw.TableHelper.fromTextArray(
          headers: head,
          data: rows,
          headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold),
          headerDecoration: pw.BoxDecoration(color: _green),
          oddRowDecoration: pw.BoxDecoration(color: _shade),
          cellAlignments: {
            for (var i = 1; i < head.length; i++) i: pw.Alignment.centerRight,
          },
          cellStyle: const pw.TextStyle(fontSize: 10),
          border: null,
        );
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      header: (_) => pw.Row(children: [
        pw.Expanded(
            child: pw.Text(d.club,
                style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _dark))),
        pw.Text('Statement · ${d.period}'),
      ]),
      footer: (c) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount} · Cricket Club Manager',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))),
      build: (_) => [
        pw.SizedBox(height: 12),
        table(['Opening', 'Money in', 'Money out', 'Closing'], [
          [pkr(d.opening), pkr(d.totalIn), pkr(d.totalOut), pkr(d.closing)]
        ]),
        band('Money in by member'),
        table(['Member', 'Fees', 'Match', 'Other', 'Total'], [
          for (final e in d.byMember.entries)
            [
              e.key,
              pkr(e.value.$1),
              pkr(e.value.$2),
              pkr(e.value.$3),
              pkr(e.value.$1 + e.value.$2 + e.value.$3)
            ]
        ]),
        band('Supporters'),
        table(['Name', 'Amount'], [
          for (final e in d.supporters.entries) [e.key, pkr(e.value)]
        ]),
        band('Money out by category'),
        table(['Category', 'Amount'], [
          for (final e in d.outByCategory.entries) [e.key, pkr(e.value)]
        ]),
        band('All entries'),
        table(['Date', 'Who', 'Category', 'Method', 'In', 'Out'], [
          for (final e in d.entries)
            [
              DateFormat('d MMM').format(e.date),
              e.partyName,
              e.category,
              e.method,
              e.isIn ? pkr(e.amount) : '',
              e.isIn ? '' : pkr(e.amount),
            ]
        ]),
      ],
    ));
    return doc.save();
  }

  static Uint8List statementXlsx(StatementData d) {
    final book = xl.Excel.createExcel();
    final sheet = book['Ledger'];
    book.setDefaultSheet('Ledger');
    if (book.sheets.containsKey('Sheet1')) book.delete('Sheet1');
    xl.CellValue t(String s) => xl.TextCellValue(s);
    xl.CellValue n(int v) => xl.IntCellValue(v);
    sheet.appendRow([t('${d.club} – statement ${d.period}')]);
    sheet.appendRow([t('Opening'), n(d.opening)]);
    sheet.appendRow([t('Money in'), n(d.totalIn)]);
    sheet.appendRow([t('Money out'), n(d.totalOut)]);
    sheet.appendRow([t('Closing'), n(d.closing)]);
    sheet.appendRow([]);
    sheet.appendRow([
      t('Date'), t('Direction'), t('Who'), t('Type'), t('Category'),
      t('Method'), t('Note'), t('Amount (PKR)')
    ]);
    for (final e in d.entries) {
      sheet.appendRow([
        t(DateFormat('yyyy-MM-dd').format(e.date)),
        t(e.isIn ? 'In' : 'Out'),
        t(e.partyName),
        t(e.partyType.name),
        t(e.category),
        t(e.method),
        t(e.note),
        n(e.isIn ? e.amount : -e.amount),
      ]);
    }
    final cats = book['By category'];
    cats.appendRow([t('Category'), t('Amount (PKR)')]);
    d.outByCategory.forEach((k, v) => cats.appendRow([t(k), n(v)]));
    return Uint8List.fromList(book.encode()!);
  }

  /// The full scorecard as a PDF, each innings laid out like the app's
  /// innings summary: a green hero with the score and the target or result,
  /// four highlights, then batting, bowling, fall of wickets and
  /// partnerships. Built on the phone, so it works offline.
  static Future<Uint8List> scorecardPdf(MatchRecord m) async {
    final doc = pw.Document(title: '${m.teamA} v ${m.teamB}');
    final soft = PdfColor.fromInt(0xFFCFE7DC);
    final gold = PdfColor.fromInt(0xFFF6C453);
    final ink = PdfColor.fromInt(0xFF13201B);
    final muted = PdfColor.fromInt(0xFF53625C);
    final widgets = <pw.Widget>[
      pw.Text('${m.teamA} v ${m.teamB}', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _dark)),
      pw.Text('${m.format} · ${m.ground} · ${DateFormat.yMMMd().format(m.startsAt)}',
          style: pw.TextStyle(color: muted)),
      if (m.tossWinner != null)
        pw.Text('${m.team(m.tossWinner!)} won the toss and chose to ${m.tossDecision ?? 'bat'}',
            style: pw.TextStyle(color: muted)),
      if (m.result.isNotEmpty)
        pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Text(m.result, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: _green))),
    ];
    pw.Widget tile(String k, String v) => pw.Expanded(
          child: pw.Container(
            margin: const pw.EdgeInsets.symmetric(horizontal: 3),
            padding: const pw.EdgeInsets.fromLTRB(8, 6, 8, 6),
            decoration: pw.BoxDecoration(color: _shade, borderRadius: pw.BorderRadius.circular(6)),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(k, style: pw.TextStyle(fontSize: 8, color: muted)),
              pw.SizedBox(height: 2),
              pw.Text(v, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: ink), maxLines: 2),
            ]),
          ),
        );
    for (var n = 0; n < m.innings.length; n++) {
      final i = m.inningsAt(n);
      final side = m.battingSide(n);
      final bpo = i.rules.ballsPerOver;
      final so = MatchRecord.isSuperOver(n);
      final k = MatchRecord.superOverOf(n);
      final badge = so ? (k <= 1 ? 'SUPER OVER' : 'SUPER OVER $k') : 'INNINGS ${n + 1}';
      final line = InningsLine.of(m, n)?.english;
      final f = InningsFacts.of(m, n);
      String ov(int balls) => '${balls ~/ bpo}${balls % bpo == 0 ? '' : '.${balls % bpo}'}';

      // Hero.
      widgets.add(pw.Container(
        margin: const pw.EdgeInsets.only(top: 18),
        padding: const pw.EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: pw.BoxDecoration(
          gradient: pw.LinearGradient(colors: [PdfColor.fromInt(0xFF0F5C46), _dark]),
          borderRadius: pw.BorderRadius.circular(8),
        ),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: pw.BoxDecoration(color: gold, borderRadius: pw.BorderRadius.circular(4)),
            child: pw.Text(badge, style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold, color: ink, letterSpacing: .8)),
          ),
          pw.SizedBox(height: 8),
          pw.Text(m.team(side), style: pw.TextStyle(fontSize: 12, color: soft, fontWeight: pw.FontWeight.bold)),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('${i.score}/${i.wickets}',
                style: pw.TextStyle(fontSize: 30, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
            pw.SizedBox(width: 8),
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 5),
              child: pw.Text('(${i.oversText} ov) · RR ${i.runRate.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontSize: 11, color: soft)),
            ),
          ]),
          if (line != null)
            pw.Container(
              width: double.infinity,
              margin: const pw.EdgeInsets.only(top: 8),
              padding: const pw.EdgeInsets.fromLTRB(10, 6, 10, 6),
              decoration: pw.BoxDecoration(color: PdfColor.fromInt(0xFF2E6E5B), borderRadius: pw.BorderRadius.circular(6)),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(line.$1, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
                if (line.$2 != null) pw.Text(line.$2!, style: pw.TextStyle(fontSize: 9, color: soft)),
              ]),
            ),
        ]),
      ));
      // Highlights.
      if (i.events.isNotEmpty) {
        widgets.add(pw.Padding(
          padding: const pw.EdgeInsets.fromLTRB(0, 8, 0, 6),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            tile('Top score', f.topScore ?? '-'),
            tile('Best bowling', f.bestBowling ?? '-'),
            tile('Boundaries', '${f.fours} fours · ${f.sixes} sixes'),
            tile('Extras', '${f.extras}'),
          ]),
        ));
      }
      widgets.add(_table(
        ['Batsman', '', 'R', 'B', '4s', '6s', 'SR'],
        [
          for (final id in i.battingOrder)
            () {
              final c = i.batters[id]!;
              return [
                '${m.playerName(id)}${id == i.striker && !i.isComplete ? ' *' : ''}',
                dismissalText(c, m.playerName),
                '${c.runs}',
                '${c.balls}',
                '${c.fours}',
                '${c.sixes}',
                c.strikeRate.toStringAsFixed(2),
              ];
            }()
        ],
        firstLeft: 2,
      ));
      final dnb = so
          ? const <String>[]
          : m.squad(side).where((p) => !i.batters.containsKey(p.id)).map((p) => p.name).toList();
      widgets.add(pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Extras ${i.extras.total} (${i.extras})', style: const pw.TextStyle(fontSize: 9)),
          pw.Text('Total ${i.score}/${i.wickets} (${i.oversText} ov, RR ${i.runRate.toStringAsFixed(2)})',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          if (dnb.isNotEmpty)
            pw.Text('${i.isComplete ? 'Did not bat' : 'Yet to bat'}: ${dnb.join(', ')}',
                style: pw.TextStyle(fontSize: 9, color: muted)),
        ]),
      ));
      widgets.add(_table(
        ['Bowler', 'O', 'M', 'R', 'W', 'NB', 'WD', 'Econ'],
        [
          for (final id in i.bowlingOrder)
            () {
              final b = i.bowlers[id]!;
              return [
                m.playerName(id),
                b.overs(bpo),
                '${b.maidens}',
                '${b.runs}',
                '${b.wickets}',
                '${b.noBalls}',
                '${b.wides}',
                b.economy(bpo).toStringAsFixed(2),
              ];
            }()
        ],
      ));
      if (i.fow.isNotEmpty) {
        widgets.add(_band('Fall of wickets'));
        widgets.add(pw.Text(
            i.fow.map((f) => '${f.wicket}-${f.score} (${m.playerName(f.player)}, ${ov(f.legalBalls)} ov)').join(',  '),
            style: const pw.TextStyle(fontSize: 9)));
      }
      if (i.partnerships.isNotEmpty) {
        widgets.add(_band('Partnerships'));
        widgets.add(_table(
          ['Partnership', 'Runs', 'Balls'],
          [
            for (final p in i.partnerships)
              ['${m.playerName(p.a)}${p.b.isEmpty ? '' : ' & ${m.playerName(p.b)}'}', '${p.runs}', '${p.balls}']
          ],
        ));
      }
    }
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      footer: (c) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount}', style: pw.TextStyle(fontSize: 8, color: muted)),
      ),
      build: (_) => widgets,
    ));
    return doc.save();
  }

  static pw.Widget _band(String t) => pw.Container(
        width: double.infinity,
        color: _dark,
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        margin: const pw.EdgeInsets.only(top: 14, bottom: 4),
        child: pw.Text(t, style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold)),
      );

  static pw.Widget _table(List<String> head, List<List<String>> rows, {int firstLeft = 1}) =>
      pw.TableHelper.fromTextArray(
        headers: head,
        data: rows,
        headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 9),
        headerDecoration: pw.BoxDecoration(color: _green),
        oddRowDecoration: pw.BoxDecoration(color: _shade),
        cellAlignments: {
          for (var i = 0; i < head.length; i++) i: i < firstLeft ? pw.Alignment.centerLeft : pw.Alignment.centerRight
        },
        headerAlignments: {
          for (var i = 0; i < head.length; i++) i: i < firstLeft ? pw.Alignment.centerLeft : pw.Alignment.centerRight
        },
        cellStyle: const pw.TextStyle(fontSize: 9),
        border: null,
      );

  static pw.MultiPage _page(String title, String sub, List<pw.Widget> body) => pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(title, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _dark)),
          pw.Text(sub, style: const pw.TextStyle(color: PdfColors.grey700)),
        ]),
        footer: (c) => pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text('Page ${c.pageNumber} of ${c.pagesCount} · Cricket Club Manager',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))),
        build: (_) => body,
      );

  /// Whole-tournament report: summary, points table, results, awards and
  /// batting, bowling and fielding tables.
  static Future<Uint8List> tournamentPdf(TournamentReport r) async {
    final t = r.t;
    final doc = pw.Document(title: '${t.name} report');
    String name(String? id) => id == null ? '-' : r.playerName(id);
    final ch = r.championId, ru = r.runnerUpId;
    final hs = r.highestTotal, ls = r.lowestTotal, hi = r.highestScore, bf = r.bestFigures;
    final body = <pw.Widget>[
      pw.SizedBox(height: 8),
      if (ch != null)
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(10),
          color: _shade,
          child: pw.Text('Champions: ${t.teamName(ch)}${ru == null ? '' : '   ·   Runners-up: ${t.teamName(ru)}'}',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: _dark)),
        ),
      _band('Summary'),
      _table(['', ''], [
        ['Matches played', '${r.matchesPlayed} of ${r.matchesTotal}'],
        ['Runs', '${r.totalRuns}'],
        ['Wickets', '${r.totalWickets}'],
        if (r.hasPlayerStats) ['Fours / sixes', '${r.totalFours} / ${r.totalSixes}'],
        if (r.hasPlayerStats) ['Fifties / hundreds', '${r.fifties} / ${r.hundreds}'],
        if (hs != null) ['Highest total', '${t.teamName(hs.teamId)} ${hs.score} (${hs.overs} ov) v ${t.teamName(hs.oppId)}'],
        if (ls != null) ['Lowest total', '${t.teamName(ls.teamId)} ${ls.score} (${ls.overs} ov) v ${t.teamName(ls.oppId)}'],
        if (hi != null) ['Highest score', '${name(hi.playerId)} ${hi.battingLine} v ${hi.match.team(hi.match.other(hi.side))}'],
        if (bf != null) ['Best bowling', '${name(bf.playerId)} ${bf.wickets}/${bf.bowlRuns} v ${bf.match.team(bf.match.other(bf.side))}'],
      ]),
      if (r.hasPlayerStats) ...[
        _band('Awards${t.awardsPublished ? '' : ' (draft)'}'),
        _table(['Award', 'Player'], [
          ['Player of the tournament', name(r.awardPlayer('pot'))],
          ['Top run scorer', name(r.awardPlayer('top_runs'))],
          ['Top wicket taker', name(r.awardPlayer('top_wickets'))],
          ['Best bowling', name(r.awardPlayer('best_bowling'))],
          ['Most sixes', name(r.awardPlayer('most_sixes'))],
        ], firstLeft: 2),
      ],
      for (final g in t.groups)
        if (t.fixtures.any((f) => f.stage == 'group' && f.group == g)) ...[
          _band(t.groups.length > 1 ? 'Points table · Group $g' : 'Points table'),
          _table(['Team', 'P', 'W', 'L', 'T/NR', 'Pts', 'NRR'], [
            for (final (i, s) in standings(t, g).indexed)
              [
                '${i + 1}. ${s.team.name}',
                '${s.p}',
                '${s.w}',
                '${s.l}',
                '${s.t + s.nr}',
                '${s.pts}',
                '${s.tally.nrr >= 0 ? '+' : '-'}${s.tally.nrr.abs().toStringAsFixed(3)}',
              ]
          ]),
        ],
      _band('Results'),
      _table(['Date', 'Stage', 'Result'], [
        for (final f in (List.of(r.done)..sort((a, b) => a.startsAt.compareTo(b.startsAt))))
          [
            DateFormat('d MMM').format(f.startsAt),
            f.stage == 'group' ? (t.groups.length > 1 ? 'Group ${f.group}' : 'League') : shortStage(t, f),
            r.resultLine(f),
          ]
      ], firstLeft: 3),
      if (r.batting.isNotEmpty) ...[
        _band('Batting'),
        _table(['Player', 'Team', 'M', 'Inn', 'NO', 'Runs', 'HS', 'Avg', 'SR', '4s', '6s', '50s'], [
          for (final p in r.batting)
            [
              name(p.playerId),
              r.teamOf(p.playerId),
              '${p.matches}',
              '${p.innings}',
              '${p.notOuts}',
              '${p.runs}',
              p.best,
              fmt1(p.average),
              p.strikeRate.toStringAsFixed(1),
              '${p.fours}',
              '${p.sixes}',
              '${p.fifties + p.hundreds}',
            ]
        ], firstLeft: 2),
      ],
      if (r.bowling.isNotEmpty) ...[
        _band('Bowling'),
        _table(['Player', 'Team', 'M', 'Overs', 'Mdn', 'Runs', 'Wkts', 'Best', 'Avg', 'Econ', 'SR'], [
          for (final p in r.bowling)
            [
              name(p.playerId),
              r.teamOf(p.playerId),
              '${p.matches}',
              p.oversText,
              '${p.maidens}',
              '${p.bowlRuns}',
              '${p.wickets}',
              p.bestBowling,
              fmt1(p.bowlAverage),
              fmt2(p.economy),
              fmt1(p.bowlStrikeRate),
            ]
        ], firstLeft: 2),
      ],
      if (r.fielding.isNotEmpty) ...[
        _band('Fielding'),
        _table(['Player', 'Team', 'Catches', 'Stumpings', 'Run outs'], [
          for (final p in r.fielding)
            [name(p.playerId), r.teamOf(p.playerId), '${p.catches}', '${p.stumpings}', '${p.runOuts}']
        ], firstLeft: 2),
      ],
      if (!r.hasPlayerStats)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 12),
          child: pw.Text('Player stats appear for matches scored ball by ball in the app.',
              style: const pw.TextStyle(color: PdfColors.grey700)),
        ),
    ];
    doc.addPage(_page(t.name,
        '${t.teams.length} teams · ${t.overs} overs · ${t.ballType == 'tape' ? 'tape ball' : 'hard ball'} · report ${DateFormat.yMMMd().format(DateTime.now())}',
        body));
    return doc.save();
  }

  /// One player's tournament: totals and a line per match.
  static Future<Uint8List> playerTournamentPdf(PlayerTournamentReport r) async {
    final p = r.p;
    final doc = pw.Document(title: '${r.name} · ${r.t.name}');
    final body = <pw.Widget>[
      _band('Batting'),
      _table(['M', 'Inn', 'NO', 'Runs', 'HS', 'Avg', 'SR', '4s', '6s', '50s', '100s'], [
        [
          '${p.matches}', '${p.innings}', '${p.notOuts}', '${p.runs}', p.best, fmt1(p.average),
          p.strikeRate.toStringAsFixed(1), '${p.fours}', '${p.sixes}', '${p.fifties}', '${p.hundreds}',
        ]
      ], firstLeft: 0),
      _band('Bowling'),
      _table(['Inn', 'Overs', 'Mdn', 'Runs', 'Wkts', 'Best', 'Avg', 'Econ', 'SR'], [
        [
          '${p.bowlInnings}', p.oversText, '${p.maidens}', '${p.bowlRuns}', '${p.wickets}', p.bestBowling,
          fmt1(p.bowlAverage), fmt2(p.economy), fmt1(p.bowlStrikeRate),
        ]
      ], firstLeft: 0),
      _band('Fielding'),
      _table(['Catches', 'Stumpings', 'Run outs'], [
        ['${p.catches}', '${p.stumpings}', '${p.runOuts}']
      ], firstLeft: 0),
      _band('Match by match'),
      _table(['Date', 'Against', 'Batting', 'Bowling', 'Fielding'], [
        for (final l in r.matches)
          [
            DateFormat('d MMM').format(l.match.startsAt),
            l.match.team(l.match.other(l.side)),
            l.batted ? l.battingLine : '-',
            l.bowled ? l.bowlingLine : '-',
            [
              if (l.catches > 0) '${l.catches} ct',
              if (l.stumpings > 0) '${l.stumpings} st',
              if (l.runOuts > 0) '${l.runOuts} ro',
            ].join(', '),
          ]
      ], firstLeft: 5),
    ];
    doc.addPage(_page(r.name, '${r.t.name}${r.team.isEmpty ? '' : ' · ${r.team}'}', body));
    return doc.save();
  }

  static Future<Uint8List> widgetPng(GlobalKey key) async {
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  /// The tournament's fixtures PDF (see [buildFixturesPdf]), saved and
  /// ready to share.
  static Future<File> fixturesPdf(Tournament t, {required String clubName, String lang = 'en'}) async {
    final bytes = await buildFixturesPdf(t, organiser: t.organiser ? clubName : t.organiserName);
    final name = t.name.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
    return save(bytes, '${name.isEmpty ? 'tournament' : name}_fixtures.pdf');
  }

  static Future<File> save(Uint8List bytes, String filename) async {
    final dir = await getApplicationDocumentsDirectory();
    final exports = Directory('${dir.path}/exports');
    if (!exports.existsSync()) exports.createSync(recursive: true);
    final f = File('${exports.path}/$filename');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  static Future<List<File>> history() async {
    final dir = await getApplicationDocumentsDirectory();
    final exports = Directory('${dir.path}/exports');
    if (!exports.existsSync()) return [];
    return exports.listSync().whereType<File>().toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
  }

  static Future<void> shareFile(File f, {String? text, String? mime}) =>
      SharePlus.instance.share(ShareParams(
        files: [XFile(f.path, mimeType: mime)],
        text: text,
      ));

  static Future<void> shareText(String text) =>
      SharePlus.instance.share(ShareParams(text: text));

  /// Opens WhatsApp with [text], to [phone] when given (any format).
  static Future<bool> whatsapp(String text, {String? phone}) async {
    var digits = (phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('0')) digits = '92${digits.substring(1)}';
    final uri = Uri.parse(
        'https://wa.me/${digits.isEmpty ? '' : digits}?text=${Uri.encodeComponent(text)}');
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
