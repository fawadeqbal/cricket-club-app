import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../screens/more/pro_screen.dart';
import '../theme/tokens.dart';
import 'ds.dart';

/// Returns true when the club's plan has [feature] (a plan column such as
/// live_stream or exports), or has Pro when no feature is named. Otherwise
/// shows Pro (trial and paying) and returns whether the club has it now.
Future<bool> requirePro(BuildContext context, [String? feature]) async {
  final s = context.read<AppState>();
  bool ok() => feature == null ? s.isPro : s.can(feature);
  if (ok()) return true;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen()));
  return ok();
}

/// Stands in for a Pro screen or tab on the Free plan.
class ProLocked extends StatelessWidget {
  final String? title;
  const ProLocked({super.key, this.title});
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const StatusBadge.pro(),
            const SizedBox(height: 12),
            const Icon(Icons.lock_outline, size: 40, color: C.muted),
            const SizedBox(height: 12),
            Text(title ?? context.tr('pro_locked_title'), style: T.title, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(context.tr('pro_locked_body'), style: T.sub, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ProScreen())),
              child: Text(context.tr('pro_see')),
            ),
          ]),
        ),
      );
}
