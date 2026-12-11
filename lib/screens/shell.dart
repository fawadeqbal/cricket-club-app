import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../widgets/touch.dart';
import 'home/home_screen.dart';
import 'matches/matches_screen.dart';
import 'money/ledger_screen.dart';
import 'more/more_screen.dart';
import 'more/security_screen.dart';
import 'tournaments/tournaments_screen.dart';

/// Bottom navigation with five tabs: Home, Money, Matches, Tournaments, More.
class Shell extends StatefulWidget {
  const Shell({super.key});
  static void go(BuildContext context, int tab) =>
      context.findAncestorStateOfType<_ShellState>()?.go(tab);
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int index = 0;

  /// One scroll position per tab, so a tap on the tab already open takes
  /// its list back to the top, like every big app does.
  final _scroll = List.generate(5, (_) => ScrollController());

  void go(int i) => setState(() => index = i);

  void _tab(int i) {
    Haptic.tick();
    if (i != index) return go(i);
    final c = _scroll[i];
    for (final p in c.positions) {
      if (p.pixels > 0) p.animateTo(0, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    for (final c in _scroll) {
      c.dispose();
    }
    super.dispose();
  }

  /// Devices already asked about while the app is open, so "Was this you?"
  /// comes once per device even if the sheet is closed without an answer.
  final _asked = <String>{};
  bool _asking = false;

  void _maybeAsk(AppState s) {
    if (_asking || !s.signInAlertsOn) return;
    final next = s.signInAlerts.where((d) => !_asked.contains(d.id)).firstOrNull;
    if (next == null) return;
    _asking = true;
    _asked.add(next.id);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await askWasThisYou(context, next);
      _asking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    _maybeAsk(context.watch<AppState>());
    return Scaffold(
      body: IndexedStack(index: index, children: [
        for (final (i, tab) in const [
          HomeScreen(),
          LedgerScreen(),
          MatchesScreen(),
          TournamentsScreen(),
          MoreScreen(),
        ].indexed)
          PrimaryScrollController(controller: _scroll[i], child: tab),
      ]),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFFD9E1DC)))),
        // Five tabs leave about 82dp each, so a larger phone font would
        // break "Tournaments" over two lines. The labels keep their size;
        // the icons carry the meaning for anyone who needs bigger text.
        child: MediaQuery.withNoTextScaling(
          child: NavigationBar(
            selectedIndex: index,
            onDestinationSelected: _tab,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: [
              NavigationDestination(
                  icon: const Icon(Icons.home_outlined),
                  selectedIcon: const Icon(Icons.home),
                  label: context.tr('home')),
              NavigationDestination(
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  selectedIcon: const Icon(Icons.account_balance_wallet),
                  label: context.tr('money')),
              NavigationDestination(
                  icon: const Icon(Icons.sports_cricket_outlined),
                  selectedIcon: const Icon(Icons.sports_cricket),
                  label: context.tr('matches')),
              NavigationDestination(
                  icon: const Icon(Icons.emoji_events_outlined),
                  selectedIcon: const Icon(Icons.emoji_events),
                  label: context.tr('tournaments')),
              NavigationDestination(
                  icon: const Icon(Icons.menu),
                  label: context.tr('more')),
            ],
          ),
        ),
      ),
    );
  }
}
