import 'dart:convert';

import 'package:cricket_club/data/api/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object? body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

ApiSession session(String access, String refresh, {bool expired = false}) => ApiSession(
      accessToken: access,
      refreshToken: refresh,
      expiresAt: expired ? DateTime(2000) : DateTime.now().add(const Duration(minutes: 10)),
      sessionId: 's1',
      userId: 'u1',
      email: 'a@b.c',
    );

Map<String, dynamic> pair(String access, String refresh) => {
      'accessToken': access,
      'refreshToken': refresh,
      'tokenType': 'Bearer',
      'expiresIn': 900,
      'sessionId': 's1',
      'user': {'id': 'u1', 'email': 'a@b.c'},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Keys', () {
    test('rename the top level only', () {
      expect(Keys.snakeOf('teamAId'), 'team_a_id');
      expect(Keys.snakeOf('aAllOut'), 'a_all_out');
      expect(Keys.camelOf('xi_size_a'), 'xiSizeA');
      expect(Keys.camelOf('price_month_pkr'), 'priceMonthPkr');
      final row = Keys.snake({
        'squadA': [
          {'member_id': 'm1', 'lh': true}
        ],
        'publicCard': {'teamA': 'x'},
      });
      expect(row['squad_a'], [
        {'member_id': 'm1', 'lh': true}
      ]);
      expect(row['public_card'], {'teamA': 'x'}, reason: 'JSON columns keep their keys');
      expect(Keys.camel({'id': '1', 'is_own': true, 'created_at': 'x'}, drop: {'id'}), {'isOwn': true, 'createdAt': 'x'});
    });
  });

  group('ApiClient', () {
    test('an expired token is refreshed once, even for calls at the same time', () async {
      var refreshes = 0;
      final c = ApiClient(
        baseUrl: () => 'https://api.test',
        client: MockClient((req) async {
          if (req.url.path == '/v1/auth/refresh') {
            refreshes++;
            expect(jsonDecode(req.body), {'refreshToken': 'r1'});
            return json(pair('a2', 'r2'));
          }
          expect(req.headers['authorization'], 'Bearer a2');
          return json({'ok': true});
        }),
      );
      await c.setSession(session('a1', 'r1', expired: true));
      await Future.wait([c.get('/me'), c.get('/clubs'), c.get('/plans')]);
      expect(refreshes, 1);
      expect(c.current!.refreshToken, 'r2');
    });

    test('a 401 refreshes and tries again', () async {
      var calls = 0;
      final c = ApiClient(
        baseUrl: () => 'https://api.test',
        client: MockClient((req) async {
          if (req.url.path == '/v1/auth/refresh') return json(pair('a2', 'r2'));
          calls++;
          return req.headers['authorization'] == 'Bearer a2'
              ? json([1, 2])
              : json({'statusCode': 401, 'code': 'TOKEN_EXPIRED', 'message': 'Sign in again'}, 401);
        }),
      );
      await c.setSession(session('a1', 'r1'));
      expect(await c.get('/x'), [1, 2]);
      expect(calls, 2);
    });

    test('a session ended elsewhere is forgotten', () async {
      final c = ApiClient(
        baseUrl: () => 'https://api.test',
        client: MockClient((req) async {
          if (req.url.path == '/v1/auth/refresh') {
            return json({'statusCode': 401, 'code': 'SESSION_ENDED', 'message': 'Sign in again'}, 401);
          }
          return json({'statusCode': 401, 'code': 'TOKEN_EXPIRED', 'message': 'x'}, 401);
        }),
      );
      await c.setSession(session('a1', 'r1'));
      await expectLater(c.get('/x'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
      expect(c.signedIn, isFalse);
      expect((await SharedPreferences.getInstance()).getString('api.session'), isNull);
    });

    test('errors carry the code and the words to show; 404 reads as nothing', () async {
      final c = ApiClient(
        baseUrl: () => 'https://api.test/',
        client: MockClient((req) async => req.url.path == '/v1/missing'
            ? json({'statusCode': 404, 'code': 'NOT_FOUND', 'message': 'Not found'}, 404)
            : json({'statusCode': 422, 'code': 'PLAN_REQUIRED', 'message': 'Pro only'}, 422)),
      );
      expect(await c.getOrNull('/missing'), isNull);
      await expectLater(
          c.post('/rule', <String, dynamic>{}),
          throwsA(isA<ApiException>()
              .having((e) => (e.status, e.code, e.message, e.isRefusal), 'fields', (422, 'PLAN_REQUIRED', 'Pro only', true))));
    });

    test('paged lists are read to the end', () async {
      final c = ApiClient(
        baseUrl: () => 'https://api.test',
        client: MockClient((req) async => req.url.queryParameters['cursor'] == null
            ? json({
                'items': [
                  {'id': 1}
                ],
                'nextCursor': 'c2'
              })
            : json({
                'items': [
                  {'id': 2}
                ],
                'nextCursor': null
              })),
      );
      expect((await c.getAll('/clubs/x/matches')).map((r) => r['id']), [1, 2]);
    });
  });
}
