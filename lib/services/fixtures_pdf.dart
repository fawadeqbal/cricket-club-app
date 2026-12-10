import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/models.dart';
import '../tournament/bracket.dart';
import '../tournament/stages.dart';

final _dark = PdfColor.fromInt(0xFF0B3D2E);
final _green = PdfColor.fromInt(0xFF157A5C);
final _shade = PdfColor.fromInt(0xFFEFF7F3);
final _line = PdfColor.fromInt(0xFFD9E1DC);
final _muted = PdfColor.fromInt(0xFF53625C);
final _gold = PdfColor.fromInt(0xFFF6C453);
final _ink = PdfColor.fromInt(0xFF13201B);

/// Text the built-in PDF fonts can draw: common punctuation is swapped for
/// plain ASCII and anything else outside Latin-1 becomes "?".
String pdfSafe(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r <= 0xFF) {
      b.writeCharCode(r);
      continue;
    }
    b.write(switch (r) {
      0x2013 || 0x2014 || 0x2212 => '-',
      0x2018 || 0x2019 => "'",
      0x201C || 0x201D => '"',
      0x2026 => '...',
      0x2192 => '>',
      _ => '?',
    });
  }
  return b.toString();
}

String _formatName(String f) => switch (f) {
      'knockout' => 'Single knockout',
      'double_knockout' => 'Double knockout',
      'league' => 'League',
      'double_league' => 'Double league',
      'groups_knockout' => 'Groups + knockouts',
      'ipl' => 'League + IPL playoffs',
      'super' => 'Groups + Super league',
      _ => 'Custom',
    };

