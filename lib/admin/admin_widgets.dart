import 'package:flutter/material.dart';

import '../theme/tokens.dart';
import '../widgets/ds.dart';

/// KPI tile: label, hero number, optional sub line.
class StatTile extends StatelessWidget {
  final String label, value;
  final String? sub;
  final Color? subColor;
  const StatTile({super.key, required this.label, required this.value, this.sub, this.subColor});
  @override
  Widget build(BuildContext context) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          SectionLabel(label),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: T.grotesk(28, 700, C.ink)),
          ),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(sub!, style: T.inter(12, 500, subColor ?? C.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
          ],
        ]),
      );
}

/// Single-series column chart: one hue, 2px gaps, rounded data ends on a
/// baseline, hover tooltip per bar, labels only on the latest and peak bar.
class ColumnChart extends StatelessWidget {
  final List<String> labels;
  final List<num> values;
  final String Function(num) format;
  final double height;
  const ColumnChart({
    super.key,
    required this.labels,
    required this.values,
    required this.format,
    this.height = 180,
  });

  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<num>(0, (a, b) => b > a ? b : a);
    final peak = values.indexOf(maxV);
    return SizedBox(
      height: height + 40,
      child: Column(children: [
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: Tooltip(
                  message: '${labels[i]}: ${format(values[i])}',
                  waitDuration: Duration.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1), // 2px gap between bars
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (i == values.length - 1 || i == peak)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(format(values[i]), style: T.inter(11, 600, C.ink))),
                        ),
                      Container(
                        height: maxV == 0 ? 0 : (values[i] / maxV) * (height - 24),
                        constraints: const BoxConstraints(maxWidth: 36),
                        decoration: const BoxDecoration(
                          color: C.g600,
                          borderRadius: BorderRadius.vertical(top: Radius.circular(4)),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
        Container(height: 1, color: C.line),
        const SizedBox(height: 6),
        Row(children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Text(
                // Every other label on dense axes.
                labels.length > 8 && i.isOdd && i != labels.length - 1 ? '' : labels[i],
                textAlign: TextAlign.center,
                style: T.inter(11, 400, C.muted),
                maxLines: 1,
                overflow: TextOverflow.clip,
              ),
            ),
        ]),
      ]),
    );
  }
}

class PanelCard extends StatelessWidget {
  final String title;
  final Widget child;
  final Widget? action;
  const PanelCard({super.key, required this.title, required this.child, this.action});
  @override
  Widget build(BuildContext context) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(title, style: T.h2)),
            ?action,
          ]),
          const SizedBox(height: 12),
          child,
        ]),
      );
}

/// Responsive grid of equal-width tiles.
class TileGrid extends StatelessWidget {
  final List<Widget> children;
  final double minWidth;
  const TileGrid({super.key, required this.children, this.minWidth = 220});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = (c.maxWidth / minWidth).floor().clamp(1, 6);
        final w = (c.maxWidth - (cols - 1) * 12) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final ch in children) SizedBox(width: w, child: ch),
        ]);
      });
}

BadgeKind planBadge(String label) => switch (label) {
      'Pro' => BadgeKind.pro,
      'Trial' => BadgeKind.due,
      _ => BadgeKind.voided,
    };

String compactPkr(num v) {
  if (v >= 10000000) return '${(v / 10000000).toStringAsFixed(1)} Cr';
  if (v >= 100000) return '${(v / 100000).toStringAsFixed(1)} Lac';
  if (v >= 1000) return '${(v / 1000).toStringAsFixed(v >= 10000 ? 0 : 1)}k';
  return '$v';
}
