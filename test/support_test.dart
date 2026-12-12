import 'dart:typed_data';

import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/main.dart';
import 'package:cricket_club/screens/more/support_chat_screen.dart';
import 'package:cricket_club/screens/more/support_screens.dart';
import 'package:cricket_club/services/deep_links.dart';
import 'package:cricket_club/services/notifications.dart';
import 'package:cricket_club/services/support.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

void main() {
  group('reading what the server sends', () {
    test('my tickets', () {
      final rows = parseTickets([
        {
          'id': 't1',
          'number': 1042,
          'subject': 'Live stream stops',
          'category': 'live',
          'status': 'waiting_on_user',
          'lastMessageAt': '2026-12-10T10:00:00Z',
          'lastFrom': 'admin',
          'unread': 2,
          'createdAt': '2026-12-09T08:00:00Z',
          'preview': 'Which phone?',
        },
        {'id': 't2', 'number': '7', 'subject': 'Hi', 'status': 'closed', 'lastMessageAt': '2026-12-01T10:00:00Z'},
      ]);
      expect(rows, hasLength(2));
      expect(rows[0].number, 1042);
      expect(rows[0].unread, 2);
      expect(rows[0].lastFrom, 'admin');
      expect(rows[0].lastMessageAt.toUtc(), DateTime.utc(2026, 12, 10, 10));
      expect(rows[1].number, 7);
      expect(rows[1].closed, isTrue);
      expect(rows[1].unread, 0);
      expect(rows[1].category, 'general');
      expect(parseTickets(null), isEmpty);
    });

    test('a thread with files and changes of state', () {
      final t = SupportThread.fromJson({
        'id': 't1',
        'number': 5,
        'subject': 'Receipt',
        'category': 'billing',
        'status': 'resolved',
        'priority': 'normal',
        'source': 'app',
        'fileKey': '6f1c1a3e-0000-4000-8000-000000000000',
        'createdAt': '2026-12-01T10:00:00Z',
        'updatedAt': '2026-12-02T10:00:00Z',
        'lastMessageAt': '2026-12-02T10:00:00Z',
        'resolvedAt': '2026-12-02T10:00:00Z',
        'closedAt': null,
        'messages': [
          {
            'id': 'm1',
            'fromAdmin': false,
            'kind': 'message',
            'body': 'Wrong month',
            'files': [
              {'path': 't/k/a-shot.png', 'name': 'shot.png', 'size': 1200, 'type': 'image/png'},
              't/k/b-notes.txt',
            ],
            'at': '2026-12-01T10:00:00Z',
            'author': 'Fawad',
          },
          {
            'id': 'm2',
            'fromAdmin': true,
            'kind': 'message',
            'body': 'Fixed',
            'files': [
              {'path': 't/k/c-guide.pdf', 'name': 'guide.pdf', 'size': 9, 'type': 'application/pdf'}
            ],
            'at': '2026-12-02T10:00:00Z',
            'author': 'Club Manager support',
          },
          {'id': 'm3', 'fromAdmin': true, 'kind': 'event', 'body': 'resolved', 'files': [], 'at': '2026-12-02T10:00:01Z'},
        ],
      });
      expect(t.number, 5);
      expect(t.messages, hasLength(3));
      expect(t.messages[0].files.first.isImage, isTrue);
      expect(t.messages[0].files.last.name, 'b-notes.txt');
      expect(t.messages[0].files.last.isImage, isFalse);
      expect(t.messages[1].fromAdmin, isTrue);
      expect(t.messages[1].files.single.isImage, isFalse);
      expect(t.messages[2].isEvent, isTrue);
      expect(t.autoClosesAt!.toUtc(), DateTime.utc(2026, 12, 9, 10));
      // As a row of the list: the last words, not the event.
      expect(t.row.preview, 'Fixed');
      expect(t.row.lastFrom, 'admin');
    });

    test('safe file names for storage paths', () {
      expect(safeFileName('My photo (1).JPG'), 'My_photo_1_.JPG');
      expect(safeFileName('../../etc/passwd'), 'etc_passwd');
      expect(safeFileName('تصویر.png'), 'png');
      expect(safeFileName(''), 'file');
      final long = safeFileName('${'a' * 200}.jpeg');
      expect(long.length, 80);
      expect(long.endsWith('.jpeg'), isTrue);
    });

    test('file types support takes', () {
      expect(SupportUpload.typeOf('a.JPG'), 'image/jpeg');
      expect(SupportUpload.typeOf('a.heic'), 'image/heic');
      expect(SupportUpload.typeOf('a.exe'), isNull);
      expect(() => SupportCenter.check([for (var i = 0; i < 6; i++) _png('$i.png')]),
          throwsA(isA<SupportError>().having((e) => e.key, 'key', 'hs_err_too_many')));
      expect(
          () => SupportCenter.check(
              [SupportUpload(name: 'big.png', bytes: Uint8List(supportMaxBytes + 1), type: 'image/png')]),
          throwsA(isA<SupportError>().having((e) => e.key, 'key', 'hs_err_too_big')));
    });

    test('the server\'s refusals become messages', () {
      String k(String code, String msg) => SupportError.from(PostgrestException(message: msg, code: code)).key;
      expect(k('54000', 'Too many messages. Try again in a while.'), 'hs_err_busy');
      expect(k('22023', 'This ticket is closed. Open a new one if you still need help.'), 'hs_err_closed');
      expect(k('P0002', 'Ticket not found'), 'hs_err_missing');
      expect(k('22023', 'Up to 5 files in one message'), 'hs_err_too_many');
      expect(SupportError.from(Exception('?')).key, 'hs_err');
    });

    test('alerts open the ticket', () {
      expect(targetOfLink('support:abc'), isA<SupportTarget>().having((x) => x.id, 'id', 'abc'));
      expect(targetOfLink('support:'), isNull);
      expect(targetOfUri(Uri.parse('cricketclub://support/abc')), isA<SupportTarget>());
      final n = AppNotice(id: '1', kind: 'support_reply', title: 'Reply on ticket #5', at: DateTime(2026));
      expect(n.group, 'club');
      expect(AppNotice(id: '2', kind: 'support_resolved', title: 'x', at: DateTime(2026)).filter, NoticeFilter.club);
    });
  });

  group('the demo keeps tickets on the phone', () {
    final c = SupportCenter.instance;
    setUp(() => c.debugSet(demoSupport(), unread: {'demo-1042': 1}));

    test('unread, newest first', () {
      expect(c.unread, 1);
      expect([for (final t in c.tickets) t.number], [1042, 1037, 1029]);
    });

    test('reading a ticket clears its unread count', () async {
      await c.ticket('demo-1042');
      expect(c.unread, 0);
    });

    test('open, reply to a resolved ticket (reopens it), close', () async {
      final r = await c.open(subject: ' Wides ', body: 'Not added', category: 'scoring', files: [_png('a.png')]);
      expect(r.thread.number, 1043);
      expect(r.thread.subject, 'Wides');
      expect(r.thread.status, 'open');
      expect(r.thread.messages.single.files.single.name, 'a.png');
      expect(c.localBytes(r.thread.messages.single.files.single.path), isNotNull);
      expect(c.tickets.first.number, 1043);

      final resolved = await c.ticket('demo-1037');
      final next = await c.reply(resolved, 'Still wrong');
      expect(next.status, 'open');
      expect(next.messages.last.isEvent, isTrue);
      expect(next.messages.last.body, 'open');

      final closed = await c.close(next);
      expect(closed.status, 'closed');
      expect(() => c.reply(closed, 'Hello?'), throwsA(isA<SupportError>()));
    });

    test('a subject and a message are needed', () {
      expect(() => c.open(subject: ' ', body: 'x'), throwsA(isA<SupportError>()));
      expect(() => c.open(subject: 'x', body: ''), throwsA(isA<SupportError>()));
    });
  });

  group('screens', () {
    Future<AppState> app(WidgetTester t, {Size size = const Size(1080, 2340), String lang = 'en'}) async {
      SharedPreferences.setMockInitialValues({'demo': true, 'lang': lang});
      final s = AppState();
      await t.runAsync(() => s.init());
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 2.75;
      addTearDown(t.view.reset);
      await t.pumpWidget(ChangeNotifierProvider.value(value: s, child: const CricketApp()));
      await t.pumpAndSettle();
      SupportCenter.instance.debugSet(demoSupport(), unread: {'demo-1042': 1});
      await t.pumpAndSettle();
      return s;
    }

    Future<void> push(WidgetTester t, Widget w) async {
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => w));
      await t.pumpAndSettle();
    }

    testWidgets('More has Help and support, with the unread count', (t) async {
      await app(t, size: const Size(1080, 5600));
      await t.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
      await t.pumpAndSettle();
      final row = find.byKey(const ValueKey('more-support'));
      expect(row, findsOneWidget);
      expect(find.descendant(of: row, matching: find.text('1')), findsOneWidget);
      await t.tap(row);
      await t.pumpAndSettle();
      expect(find.byType(SupportScreen), findsOneWidget);
    });

    testWidgets('the list shows each ticket and opens it', (t) async {
      await app(t);
      await push(t, const SupportScreen());
      expect(find.text('New ticket'), findsOneWidget);
      expect(find.text('Live stream stops after 20 minutes'), findsOneWidget);
      expect(find.text('#1042'), findsOneWidget);
      expect(find.text('Waiting on you'), findsOneWidget);
      expect(find.text('Resolved'), findsOneWidget);
      expect(find.text('Closed'), findsOneWidget);
      expect(find.byKey(const ValueKey('unread-dot')), findsOneWidget);
      await t.tap(find.text('Live stream stops after 20 minutes'));
      await t.pumpAndSettle();
      expect(find.byType(SupportChatScreen), findsOneWidget);
      expect(find.text('Battery-saver-guide.pdf'), findsOneWidget);
      expect(find.text('Marked in progress', findRichText: true), findsNothing); // has the time after it
      expect(find.textContaining('Marked in progress'), findsOneWidget);
      expect(SupportCenter.instance.unread, 0);
    });

    testWidgets('an empty list invites a first ticket', (t) async {
      await app(t);
      SupportCenter.instance.debugSet(const []);
      await push(t, const SupportScreen());
      expect(find.text('Ask us anything'), findsOneWidget);
      expect(find.text('New ticket'), findsOneWidget);
    });

    testWidgets('a new ticket needs a subject and a message, then opens the conversation', (t) async {
      await app(t);
      await push(t, const NewTicketScreen());
      await t.ensureVisible(find.byKey(const ValueKey('hs-send')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('hs-send')));
      await t.pumpAndSettle();
      expect(find.text('Write a subject'), findsOneWidget);
      expect(find.text('Write a message'), findsOneWidget);
      expect(SupportCenter.instance.tickets, hasLength(3));

      await t.tap(find.text('Scoring'));
      await t.enterText(find.byKey(const ValueKey('hs-subject')), 'Wides not added');
      await t.enterText(find.byKey(const ValueKey('hs-message')), 'Two wides, total unchanged.');
      await t.ensureVisible(find.byKey(const ValueKey('hs-send')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('hs-send')));
      await t.pumpAndSettle();
      expect(SupportCenter.instance.tickets, hasLength(4));
      expect(SupportCenter.instance.tickets.first.category, 'scoring');
      expect(find.byType(SupportChatScreen), findsOneWidget);
      expect(find.text('#1043'), findsOneWidget);
      expect(find.text('Two wides, total unchanged.'), findsOneWidget);
      expect(find.text('We usually reply within a day.'), findsOneWidget);
    });

    testWidgets('a reply reopens a resolved ticket', (t) async {
      await app(t);
      await push(t, const SupportChatScreen(ticketId: 'demo-1037'));
      expect(find.byKey(const ValueKey('hs-resolved')), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('hs-reply')), 'Still says October');
      await t.tap(find.byKey(const ValueKey('hs-reply-send')));
      await t.pumpAndSettle();
      expect(find.text('Still says October'), findsOneWidget);
      expect(find.byKey(const ValueKey('hs-resolved')), findsNothing);
      expect(find.textContaining('Reopened'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('closing asks first; a closed ticket has no reply box', (t) async {
      await app(t);
      await push(t, const SupportChatScreen(ticketId: 'demo-1042'));
      expect(find.byKey(const ValueKey('hs-composer')), findsOneWidget);
      await t.tap(find.byIcon(Icons.more_vert));
      await t.pumpAndSettle();
      await t.tap(find.text('Close ticket').last);
      await t.pumpAndSettle();
      expect(find.text('Close ticket #1042?'), findsOneWidget);
      await t.tap(find.text('Close ticket').last);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('hs-composer')), findsNothing);
      expect(find.byKey(const ValueKey('hs-closed')), findsOneWidget);
      expect(find.text('Open a new ticket'), findsOneWidget);
      expect(find.textContaining('You closed this ticket'), findsOneWidget);
      await t.tap(find.text('Open a new ticket'));
      await t.pumpAndSettle();
      expect(find.byType(NewTicketScreen), findsOneWidget);
    });

    testWidgets('an already closed ticket hides the reply box', (t) async {
      await app(t);
      await push(t, const SupportChatScreen(ticketId: 'demo-1029'));
      expect(find.byKey(const ValueKey('hs-reply')), findsNothing);
      expect(find.text('This ticket is closed'), findsOneWidget);
      expect(find.byIcon(Icons.more_vert), findsNothing);
    });

    testWidgets('Urdu', (t) async {
      await app(t, lang: 'ur');
      await push(t, const SupportScreen());
      expect(find.text('مدد اور سپورٹ'), findsOneWidget);
      expect(find.text('نیا ٹکٹ'), findsOneWidget);
      expect(find.text('آپ کے جواب کا انتظار'), findsOneWidget);
    });
  });
}

SupportUpload _png(String name) => SupportUpload(name: name, bytes: Uint8List.fromList([0x89, 0x50, 1, 2]), type: 'image/png');