/// The tournament's fixtures as an A4 PDF to print or share: a header band,
/// the stages in order, the teams by group, then every match day by day
/// (time, stage, teams or where they come from, ground, result) and the
/// matches with no date yet.
Future<Uint8List> buildFixturesPdf(Tournament t, {required String organiser, DateTime? now}) async {
  final made = now ?? DateTime.now();
  final doc = pw.Document(title: pdfSafe('${t.name} fixtures'), author: pdfSafe(organiser));
  final stages = stagesOf(t);
  final dated = [for (final f in t.fixtures) if (!f.noDate) f]..sort((a, b) {
      final c = a.startsAt.compareTo(b.startsAt);
      return c != 0 ? c : t.fixtures.indexOf(a).compareTo(t.fixtures.indexOf(b));
    });
  final undated = [for (final f in t.fixtures) if (f.noDate) f];
  final played = t.fixtures.where((f) => f.status == 'done').length;
  String range() {
    if (dated.isEmpty) return DateFormat('d MMM y').format(t.startsOn);
    final a = dated.first.startsAt, b = dated.last.startsAt;
    if (a.year == b.year && a.month == b.month && a.day == b.day) return DateFormat('EEE d MMM y').format(a);
    return '${DateFormat(a.year == b.year ? 'd MMM' : 'd MMM y').format(a)} - ${DateFormat('d MMM y').format(b)}';
  }

  String side(Fixture f, String s) {
    final id = s == 'A' ? f.teamA : f.teamB;
    final src = s == 'A' ? f.srcA : f.srcB;
    if (id.isNotEmpty) return t.teamName(id);
    if (src.isNotEmpty) return describeSource(t, src);
    return 'TBD';
  }

  String score(int r, int w, int balls) => '$r/$w (${balls ~/ 6}${balls % 6 == 0 ? '' : '.${balls % 6}'})';

  pw.Widget text(String s, {double size = 9, bool bold = false, PdfColor? color, bool italic = false}) => pw.Text(
        pdfSafe(s),
        style: pw.TextStyle(
          fontSize: size,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontStyle: italic ? pw.FontStyle.italic : pw.FontStyle.normal,
          color: color ?? _ink,
        ),
      );

  // ------------------------------------------------------------- header
  final header = pw.Container(
    padding: const pw.EdgeInsets.fromLTRB(18, 16, 18, 16),
    decoration: pw.BoxDecoration(color: _dark, borderRadius: pw.BorderRadius.circular(8)),
    child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          text('FIXTURES & RESULTS', size: 8.5, bold: true, color: _gold),
          pw.SizedBox(height: 4),
          text(t.name, size: 22, bold: true, color: PdfColors.white),
          pw.SizedBox(height: 4),
          text(
              [
                if (organiser.isNotEmpty) 'Organised by $organiser',
                _formatName(t.format),
                '${t.teams.length} teams',
                '${t.overs} overs, ${t.ballType == 'tape' ? 'tape ball' : 'hard ball'}',
              ].join('  ·  '),
              size: 9.5,
              color: PdfColor.fromInt(0xFFCFE3DA)),
        ]),
      ),
      pw.SizedBox(width: 12),
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        text(range(), size: 11, bold: true, color: PdfColors.white),
        pw.SizedBox(height: 2),
        text('${t.fixtures.length} matches · $played played', size: 9, color: PdfColor.fromInt(0xFFCFE3DA)),
      ]),
    ]),
  );

  // -------------------------------------------------------- champion
  final champ = champion(t), runner = runnerUp(t), third = thirdPlace(t);
  final champBox = champ == null
      ? null
      : pw.Container(
          margin: const pw.EdgeInsets.only(top: 10),
          padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: pw.BoxDecoration(
            color: PdfColor.fromInt(0xFFFFF8E8),
            border: pw.Border.all(color: _gold, width: 1.2),
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: pw.Row(children: [
            text('CHAMPION  ', size: 9, bold: true, color: _green),
            text(t.teamName(champ), size: 13, bold: true),
            if (runner != null) text('     Runner up: ${t.teamName(runner)}', size: 10, color: _muted),
            if (third != null) text('     3rd: ${t.teamName(third)}', size: 10, color: _muted),
          ]),
        );

  // ---------------------------------------------------------- stage flow
  String stageDates(StageInfo st) {
    final ds = [for (final f in st.fixtures) if (!f.noDate) f.startsAt]..sort();
    if (ds.isEmpty) return st.fixtures.isEmpty ? 'no matches yet' : 'date not set';
    final a = ds.first, b = ds.last;
    if (a.year == b.year && a.month == b.month && a.day == b.day) return DateFormat('d MMM').format(a);
    return '${DateFormat('d MMM').format(a)} - ${DateFormat('d MMM').format(b)}';
  }

  final flow = stages.isEmpty
      ? null
      : pw.Wrap(spacing: 4, runSpacing: 6, crossAxisAlignment: pw.WrapCrossAlignment.center, children: [
          for (final (i, st) in stages.indexed) ...[
            if (i > 0) text('>', size: 11, bold: true, color: _green),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: pw.BoxDecoration(
                color: st.fixtures.any((f) => f.stage == 'final') ? PdfColor.fromInt(0xFFFFF8E8) : _shade,
                border: pw.Border.all(color: st.fixtures.any((f) => f.stage == 'final') ? _gold : _line),
                borderRadius: pw.BorderRadius.circular(5),
              ),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                text(st.name, size: 9.5, bold: true),
                text('${st.fixtures.length} ${st.fixtures.length == 1 ? 'match' : 'matches'} · ${stageDates(st)}',
                    size: 7.5, color: _muted),
              ]),
            ),
          ],
        ]);

  // --------------------------------------------------------------- teams
  final grouped = t.groups.length > 1;
  pw.Widget teamBox(String title, List<TournamentTeam> ts) => pw.Container(
        width: grouped ? 128 : double.infinity,
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _line), borderRadius: pw.BorderRadius.circular(5)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          text(title.toUpperCase(), size: 8, bold: true, color: _green),
          pw.SizedBox(height: 4),
          if (grouped)
            for (final (i, tm) in ts.indexed) text('${i + 1}. ${tm.name}', size: 9)
          else
            pw.Wrap(spacing: 14, runSpacing: 3, children: [
              for (final (i, tm) in ts.indexed) pw.SizedBox(width: 118, child: text('${i + 1}. ${tm.name}', size: 9)),
            ]),
        ]),
      );
  final teams = t.teams.isEmpty
      ? null
      : grouped
          ? pw.Wrap(spacing: 8, runSpacing: 8, children: [
              for (final g in t.groups) teamBox('Group $g', t.teams.where((x) => x.group == g).toList()),
            ])
          : teamBox('Teams', t.teams);

  // ------------------------------------------------------------ schedule
  pw.Widget sectionTitle(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
        child: pw.Row(children: [
          pw.Container(width: 4, height: 12, color: _green),
          pw.SizedBox(width: 6),
          text(s.toUpperCase(), size: 10, bold: true, color: _dark),
        ]),
      );

  pw.Widget dayTable(String title, List<Fixture> fs) {
    final head = ['Time', 'Stage', 'Match', 'Ground', 'Result'];
    pw.Widget cell(pw.Widget child, {bool right = false}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: pw.Align(alignment: right ? pw.Alignment.centerRight : pw.Alignment.centerLeft, child: child),
        );
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Container(
        margin: const pw.EdgeInsets.only(top: 10),
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: pw.BoxDecoration(color: _green, borderRadius: const pw.BorderRadius.vertical(top: pw.Radius.circular(5))),
        child: pw.Row(children: [
          pw.Expanded(child: text(title, size: 9.5, bold: true, color: PdfColors.white)),
          text('${fs.length} ${fs.length == 1 ? 'match' : 'matches'}', size: 8.5, color: PdfColor.fromInt(0xFFDCEFE6)),
        ]),
      ),
      pw.Table(
        border: pw.TableBorder(
          horizontalInside: pw.BorderSide(color: _line, width: .5),
          bottom: pw.BorderSide(color: _line, width: .5),
          left: pw.BorderSide(color: _line, width: .5),
          right: pw.BorderSide(color: _line, width: .5),
        ),
        columnWidths: const {
          0: pw.FixedColumnWidth(48),
          1: pw.FixedColumnWidth(86),
          2: pw.FlexColumnWidth(3),
          3: pw.FixedColumnWidth(78),
          4: pw.FlexColumnWidth(2.2),
        },
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(color: _shade),
            children: [for (final h in head) cell(text(h, size: 7.5, bold: true, color: _muted))],
          ),
          for (final f in fs)
            pw.TableRow(
              verticalAlignment: pw.TableCellVerticalAlignment.middle,
              children: [
                cell(text(f.noDate ? '-' : DateFormat('h:mm a').format(f.startsAt), size: 8.5, bold: true)),
                cell(text(fixtureTitle(t, f), size: 8.5, color: f.stage == 'final' ? _green : _ink, bold: f.stage == 'final')),
                cell(pw.RichText(
                  text: pw.TextSpan(children: [
                    pw.TextSpan(
                        text: pdfSafe(side(f, 'A')),
                        style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: f.teamA.isEmpty ? pw.FontWeight.normal : pw.FontWeight.bold,
                            fontStyle: f.teamA.isEmpty ? pw.FontStyle.italic : pw.FontStyle.normal,
                            color: f.teamA.isEmpty ? _muted : _ink)),
                    pw.TextSpan(text: '  v  ', style: pw.TextStyle(fontSize: 8, color: _muted)),
                    pw.TextSpan(
                        text: pdfSafe(side(f, 'B')),
                        style: pw.TextStyle(
                            fontSize: 9,
                            fontWeight: f.teamB.isEmpty ? pw.FontWeight.normal : pw.FontWeight.bold,
                            fontStyle: f.teamB.isEmpty ? pw.FontStyle.italic : pw.FontStyle.normal,
                            color: f.teamB.isEmpty ? _muted : _ink)),
                  ]),
                )),
                cell(text(f.ground.isEmpty ? '-' : f.ground, size: 8.5, color: _muted)),
                cell(f.status != 'done'
                    ? text(f.status == 'live' ? 'Live' : '', size: 8.5, color: _muted)
                    : pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                        text(
                            f.winner == 'nr'
                                ? 'No result'
                                : f.winner == 'tie'
                                    ? 'Tied'
                                    : '${t.teamName(f.winner ?? '')} won',
                            size: 8.5,
                            bold: true,
                            color: _green),
                        if (f.winner != 'nr' && (f.aBalls > 0 || f.bBalls > 0 || f.aRuns > 0 || f.bRuns > 0))
                          text('${score(f.aRuns, f.aWkts, f.aBalls)} v ${score(f.bRuns, f.bWkts, f.bBalls)}',
                              size: 7.5, color: _muted),
                      ])),
              ],
            ),
        ],
      ),
    ]);
  }

  final byDay = <DateTime, List<Fixture>>{};
  for (final f in dated) {
    byDay.putIfAbsent(DateTime(f.startsAt.year, f.startsAt.month, f.startsAt.day), () => []).add(f);
  }

  final body = <pw.Widget>[
    header,
    ?champBox,
    if (flow != null) ...[sectionTitle('Stages'), flow],
    if (teams != null) ...[sectionTitle('Teams'), teams],
    sectionTitle('Schedule'),
    if (t.fixtures.isEmpty)
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 12),
        child: text('No matches yet. Matches show here as they are added.', size: 10, color: _muted),
      ),
    for (final e in byDay.entries) dayTable(DateFormat('EEEE d MMMM y').format(e.key), e.value),
    if (undated.isNotEmpty) dayTable('Date not set', undated),
  ];

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(28, 26, 28, 26),
    header: (c) => c.pageNumber == 1
        ? pw.SizedBox()
        : pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 6),
            margin: const pw.EdgeInsets.only(bottom: 4),
            decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: _line))),
            child: pw.Row(children: [
              pw.Expanded(child: text(t.name, size: 10, bold: true, color: _dark)),
              text('Fixtures & results', size: 9, color: _muted),
            ]),
          ),
    footer: (c) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 8),
      child: pw.Row(children: [
        pw.Expanded(
          child: text('Updated ${DateFormat('d MMM y, h:mm a').format(made)} · Cricket Club Manager', size: 7.5, color: _muted),
        ),
        text('Page ${c.pageNumber} of ${c.pagesCount}', size: 7.5, color: _muted),
      ]),
    ),
    build: (_) => body,
  ));
  return doc.save();
}
