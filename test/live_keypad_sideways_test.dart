// Sideways and live, the status bar, the camera hole and the stream controls
// all take room: the keypad must still keep keys a thumb can hit.
import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/matches/scoring_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (name, size, dpr, top, left) in [
    ('a 2400 × 1080 phone with a camera hole', const Size(2400, 1080), 2.625, 105.0, 87.0),
    ('a 2340 × 1080 phone', const Size(2340, 1080), 2.75, 0.0, 0.0),
    ('a small 1600 × 720 phone', const Size(1600, 720), 2.0, 48.0, 0.0),
  ]) {
    testWidgets('live sideways keeps big scoring keys on $name', (t) async {
      addTearDown(t.view.reset);
      t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('cricket_club/live'), (_) async => null);
      SharedPreferences.setMockInitialValues({'demo': true});
      final s = AppState();
      await t.runAsync(() => s.init());
      t.view.physicalSize = size;
      t.view.devicePixelRatio = dpr;
      t.view.padding = FakeViewPadding(top: top, left: left);
      t.view.viewPadding = FakeViewPadding(top: top, left: left);
      final live = LiveStream.instance
        ..textureId = 1
        ..matchId = 'match_live'
        ..state = LiveState.live
        ..liveSince = DateTime.now()
        ..bitrate = 4000000;
      addTearDown(() => live
        ..textureId = null
        ..matchId = null
        ..state = LiveState.off
        ..liveSince = null
        ..bitrate = 0);
      await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
      await t.pumpAndSettle();
      t
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(MaterialPageRoute(builder: (_) => const ScoringScreen(matchId: 'match_live')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // The picture and its controls are still there.
      expect(find.byType(Texture), findsOneWidget);
      expect(find.byTooltip('End stream'), findsOneWidget);
      for (final k in ['7', 'W', '0', 'UNDO', 'NB', 'WD']) {
        final key = find.ancestor(of: find.text(k), matching: find.byType(InkWell)).first;
        expect(t.getSize(key).height, greaterThanOrEqualTo(40), reason: 'the $k key');
        expect(t.getSize(key).width, greaterThanOrEqualTo(60), reason: 'the $k key');
      }
    });
  }
}
