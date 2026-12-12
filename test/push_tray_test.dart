import 'dart:convert';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/public/public_card.dart';
import 'package:cricket_club/services/deep_links.dart';
import 'package:cricket_club/services/push_tray.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Keeps what would have been shown in the phone's tray.
class FakeTray implements FlutterLocalNotificationsPlugin {
  final shown = <String>[];

  @override
  Future<void> show({required int id, String? title, String? body, NotificationDetails? notificationDetails, String? payload}) async =>
      shown.add(title ?? '');

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  group('club alerts', () {
    test('ids are stable, positive and never the summary', () {
      expect(PushTray.idOf('abc'), PushTray.idOf('abc'));
      expect(PushTray.idOf('abc'), isNot(PushTray.idOf('abd')));
      for (final s in ['', 'x', 'live:a1b2c3d4', '00000000-0000-0000-0000-000000000001']) {
        final id = PushTray.idOf(s);
        expect(id, greaterThan(0));
        expect(id, lessThanOrEqualTo(0x7fffffff));
        expect(id, isNot(PushTray.summaryId));
      }
      expect(PushTray.liveId('a1b2c3d4'), PushTray.idOf('live:a1b2c3d4'));
    });

    test('each kind gets its buttons, in the phone language', () {
      List<String> labels(String kind, String lang, [String link = '']) =>
          [for (final a in PushTray.noticeActions(kind, lang, link)) a.title];
      expect(labels('match_reminder', 'en'), ["I'm playing", "Can't make it"]);
      expect(labels('match_reminder', 'ur'), ['میں کھیلوں گا', 'نہیں آ سکتا']);
      expect(labels('payment', 'en'), ['See dues']);
      expect(labels('trial_ending', 'en'), ['Renew Pro']);
      expect(labels('pro_expired', 'en'), ['Renew Pro']);
      expect(labels('pro_reward', 'en'), ['See rewards']);
      expect(labels('match_result', 'en'), ['Scorecard']);
      expect(labels('member_joined', 'en'), isEmpty);
      expect(labels('announcement', 'en'), isEmpty);
      // From the admin panel: a payment sent back, and offers by where they go.
      expect(labels('payment_rejected', 'en'), ['Pay again']);
      expect(labels('plan_changed', 'en'), isEmpty);
      expect(labels('offer', 'en', 'pro'), ['Get Pro']);
      expect(labels('offer', 'ur', 'pro'), ['Pro لیں']);
      expect(labels('offer', 'en', 'invite'), ['Invite clubs']);
      expect(labels('offer', 'en', 'url:https://cricket.fawadiqbal.dev/'), isEmpty);
      expect(PushTray.linkForAction('renew', 'pro'), 'pro');
      // Every button opens the app.
      expect(PushTray.noticeActions('payment', 'en').every((a) => a.showsUserInterface), isTrue);
    });

    test('buttons go to the right screen', () {
      expect(PushTray.linkForAction('dues', 'entry:1'), 'money');
      expect(PushTray.linkForAction('renew', ''), 'pro');
      expect(PushTray.linkForAction('rewards', 'invite'), 'invite');
      expect(PushTray.linkForAction('score', 'match:9'), 'match:9');
      expect(PushTray.linkForAction(null, 'match:9'), 'match:9');
      expect(targetOfLink(PushTray.linkForAction('dues', 'x')), isA<ScreenTarget>());
    });

    test('the summary counts them and lists the newest five', () {
      final v = SummaryView.of(['7', '6', '5', '4', '3', '2', '1'], 'en');
      expect(v.title, '7 new');
      expect(v.lines, ['7', '6', '5', '4', '3']);
      expect(v.more, '+2 more');
      final two = SummaryView.of(['Ali Khan paid Rs 1,000', 'Lions vs Eagles tomorrow at 3 PM'], 'ur');
      expect(two.title, '2 نئے');
      expect(two.more, isNull);
    });
  });

