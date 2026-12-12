import 'dart:convert';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/live_destinations.dart';
import 'package:cricket_club/screens/more/facebook_live_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_camera_db.dart';
import 'teams_test.dart' show nav;

void main() {
  test('a connected account\'s login: fine, ending within a week, or ended', () {
    final now = DateTime(2027, 2, 1, 12);
    expect(loginState(null, now), LoginState.ok, reason: 'a stream key has no login');
    expect(loginState(now.add(const Duration(days: 30)), now), LoginState.ok);
    expect(loginState(now.add(const Duration(days: 7)), now), LoginState.soon);
    expect(loginState(now.add(const Duration(hours: 2)), now), LoginState.soon);
    expect(loginState(now, now), LoginState.over);
    expect(loginState(now.subtract(const Duration(days: 1)), now), LoginState.over);
  });

  test('an account\'s login ends with the earliest of its places', () {
    LiveDestination d(String id, {String? account, String? page}) =>
        LiveDestination(id: id, name: id, accountId: account, fbPageId: page);
    final g = FbAccountGroup('acc1', 'Bilal', [d('a', account: 'acc1'), d('b', page: 'p2'), d('c')]);
    final early = DateTime(2027, 2, 10), late = DateTime(2027, 3, 1);
    expect(loginEnds(g, {'acc1': late, 'p2': early}), early);
    expect(loginEnds(g, {'c': late}), late, reason: 'a place connected before accounts were kept');
    expect(loginEnds(g, {}), isNull);
  });

  testWidgets('Live settings says when a Facebook login ends, and offers to connect again before it does',
      (t) async {
    SharedPreferences.setMockInitialValues({
      'demo': true,
      'lang': 'en',
      'live.dests': jsonEncode([
        {'id': 'd1', 'name': 'Lions CC', 'kind': 'page', 'fbPageId': '1047', 'accountId': 'acc1', 'accountName': 'Bilal Ahmed'},
        {'id': 'd2', 'name': 'Juniors', 'kind': 'page', 'fbPageId': '2047', 'accountId': 'acc2', 'accountName': 'Hamza Zafar'},
      ]),
    });
    final s = AppState();
    await t.runAsync(() => s.init());
    final db = FakeCameraDb()
      ..logins = [
        {'provider': 'facebook', 'account_id': 'acc1', 'login_ends': DateTime.now().add(const Duration(days: 3)).toIso8601String()},
        {'provider': 'facebook', 'account_id': 'acc2', 'login_ends': DateTime(2099, 3, 1).toIso8601String()},
      ];
    s.repo = db;
    s.club.plan = Plan.pro;
    await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
    await t.pumpAndSettle();
    nav(t).push(MaterialPageRoute(builder: (_) => const FacebookLiveScreen()));
    await t.pumpAndSettle();
    expect(find.textContaining('Facebook login ends'), findsOneWidget, reason: 'Bilal\'s login ends in 3 days');
    expect(find.text('Login good until 1 Mar 2099'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Connect again'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
