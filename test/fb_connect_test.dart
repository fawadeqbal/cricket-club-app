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

    // Once on a phone, before Facebook: pick Public when Facebook asks who
    // can see what the app posts. Closing it goes nowhere.
    await tapText(t, 'Continue with Facebook');
    expect(find.text('One thing in Facebook'), findsOneWidget);
    check(t, 'public tip');
    expect(urls, isEmpty);
    await tapText(t, 'Continue to Facebook');
    expect(urls.single, 'https://example.org/functions/v1/fb-oauth?state=state1.x fresh=false');
    check(t, 'choose');
    expect(find.text('Use 4 selected'), findsOneWidget, reason: 'a new account starts with everything ticked');
    await tapText(t, 'Model Town Ground');
    await tapText(t, 'Use 3 selected');
    expect(db.fbChosen, ['100012345678901', '104729388812345', '104729388855555']);

    // Closing the tab: a sheet says why Facebook may not have loaded (a
    // network's Data mode on mobile data). Closing it changes nothing.
    db.fbChosen = null;
    answer = 'cancel';
    await tapText(t, 'Continue with Facebook');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Facebook didn\'t load?'), findsOneWidget);
    check(t, 'not loaded');
    await tapText(t, 'Close');
    expect(find.text('Facebook didn\'t load?'), findsNothing);
    expect(db.fbChosen, isNull);

    // Try again from it: the tab opens again, and this time Facebook is done.
    urls.clear();
    await tapText(t, 'Continue with Facebook');
    answer = 'com.cricketclubmanager.app://facebook?choice=c1';
    await tapText(t, 'Try again');
    expect(urls, hasLength(2));
    await tapText(t, 'Use 4 selected');
    expect(db.fbChosen, hasLength(4));

    // Or log in on another device: a code and the link, and this phone
    // carries on by itself once Facebook is done there.
    db.fbChosen = null;
    db.fbResults = [
      {'state': 'waiting'},
      {'state': 'ok', 'choice': 'c1'},
    ];
    urls.clear();
    final other = find.text('Facebook won\'t load? Log in on another device');
    await t.ensureVisible(other);
    await t.pump();
    await t.tap(other);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Log in on another device'), findsOneWidget);
    expect(find.text('Waiting for Facebook on the other device…'), findsOneWidget);
    check(t, 'elsewhere');
    await t.pump(const Duration(seconds: 3)); // still waiting
    expect(find.text('Waiting for Facebook on the other device…'), findsOneWidget);
    await t.pump(const Duration(seconds: 3)); // done there
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Waiting for Facebook on the other device…'), findsNothing);
    expect(urls, isEmpty, reason: 'no tab on this phone');
    await tapText(t, 'Use 4 selected');
    expect(db.fbChosen, hasLength(4));

    // Facebook refused: the reason shows.
    answer = 'com.cricketclubmanager.app://facebook?error=Facebook%20said%3A%20no';
    await tapText(t, 'Continue with Facebook');
    expect(find.text('Facebook login didn\'t finish. Facebook said: no'), findsOneWidget);
  });

  testWidgets('the Facebook help sheets fit in Urdu', (t) async {
    await boot(t, lang: 'ur', width: 990);
    nav(t).push(MaterialPageRoute(
        builder: (_) => const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: FbNotLoadedSheet()))));
    await t.pumpAndSettle();
    check(t, 'ur not loaded');
    nav(t).push(MaterialPageRoute(
        builder: (_) => Scaffold(
            body: Align(
                alignment: Alignment.bottomCenter,
                child: FbElsewhereSheet(
                    url: 'https://example.org/functions/v1/fb-oauth?state=state1.r',
                    result: () async => {'state': 'waiting'})))));
    await t.pump(const Duration(milliseconds: 500));
    check(t, 'ur elsewhere');
    nav(t).pop();
    nav(t).pop();
    await t.pump(const Duration(seconds: 1));
  });
}
