import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Paywall. Payment through Google Play Billing is not wired yet: the
/// button starts the 14-day trial described in the scope.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key});
  @override
  State<ProScreen> createState() => _ProScreenState();
}

class _ProScreenState extends State<ProScreen> {
  int plan = 0;
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    Widget feature(String k) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            const Icon(Icons.check_circle, color: C.g600, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(context.tr(k), style: T.body)),
          ]),
        );
    Widget option(int i, String title, String? sub) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AppCard(
            borderColor: plan == i ? C.g700 : C.line,
            onTap: () => setState(() => plan = i),
            child: Row(children: [
              Icon(plan == i ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: plan == i ? C.g700 : C.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: T.title),
                  if (sub != null) Text(sub, style: T.sub),
                ]),
              ),
            ]),
          ),
        );
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: C.ink,
        leading: const CloseButton(),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: [
        const Align(alignment: AlignmentDirectional.centerStart, child: StatusBadge.pro()),
        const SizedBox(height: 12),
        Text(context.tr('pro_title'), style: T.grotesk(26, 700, C.ink)),
        const SizedBox(height: 16),
        for (final k in ['pro_f1', 'pro_f2', 'pro_f3', 'pro_f4', 'pro_f5']) feature(k),
        const SizedBox(height: 20),
        option(0, context.tr('yearly'), context.tr('yearly_sub')),
        option(1, context.tr('monthly'), null),
        const SizedBox(height: 8),
        if (s.isPro)
          InfoBanner(context.tr('pro_active'), kind: BannerKind.ok)
        else
          FilledButton(
            onPressed: () async {
              await s.startTrial();
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(context.tr('start_trial')),
          ),
        const SizedBox(height: 8),
        Text(context.tr('billing_note'), style: T.help, textAlign: TextAlign.center),
      ]),
    );
  }
}
