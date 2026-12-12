import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../theme/tokens.dart';
import 'ds.dart';
import 'motion.dart';

/// Says plainly when changes are waiting on this phone ("Offline, 3
/// changes will sync") and, once they reach the server, shows a green
/// "Synced" tick for a moment before it goes away.
class SyncBanner extends StatefulWidget {
  const SyncBanner({super.key});
  @override
  State<SyncBanner> createState() => _SyncBannerState();
}

class _SyncBannerState extends State<SyncBanner> {
  bool _wasOffline = false;
  bool _justSynced = false;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final offline = s.offline;
    if (_wasOffline && !offline && !_justSynced) {
      _justSynced = true;
      _hide?.cancel();
      _hide = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _justSynced = false);
      });
    }
    if (offline) _justSynced = false;
    _wasOffline = offline;
    final n = s.repo?.pending ?? 0;
    final Widget child;
    if (offline) {
      child = InfoBanner(
        key: const ValueKey('offline'),
        n > 0 ? context.tr('sync_waiting', {'n': n}) : context.tr('offline'),
        action: TextButton(onPressed: s.syncNow, child: Text(context.tr('retry'))),
      );
    } else if (_justSynced) {
      child = Container(
        key: const ValueKey('synced'),
        color: const Color(0xFFF3FBF6),
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(children: [
          Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(color: C.success, shape: BoxShape.circle),
            child: const Icon(Icons.check, color: Colors.white, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(context.tr('synced'), style: T.inter(14, 600, C.ink))),
        ]),
      );
    } else {
      child = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }
    return AnimatedSize(
      duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 220),
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(duration: const Duration(milliseconds: 200), child: child),
    );
  }
}
