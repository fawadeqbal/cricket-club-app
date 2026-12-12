import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../models/models.dart';
import '../l10n/strings.dart';
import '../services/deep_links.dart';
import '../widgets/touch.dart';
import 'home/home_screen.dart';
import 'matches/matches_screen.dart';
import 'matches/scoring_screen.dart';
import 'money/add_entry_screen.dart';
import 'money/ledger_screen.dart';
import 'more/more_screen.dart';
import 'more/security_screen.dart';
import 'open_target.dart';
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

  // ---------------------------------------------------------- icon shortcuts

  /// Long press the app icon: Score live match, Add money entry, New match.
  final _shortcuts = const QuickActions();
  String? _shortcutLang;

  @override
  void initState() {
    super.initState();
    if (_shortcutsOn) _shortcuts.initialize(_onShortcut);
    DeepLinks.instance.pending.addListener(_onLink);
    _onLink();
  }

  // ------------------------------------------------- links and push taps

  /// A link or a tapped alert waiting to open. Taken once, after this frame,
  /// on top of whatever screen is showing.
  void _onLink() {
    final t = DeepLinks.instance.pending.value;
    if (t == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || DeepLinks.instance.pending.value != t) return;
      DeepLinks.instance.pending.value = null;
      openTarget(context, t);
    });
  }

  static bool get _shortcutsOn => Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST');

  void _setShortcuts(String lang) {
    if (!_shortcutsOn || _shortcutLang == lang) return;
    _shortcutLang = lang;
    _shortcuts.setShortcutItems([
      ShortcutItem(type: 'score_live', localizedTitle: translate(lang, 'sc_score'), icon: 'ic_shortcut_live'),
      ShortcutItem(type: 'add_entry', localizedTitle: translate(lang, 'sc_add_entry'), icon: 'ic_shortcut_add'),
      ShortcutItem(type: 'new_match', localizedTitle: translate(lang, 'sc_new_match'), icon: 'ic_shortcut_match'),
    ]);
  }

  void _onShortcut(String type) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = context.read<AppState>();
      switch (type) {
        case 'add_entry':
          go(1);
          Navigator.push(context, MaterialPageRoute(builder: (_) => const AddEntryScreen()));
        case 'new_match':
          go(2);
          MatchesScreen.add(context);
        case 'score_live':
          final live = s.data.matches.where((m) => m.status == MatchStatus.live).firstOrNull;
          go(2);
          if (live != null) Navigator.push(context, MaterialPageRoute(builder: (_) => ScoringScreen(matchId: live.id)));
      }
    });
  }

  @override
  void dispose() {
    DeepLinks.instance.pending.removeListener(_onLink);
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
    final app = context.watch<AppState>();
    _maybeAsk(app);
    _setShortcuts(app.lang);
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
