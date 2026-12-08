import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../l10n/strings.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

class ExportsScreen extends StatelessWidget {
  const ExportsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('exports'))),
      body: FutureBuilder<List<File>>(
        future: ExportService.history(),
        builder: (context, snap) {
          final files = snap.data ?? [];
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(color: C.g700));
          }
          if (files.isEmpty) {
            return EmptyState(icon: Icons.download_outlined, title: context.tr('exports'), subtitle: context.tr('pdf_sub'));
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            ListGroup(children: [
              for (final f in files)
                ListRow(
                  leading: IconCircle(f.path.endsWith('.pdf')
                      ? Icons.picture_as_pdf_outlined
                      : f.path.endsWith('.png')
                          ? Icons.image_outlined
                          : Icons.table_chart_outlined),
                  title: f.uri.pathSegments.last,
                  subtitle:
                      '${DateFormat.yMMMd().add_jm().format(f.lastModifiedSync())} · ${(f.lengthSync() / 1024).toStringAsFixed(0)} KB',
                  trailing: const Icon(Icons.share, color: C.g700),
                  onTap: () => ExportService.shareFile(f),
                ),
            ]),
          ]);
        },
      ),
    );
  }
}
