import 'dart:convert';

import 'package:cricket_club/data/supabase_repository.dart';
import 'package:cricket_club/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;

/// A tiny stand-in for the club's database: rows by table and id, and a
/// switch for the internet.
class FakeServer {
  bool online = true;
  int requests = 0;
  final tables = <String, Map<String, Map<String, dynamic>>>{
    'clubs': {
      'c1': {'id': 'c1', 'name': 'Lions CC', 'city': 'Lahore'}
    },
  };

  Map<String, Map<String, dynamic>> table(String t) => tables.putIfAbsent(t, () => {});

  late final client = SupabaseClient(
    'https://fake.supabase.co',
    'anon',
    httpClient: MockClient((req) async {
      requests++;
      if (!online) throw http.ClientException('Failed host lookup: fake.supabase.co');
      final t = req.url.pathSegments.last;
      switch (req.method) {
        case 'GET':
          final rows = table(t).values.toList();
          if ((req.headers['Accept'] ?? '').contains('vnd.pgrst.object')) {
            return http.Response(jsonEncode(rows.first), 200, headers: {'content-type': 'application/json'}, request: req);
          }
          return http.Response(jsonEncode(rows), 200, headers: {'content-type': 'application/json'}, request: req);
        case 'POST':
        case 'PATCH':
          final body = jsonDecode(req.body);
          for (final r in body is List ? body : [body]) {
            final row = Map<String, dynamic>.from(r as Map);
            final id = row['id'] as String? ?? '${row['match_id']}/${row['member_id']}';
            table(t)[id] = {...?table(t)[id], ...row};
          }
          return http.Response('', 201, request: req);
        case 'DELETE':
          return http.Response('', 204, request: req);
      }
      return http.Response('', 404, request: req);
    }),
  );
}

MoneyEntry entry(String id, int amount) => MoneyEntry(
      id: id,
      direction: Direction.inflow,
      amount: amount,
      partyType: PartyType.donor,
      partyName: 'Ali',
      category: 'Donation',
      date: DateTime(2026, 12, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a club this phone has never opened needs the internet', () async {
    final server = FakeServer()..online = false;
    final repo = SupabaseRepository('c1', client: server.client);
    await expectLater(repo.load(), throwsA(anything));
    expect(await SupabaseRepository.hasCopy('c1'), isFalse);
  });

  test('a club opened once opens again with no internet, from the phone', () async {
    final server = FakeServer();
    final first = SupabaseRepository('c1', client: server.client);
    final snap = await first.load();
    expect(snap.club.name, 'Lions CC');
    await first.cache.flush();
    expect(await SupabaseRepository.hasCopy('c1'), isTrue);

    // Next start: no internet.
    server
      ..online = false
      ..requests = 0;
    final again = SupabaseRepository('c1', client: server.client);
    final offline = await again.load();
    expect(offline.club.name, 'Lions CC');
    expect(server.requests, 0, reason: 'opening must not wait for the network');
    again.close();
  });

  test('saves return at once offline, and reach the server once it is back', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();
    server.online = false;

    final e = entry('e1', 500);
    await repo.saveEntry(e);
    expect(repo.cache.current!.entries.single.id, 'e1');
    expect(repo.pending, 1);
    expect(await repo.sync(), isFalse);
    expect(repo.behind, isTrue);

    // A second tap on Save sends the same entry again: still one row.
    await repo.saveEntry(e);
    expect(repo.pending, 1);

    server.online = true;
    expect(await repo.sync(), isTrue);
    expect(repo.pending, 0);
    expect(repo.behind, isFalse);
    expect(server.table('transactions').keys, ['e1']);
    expect(server.table('transactions')['e1']!['amount_pkr'], 500);
    repo.close();
  });

  test('the outbox survives the app closing', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();
    server.online = false;
    await repo.saveEntry(entry('e2', 200));
    await repo.sync();
    await repo.cache.flush();
    repo.close();

    server.online = true;
    final next = SupabaseRepository('c1', client: server.client);
    await next.load();
    expect(await next.sync(), isTrue);
    expect(server.table('transactions').keys, contains('e2'));
    next.close();
  });

  test('fresh data from the server keeps changes it does not have yet', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();

    // Someone else adds an entry on another phone.
    server.table('transactions')['other'] = entry('other', 900).toJson();
    // This phone adds one while offline.
    server.online = false;
    await repo.saveEntry(entry('mine', 100));
    await repo.sync();

    server.online = true;
    final fresh = await repo.refresh();
    expect(fresh, isNotNull);
    expect(fresh!.entries.map((e) => e.id).toSet(), {'other', 'mine'});
    expect(server.table('transactions').keys, containsAll(['other', 'mine']));
    repo.close();
  });
}
