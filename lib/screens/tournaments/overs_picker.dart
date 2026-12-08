import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Overs per side: a dropdown of common lengths plus "Custom", which shows a
/// number box (1 to 50).
class OversPicker extends StatefulWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const OversPicker({super.key, required this.value, required this.onChanged});

  static const common = [5, 6, 8, 10, 12, 15, 20, 50];

  @override
  State<OversPicker> createState() => _OversPickerState();
}

class _OversPickerState extends State<OversPicker> {
  late bool custom = !OversPicker.common.contains(widget.value);
  late final ctrl = TextEditingController(text: '${widget.value}');

  String _label(BuildContext context, int o) => switch (o) {
        10 => '10 (T10)',
        20 => '20 (T20)',
        50 => '50 (one day)',
        _ => '$o',
      };

  @override
  Widget build(BuildContext context) {
    return FieldBlock(
      label: context.tr('overs_per_side'),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 3,
          child: DropdownButtonFormField<int>(
            initialValue: custom ? -1 : widget.value,
            isExpanded: true,
            items: [
              for (final o in OversPicker.common)
                DropdownMenuItem(value: o, child: Text(_label(context, o))),
              DropdownMenuItem(value: -1, child: Text(context.tr('custom_overs'))),
            ],
            onChanged: (v) {
              if (v == null) return;
              setState(() => custom = v == -1);
              if (v != -1) {
                ctrl.text = '$v';
                widget.onChanged(v);
              } else {
                widget.onChanged(int.tryParse(ctrl.text) ?? widget.value);
              }
            },
          ),
        ),
        if (custom) ...[
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
              decoration: InputDecoration(suffixText: context.tr('ov'), helperText: '1–50', helperStyle: T.help),
              onChanged: (t) {
                final n = int.tryParse(t);
                if (n != null) widget.onChanged(n);
              },
            ),
          ),
        ],
      ]),
    );
  }
}
