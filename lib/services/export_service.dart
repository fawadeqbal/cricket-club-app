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
import '../widgets/ds.dart';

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
            'Monthly fee' => (c.$1 + e.amount, c.$2, c.$3),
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

  static Future<Uint8List> scorecardPdf(MatchRecord m) async {
    final doc = pw.Document(title: '${m.teamA} v ${m.teamB}');
    final widgets = <pw.Widget>[
      pw.Text('${m.teamA} v ${m.teamB}',
          style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _dark)),
      pw.Text('${m.format} · ${m.ground} · ${DateFormat.yMMMd().format(m.startsAt)}'),
      if (m.result.isNotEmpty)
        pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Text(m.result, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
    ];
    for (var n = 0; n < m.innings.length; n++) {
      final i = m.inningsAt(n);
      final side = m.battingSide(n);
      widgets.add(pw.Container(
        width: double.infinity,
        color: _dark,
        margin: const pw.EdgeInsets.only(top: 16, bottom: 4),
        padding: const pw.EdgeInsets.all(6),
        child: pw.Text('${m.team(side)} ${i.score}/${i.wickets} (${i.oversText} ov)',
            style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold)),
      ));
      widgets.add(pw.TableHelper.fromTextArray(
        headers: ['Batter', '', 'R', 'B', '4s', '6s', 'SR'],
        data: [
          for (final id in i.battingOrder)
            () {
              final c = i.batters[id]!;
              return [
                m.playerName(id),
                dismissalText(c, m.playerName),
                '${c.runs}',
                '${c.balls}',
                '${c.fours}',
                '${c.sixes}',
                c.strikeRate.toStringAsFixed(2)
              ];
            }()
        ],
        headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold),
        headerDecoration: pw.BoxDecoration(color: _green),
        oddRowDecoration: pw.BoxDecoration(color: _shade),
        cellStyle: const pw.TextStyle(fontSize: 9),
        border: null,
      ));
      widgets.add(pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 4),
        child: pw.Text('Extras ${i.extras.total} (${i.extras}) · '
            'Total ${i.score}/${i.wickets} (${i.oversText} ov, RR ${i.runRate.toStringAsFixed(2)})'),
      ));
      widgets.add(pw.TableHelper.fromTextArray(
        headers: ['Bowler', 'O', 'M', 'R', 'W', 'NB', 'WD', 'Econ'],
        data: [
          for (final id in i.bowlingOrder)
            () {
              final b = i.bowlers[id]!;
              return [
                m.playerName(id),
                b.overs(i.rules.ballsPerOver),
                '${b.maidens}',
                '${b.runs}',
                '${b.wickets}',
                '${b.noBalls}',
                '${b.wides}',
                b.economy(i.rules.ballsPerOver).toStringAsFixed(2)
              ];
            }()
        ],
        headerStyle: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold),
        headerDecoration: pw.BoxDecoration(color: _green),
        oddRowDecoration: pw.BoxDecoration(color: _shade),
        cellStyle: const pw.TextStyle(fontSize: 9),
        border: null,
      ));
      if (i.fow.isNotEmpty) {
        widgets.add(pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4),
          child: pw.Text('Fall of wickets: ${i.fow.map((f) {
            final bpo = i.rules.ballsPerOver;
            return '${f.wicket}-${f.score} (${m.playerName(f.player)}, ${f.legalBalls ~/ bpo}.${f.legalBalls % bpo} ov)';
          }).join(', ')}'),
        ));
      }
    }
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => widgets,
    ));
    return doc.save();
  }

  static Future<Uint8List> widgetPng(GlobalKey key) async {
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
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
