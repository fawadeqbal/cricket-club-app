import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';

class StatementScreen extends StatefulWidget {
  const StatementScreen({super.key});
  @override
  State<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends State<StatementScreen> {
  int range = 0;
  final cardKey = GlobalKey();

  (DateTime, DateTime) _range() {
    final n = DateTime.now();
    switch (range) {
      case 1:
        final start = n.month >= 9 ? DateTime(n.year, 9, 1) : DateTime(n.year - 1, 9, 1);
        return (start, DateTime(n.year, n.month + 1, 1));
      case 2:
        return (DateTime(2000), DateTime(n.year, n.month + 1, 1));
      default:
        return (DateTime(n.year, n.month, 1), DateTime(n.year, n.month + 1, 1));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final (from, to) = _range();
    final d = StatementData.build(s, from, to);

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('club_statement'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Segmented(
            options: [context.tr('this_month'), context.tr('season'), context.tr('all_time')],
            index: range,
            onChanged: (i) async {
              if (i != 0 && !await requirePro(context, 'exports')) return;
              setState(() => range = i);
            },
          ),
        ),
        RepaintBoundary(
          key: cardKey,
          child: Container(
            color: C.ground,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${d.club} · ${d.period}', style: T.sub),
                const SizedBox(height: 10),
                Row(children: [
                  _stat(context.tr('opening'), pkr(d.opening), C.ink),
                  _stat(context.tr('in'), '+${pkr(d.totalIn)}', C.success),
                  _stat(context.tr('out'), '−${pkr(d.totalOut)}', C.danger),
                  _stat(context.tr('closing'), pkr(d.closing), C.ink),
                ]),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SectionBand(context.tr('in_by_member')),
        DsTable(
          header: [context.tr('member'), 'Fees', 'Match', context.tr('total')],
          flex: const [3, 2, 2, 2],
          rows: [
            for (final e in d.byMember.entries)
              [e.key, pkr(e.value.$1), pkr(e.value.$2), pkr(e.value.$1 + e.value.$2 + e.value.$3)]
          ],
        ),
        SectionBand(context.tr('in_by_supporter')),
        DsTable(
          header: [context.tr('name'), context.tr('total')],
          rows: [for (final e in d.supporters.entries) [e.key, pkr(e.value)]],
        ),
        SectionBand(context.tr('out_by_category')),
        DsTable(
          header: [context.tr('category'), context.tr('total')],
          rows: [for (final e in d.outByCategory.entries) [e.key, pkr(e.value)]],
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Text('PDF'),
                  if (!s.can('exports')) ...[const SizedBox(width: 6), const ProTag(feature: 'exports')],
                ]),
                onPressed: () => showAppSheet(context, ExportSheet(data: d, cardKey: cardKey)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                icon: const Icon(Icons.share),
                label: Text(context.tr('share_summary')),
                onPressed: () => showAppSheet(context, ExportSheet(data: d, cardKey: cardKey)),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _stat(String k, String v, Color c) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: T.inter(12, 500, C.muted)),
          FittedBox(fit: BoxFit.scaleDown, child: Text(v, style: T.grotesk(16, 700, c))),
        ]),
      );
}

/// Export and send options: WhatsApp, other apps, PDF, PNG, Excel.
class ExportSheet extends StatefulWidget {
  final StatementData data;
  final GlobalKey cardKey;
  const ExportSheet({super.key, required this.data, required this.cardKey});
  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  bool busy = false;

  String get _base =>
      '${widget.data.club.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}_${widget.data.period.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}';

  Future<void> _run(Future<void> Function() f, {bool pro = false}) async {
    if (pro && !await requirePro(context, 'exports')) return;
    setState(() => busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, '${context.trr('export_failed')}: $e');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final d = widget.data;
    Widget item(IconData icon, String title, String sub, VoidCallback onTap, {bool pro = false}) =>
        ListRow(
          leading: IconCircle(icon),
          title: title,
          subtitle: sub,
          trailing: pro && !s.can('exports') ? const ProTag(feature: 'exports') : const Icon(Icons.chevron_right, color: C.muted),
          onTap: busy ? null : onTap,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('export_send'), style: T.h2),
        Text('${d.club} · ${d.period}', style: T.sub),
        const SizedBox(height: 12),
        if (busy) ...[
          const LinearProgressIndicator(color: C.g600, backgroundColor: C.g100),
          const SizedBox(height: 8),
          Text(context.tr('exporting'), style: T.sub),
          const SizedBox(height: 8),
        ],
        ListGroup(children: [
          item(Icons.chat, context.tr('send_whatsapp'), context.tr('send_whatsapp_sub'),
              () => _run(() => ExportService.whatsapp(d.summaryText()))),
          item(Icons.share, context.tr('share_apps'), context.tr('share_apps_sub'),
              () => _run(() => ExportService.shareText(d.summaryText()))),
        ]),
        const SizedBox(height: 12),
        SectionLabel(context.tr('download')),
        const SizedBox(height: 8),
        ListGroup(children: [
          item(Icons.picture_as_pdf_outlined, context.tr('pdf_doc'), context.tr('pdf_sub'),
              () => _run(() async {
                    final f = await ExportService.save(await ExportService.statementPdf(d), '$_base.pdf');
                    await ExportService.shareFile(f, mime: 'application/pdf');
                  }, pro: true),
              pro: true),
          item(Icons.image_outlined, context.tr('png_img'), context.tr('png_sub'),
              () => _run(() async {
                    final f = await ExportService.save(
                        await ExportService.widgetPng(widget.cardKey), '$_base.png');
                    await ExportService.shareFile(f, mime: 'image/png');
                  }, pro: true),
              pro: true),
          item(Icons.table_chart_outlined, context.tr('excel'), context.tr('excel_sub'),
              () => _run(() async {
                    final f = await ExportService.save(ExportService.statementXlsx(d), '$_base.xlsx');
                    await ExportService.shareFile(f,
                        mime: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
                  }, pro: true),
              pro: true),
        ]),
      ]),
    );
  }
}
