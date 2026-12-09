import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/live_destinations.dart';
import 'package:cricket_club/screens/more/facebook_live_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_camera_db.dart';
import 'teams_test.dart' show boot, check, nav, tapText;

void main() {
  test('pages and profiles are listed under their Facebook account, the profile first', () {
    final list = [
      LiveDestination(id: '1', name: 'Lions CC', fbPageId: 'p1', accountId: 'u1', accountName: 'Bilal Ahmed'),
      LiveDestination(id: '2', name: 'Juniors', fbPageId: 'p2', accountId: 'u2', accountName: 'Hamza Zafar'),
      LiveDestination(id: '3', name: 'Bilal Ahmed', kind: 'profile', fbPageId: 'u1', accountId: 'u1', accountName: 'Bilal Ahmed'),
      LiveDestination(id: '4', name: 'Old page', fbPageId: 'p9'), // connected before accounts were kept
    ];
    final g = groupByAccount(list, other: 'Connected earlier');
    expect(g.map((x) => x.name), ['Bilal Ahmed', 'Hamza Zafar', 'Connected earlier']);
    expect(g.first.items.map((d) => d.id), ['3', '1']);
    expect(g.last.items.single.id, '4');

    // Stream keys saved on a phone before are left out.
    final s = LiveSettings(destinations: [LiveDestination(id: 'k', key: 'FB-123-ABC'), ...list]);
    expect(s.connected.map((d) => d.id), ['1', '2', '3', '4']);
    expect(s.current?.id, '1');
  });

  testWidgets('one Facebook login: tick what to use, and the tab coming back says what happened', (t) async {
    final s = await boot(t);
    s.club.plan = Plan.pro;
    final db = FakeCameraDb();
    s.repo = db;
    final urls = <String>[];
    var answer = 'com.cricketclubmanager.app://facebook?choice=c1';
    FacebookLiveScreen.login = (url, {fresh = false}) async {
      urls.add('$url fresh=$fresh');
      if (answer == 'cancel') throw PlatformException(code: 'CANCELED');
      return answer;
    };
    nav(t).push(MaterialPageRoute(builder: (_) => const FacebookLiveScreen()));
    await t.pumpAndSettle();
    check(t, 'intro');

    await tapText(t, 'Continue with Facebook');
    expect(urls.single, 'https://example.org/functions/v1/fb-oauth?state=state1.x fresh=false');
    check(t, 'choose');
    expect(find.text('Use 4 selected'), findsOneWidget, reason: 'a new account starts with everything ticked');
    await tapText(t, 'Model Town Ground');
    await tapText(t, 'Use 3 selected');
    expect(db.fbChosen, ['100012345678901', '104729388812345', '104729388855555']);

    // Closing the tab changes nothing and says nothing.
    db.fbChosen = null;
    answer = 'cancel';
    await tapText(t, 'Continue with Facebook');
    expect(find.byType(AlertDialog), findsNothing);
    expect(db.fbChosen, isNull);

    // Facebook refused: the reason shows.
    answer = 'com.cricketclubmanager.app://facebook?error=Facebook%20said%3A%20no';
    await tapText(t, 'Continue with Facebook');
    expect(find.text('Facebook login didn\'t finish. Facebook said: no'), findsOneWidget);
  });
}
