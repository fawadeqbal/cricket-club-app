import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../tournament/schedule.dart';
import '../../widgets/ds.dart';

/// Matches a day (1 to 8), a start time for each, and days off. Changing
/// the count fills in the usual times for it; each time can then be moved.
class MatchDaysEditor extends StatelessWidget {
  final MatchSchedule value;
  final ValueChanged<MatchSchedule> onChanged;

  /// Grounds typed in: each time runs on every ground.
  final int grounds;
  const MatchDaysEditor({super.key, required this.value, required this.onChanged, this.grounds = 0});

  Future<void> _pickTime(BuildContext context, int i) async {
    final m = value.times[i];
    final v = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
    );
    if (v == null) return;
    onChanged(value.withTime(i, v.hour * 60 + v.minute));
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    String clock(int m) => clockText(lang, DateTime(2000, 1, 1, m ~/ 60, m % 60));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldBlock(
          label: context.tr('md_per_day'),
          child: ChoiceChips<int>(
            key: const ValueKey('md_per_day'),
            options: [for (var n = 1; n <= MatchSchedule.most; n++) (n, '$n')],
            value: value.perDay,
            onChanged: (n) {
              if (n != value.perDay) onChanged(value.withPerDay(n));
            },
          ),
        ),
        const SizedBox(height: 14),
        FieldBlock(
          label: context.tr('md_times'),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < value.times.length; i++)
                _TimeBox(
                  key: ValueKey('md_time_$i'),
                  label: context.tr('md_match_n', {'n': i + 1}),
                  time: clock(value.times[i]),
                  onTap: () => _pickTime(context, i),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            grounds > 1
                ? '${context.tr('md_times_help')} ${context.tr('md_grounds_note', {'n': value.perDay * grounds, 'g': grounds})}'
                : context.tr('md_times_help'),
            style: T.help,
          ),
        ),
        const SizedBox(height: 14),
        FieldBlock(
          label: context.tr('md_rest'),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var d = 1; d <= 7; d++)
                AppChip(
                  key: ValueKey('md_rest_$d'),
                  label: context.tr('wd_$d'),
                  selected: value.rest.contains(d),
                  icon: value.rest.contains(d) ? const Icon(Icons.block, size: 16, color: Colors.white) : null,
                  onTap: () {
                    final r = {...value.rest};
                    if (!r.remove(d)) r.add(d);
                    // At least one day has to stay a match day.
                    if (r.length < 7) onChanged(value.withRest(r));
                  },
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(context.tr('md_rest_help'), style: T.help),
        ),
      ],
    );
  }
}

/// One start time: "Match 1" over "10:00 AM", tap to change.
class _TimeBox extends StatelessWidget {
  final String label, time;
  final VoidCallback onTap;
  const _TimeBox({super.key, required this.label, required this.time, required this.onTap});
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: C.inputBorder, width: 1.5),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minWidth: 104),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.schedule, size: 18, color: C.g700),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: T.inter(11.5, 600, C.muted)),
                Text(time, style: T.inter(15, 700, C.ink)),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
