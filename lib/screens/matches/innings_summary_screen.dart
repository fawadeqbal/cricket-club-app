import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import 'innings_summary.dart';
import 'scorecard_screen.dart';

/// The full scorecard of an innings that just ended, shown by the scorer at
/// the innings break (and at the end of a Super Over's first innings, or of
/// the match). Pops true to go on, false to undo the last ball.
class InningsSummaryScreen extends StatelessWidget {
  final MatchRecord match;
  final int innings;

  /// Over the score: "Innings break", "Super Over", "Match over".
  final String title;

  /// Under the score: the target, or the result.
  final String? headline;
  final String? subline;

  /// The main button: "Start 2nd innings", "Finish match".
  final String go;

  const InningsSummaryScreen({
    super.key,
    required this.match,
    required this.innings,
    required this.title,
    required this.go,
    this.headline,
    this.subline,
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back means "not yet": the same as undo would be too easy to hit, so
      // the scorer chooses with the buttons.
      canPop: false,
      child: Scaffold(
        backgroundColor: C.ground,
        body: InningsSummary(
          match: match,
          innings: innings,
          badge: title,
          headline: headline,
          subline: subline,
          topInset: true,
          onShare: () => shareScorecard(context, match),
          actions: [
            InningsAction(context.tr('ib_undo'), icon: Icons.undo, onPressed: () => Navigator.pop(context, false)),
            InningsAction(go, primary: true, onPressed: () => Navigator.pop(context, true)),
          ],
        ),
      ),
    );
  }
}