  group('live score', () {
    test('reads push-send data (all strings)', () {
      final v = LiveView.of({
        'type': 'live',
        'code': 'A1B2C3D4',
        'kind': 'wicket',
        'big': '1',
        'final': '0',
        'title': 'Wicket! Bilal b Hamza 32 (24b)',
        'body': 'Tigers 87/3 (11.2 ov) · Tigers need 82 runs from 52 balls',
        'teams': 'Lions vs Tigers',
        'lines': '11.2  W · Bilal b Hamza 32 (24b)\n11.1  1 · Hamza to Usman, 1 run',
        'progress': '87',
        'max': '169',
        'seq': '1797036637445',
      });
      expect(v.code, 'a1b2c3d4');
      expect(v.big, isTrue);
      expect(v.isFinal, isFalse);
      expect(v.lines, hasLength(2));
      expect(v.progress, 87);
      expect(v.max, 169);
      expect(v.seq, 1797036637445);
      final d = PushTray.liveDetails(v, 'en');
      expect(d.ongoing, isTrue);
      expect(d.silent, isFalse, reason: 'a wicket buzzes');
      expect(d.showProgress, isTrue);
      expect(d.channelId, 'live');
      expect([for (final a in d.actions!) a.id], ['score', 'stop']);
    });

    test('a quiet ball does not buzz; the result can be swiped away', () {
      final ball = PushTray.liveDetails(LiveView.of({'code': 'aa11bb22', 'title': 'Lions 7/0 (0.2 ov)', 'big': '0'}), 'en');
      expect(ball.silent, isTrue);
      expect(ball.ongoing, isTrue);
      final done = PushTray.liveDetails(
          LiveView.of({'code': 'aa11bb22', 'title': 'Lions won by 23 runs', 'big': '1', 'final': '1', 'max': '169'}), 'ur');
      expect(done.ongoing, isFalse);
      expect(done.autoCancel, isTrue);
      expect(done.showProgress, isFalse);
      expect([for (final a in done.actions!) a.id], ['score']);
      expect(done.actions!.first.title, 'اسکور کارڈ');
    });

    test('pins the score straight from a public card when following', () {
      final snap = demoSnapshot();
      final done = snap.matches.firstWhere((m) => m.status == MatchStatus.completed && m.innings.length == 2);
      final m = MatchRecord.fromJson(jsonDecode(jsonEncode(done.toJson())) as Map<String, dynamic>);
      m.innings[1] = m.innings[1].take(m.innings[1].length ~/ 2).toList();
      m.status = MatchStatus.live;
      m.result = '';
      final card = jsonDecode(jsonEncode(buildMatchCard(m, clubName: snap.club.name))) as Map<String, dynamic>;
      final v = LiveView.ofCard(card, 'ABCDEF12', seq: 5)!;
      final cur = (card['innings'] as List).last as Map;
      expect(v.code, 'abcdef12');
      expect(v.title, '${cur['team']} ${cur['score']}/${cur['wkts']} (${cur['overs']} ov)');
      expect(v.body, (card['live'] as Map)['need']);
      expect(v.teams, '${m.teamA} vs ${m.teamB}');
      expect(v.lines.length, inInclusiveRange(1, 3));
      expect(v.lines.first, startsWith('${((card['commentary'] as List).first as Map)['over']}  '));
      expect(v.max, (card['live'] as Map)['target']);
      expect(v.progress, cur['score']);
      expect(v.big, isFalse);
      expect(v.seq, 5);
      card['status'] = 'completed';
      expect(LiveView.ofCard(card, 'abcdef12'), isNull);
    });

    test('the pin made on this phone never blocks the server, whatever its clock', () async {
      SharedPreferences.setMockInitialValues({PushTray.kFollow: ['abcdef12']});
      final sp = await SharedPreferences.getInstance();
      final tray = FakeTray();
      LiveView view(String title, int seq) => LiveView(code: 'abcdef12', title: title, seq: seq);
      // Following pins the card at once, with no server time.
      await PushTray.live(tray, view('Lions 7/0 (0.2 ov)', 0), 'en', sp);
      // The server's next ball, a moment later.
      await PushTray.live(tray, view('Lions 11/0 (0.3 ov)', 1797036637445), 'en', sp);
      // Pushes can arrive out of order: an older one is skipped.
      await PushTray.live(tray, view('Lions 9/0 (0.3 ov)', 1797036630000), 'en', sp);
      await PushTray.live(tray, view('Lions 15/0 (0.4 ov)', 1797036641000), 'en', sp);
      expect(tray.shown, ['Lions 7/0 (0.2 ov)', 'Lions 11/0 (0.3 ov)', 'Lions 15/0 (0.4 ov)']);
      final card = {'status': 'live', 'innings': const []};
      expect(LiveView.ofCard(card, 'abcdef12')!.seq, 0);
    });

    test('in the background it sees a Follow made in the app since', () async {
      SharedPreferences.setMockInitialValues({});
      // The background copy of the settings, from before following.
      final early = await SharedPreferences.getInstance();
      expect(early.getStringList(PushTray.kFollow), isNull);
      // The app follows the match (another isolate, same phone storage).
      await SharedPreferencesStorePlatform.instance.setValue('StringList', 'flutter.${PushTray.kFollow}', ['abcdef12']);
      final tray = FakeTray();
      final ours = await PushTray.handle({'type': 'live', 'code': 'abcdef12', 'title': 'Lions 7/0', 'seq': '5'}, plugin: tray);
      expect(ours, isTrue);
      expect(tray.shown, ['Lions 7/0']);
      // And a Stop made in the app since: nothing more is pinned.
      await SharedPreferencesStorePlatform.instance.setValue('StringList', 'flutter.${PushTray.kFollow}', <String>[]);
      await PushTray.handle({'type': 'live', 'code': 'abcdef12', 'title': 'Lions 8/0', 'seq': '6'}, plugin: tray);
      expect(tray.shown, ['Lions 7/0']);
    });

    test('Stop finds the match in the pinned alert', () {
      expect(PushTray.codeOfPayload('url:https://cricket.fawadiqbal.dev/m/a1b2c3d4'), 'a1b2c3d4');
      expect(PushTray.codeOfPayload('match:123'), isNull);
      expect(PushTray.codeOfPayload(null), isNull);
    });

    test('a reminder button keeps its answer on the way to the match', () {
      const t = MatchTarget(id: 'm1', answer: 'yes');
      expect(t.answer, 'yes');
      expect((targetOfLink('match:m1') as MatchTarget).answer, isNull);
    });
  });
}
