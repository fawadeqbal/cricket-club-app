import 'dart:convert';

import 'package:cricket_club/data/seed.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/public/public_card.dart';
import 'package:cricket_club/services/deep_links.dart';
import 'package:cricket_club/services/push_tray.dart';
import 'package:flutter_test/flutter_test.dart';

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
