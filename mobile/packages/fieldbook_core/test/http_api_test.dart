import 'dart:convert';
import 'dart:io';

import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

http.Response json(int status, Object body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

void main() {
  HttpSyncApi api(MockClient c) => HttpSyncApi(
      baseUrl: 'https://api.example.com/', token: () => 'tok', client: c);

  test('push sends bearer token, JSON body and parses results', () async {
    late http.Request seen;
    final a = api(MockClient((r) async {
      seen = r;
      return json(200, {
        'cursor': 7,
        'results': [
          {
            'idempotency_key': 'k1',
            'status': 'applied',
            'applied': true,
            'record': {
              'entity': 'customer',
              'id': 'i',
              'seq': 7,
              'version': 1,
              'updated_at': 'x',
              'deleted_at': null,
              'data': {'id': 'i', 'name': 'A'}
            },
            'overlaps': ['j1'],
          },
          {
            'idempotency_key': 'k2',
            'status': 'rejected',
            'applied': false,
            'error': {'code': 'validation_error', 'message': 'bad'}
          },
          {
            'idempotency_key': 'k3',
            'status': 'conflict',
            'applied': true,
            'conflict': {
              'resolution': 'server_wins',
              'reason': 'r',
              'fields': ['a']
            }
          },
        ],
      });
    }));
    final resp = await a.push([
      {'idempotency_key': 'k1'}
    ]);
    expect(seen.url.toString(), 'https://api.example.com/sync/push');
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(jsonDecode(seen.body), {
      'mutations': [
        {'idempotency_key': 'k1'}
      ]
    });
    expect(resp.cursor, 7);
    expect(resp.results[0].record!.data!['name'], 'A');
    expect(resp.results[0].overlaps, ['j1']);
    expect((resp.results[1].errorCode, resp.results[1].errorMessage),
        ('validation_error', 'bad'));
    expect(resp.results[2].conflict!['resolution'], 'server_wins');
  });

  test('changes passes since/limit and parses tombstones', () async {
    late Uri url;
    final a = api(MockClient((r) async {
      url = r.url;
      return json(200, {
        'cursor': 9,
        'has_more': true,
        'server_time': 'x',
        'changes': [
          {
            'entity': 'job',
            'id': 'j',
            'seq': 9,
            'version': 3,
            'updated_at': 'x',
            'deleted_at': '2026-12-09T00:00:00Z',
            'data': null
          }
        ],
      });
    }));
    final r = await a.changes(4, limit: 50);
    expect(url.queryParameters, {'since': '4', 'limit': '50'});
    expect(r.hasMore, isTrue);
    expect(r.changes.single.isTombstone, isTrue);
  });

  test('401 maps to Unauthorized', () async {
    final a = api(MockClient((_) async => json(401, {'detail': 'x'})));
    expect(a.push([{}]), throwsA(isA<Unauthorized>()));
    expect(a.changes(0), throwsA(isA<Unauthorized>()));
  });

  test('409 cursor_ahead maps to CursorAhead', () async {
    final a = api(MockClient((_) async => json(409, {
          'detail': {'code': 'cursor_ahead', 'message': 'm'}
        })));
    expect(a.changes(5), throwsA(isA<CursorAhead>()));
  });

  test('5xx and other 4xx map to ServerError', () async {
    final a = api(MockClient((_) async => json(503, {'detail': 'down'})));
    await expectLater(a.changes(0),
        throwsA(isA<ServerError>().having((e) => e.status, 'status', 503)));
    final b = api(MockClient((_) async => json(422, {'detail': 'bad'})));
    await expectLater(b.push([{}]),
        throwsA(isA<ServerError>().having((e) => e.status, 'status', 422)));
  });

  test('socket and client errors map to NetworkError', () async {
    final a =
        api(MockClient((_) async => throw const SocketException('no route')));
    await expectLater(a.changes(0), throwsA(isA<NetworkError>()));
    final b = api(MockClient((_) async => throw http.ClientException('reset')));
    await expectLater(b.push([{}]), throwsA(isA<NetworkError>()));
  });

  test('timeouts map to NetworkError', () async {
    final a = HttpSyncApi(
        baseUrl: 'https://x',
        token: () => 't',
        timeout: const Duration(milliseconds: 20),
        client: MockClient((_) => Future.delayed(
            const Duration(milliseconds: 300), () => json(200, {}))));
    await expectLater(a.changes(0), throwsA(isA<NetworkError>()));
  });

  group('AuthApi', () {
    test('login returns the token and posts credentials', () async {
      late http.Request seen;
      final a = AuthApi(
          baseUrl: 'https://x',
          client: MockClient((r) async {
            seen = r;
            return json(200, {'access_token': 'abc', 'token_type': 'bearer'});
          }));
      expect(await a.login('a@example.com', 'secret123'), 'abc');
      expect(seen.url.path, '/auth/login');
      expect(jsonDecode(seen.body),
          {'email': 'a@example.com', 'password': 'secret123'});
    });

    test('register posts the business and returns the token', () async {
      late http.Request seen;
      final a = AuthApi(
          baseUrl: 'https://x/',
          client: MockClient((r) async {
            seen = r;
            return json(201, {'access_token': 'new'});
          }));
      final t = await a.register(
          businessName: 'B',
          fullName: 'F',
          email: 'f@example.com',
          password: 'secret123',
          timezone: 'Asia/Tehran');
      expect(t, 'new');
      expect(seen.url.path, '/auth/register');
      expect(jsonDecode(seen.body)['timezone'], 'Asia/Tehran');
    });

    test('wrong password surfaces the server message', () async {
      final a = AuthApi(
          baseUrl: 'https://x',
          client: MockClient((_) async =>
              json(401, {'detail': 'Incorrect email or password'})));
      await expectLater(
          a.login('a@example.com', 'x'),
          throwsA(isA<ApiException>().having(
              (e) => e.message, 'message', 'Incorrect email or password')));
    });

    test('validation errors fall back to a generic message', () async {
      final a = AuthApi(
          baseUrl: 'https://x',
          client: MockClient((_) async => json(422, {
                'detail': [
                  {'msg': 'x'}
                ]
              })));
      await expectLater(a.login('a', 'b'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 422)));
    });

    test('throttled sign-in exposes 429 and the Retry-After wait', () async {
      final a = AuthApi(
          baseUrl: 'https://x',
          client: MockClient((_) async => http.Response(
                  jsonEncode({
                    'detail':
                        'Too many failed sign-in attempts. Try again later.'
                  }),
                  429,
                  headers: {
                    'content-type': 'application/json',
                    'retry-after': '120'
                  })));
      await expectLater(
          a.login('a@example.com', 'x'),
          throwsA(isA<ApiException>()
              .having((e) => e.isRateLimited, 'isRateLimited', isTrue)
              .having((e) => e.retryAfter, 'retryAfter',
                  const Duration(seconds: 120))
              .having((e) => e.message, 'message',
                  'Too many failed sign-in attempts. Try again later.')));
    });

    test('other errors carry no retryAfter', () async {
      final a = AuthApi(
          baseUrl: 'https://x',
          client: MockClient((_) async =>
              json(401, {'detail': 'Incorrect email or password'})));
      await expectLater(
          a.login('a@example.com', 'x'),
          throwsA(isA<ApiException>()
              .having((e) => e.isRateLimited, 'isRateLimited', isFalse)
              .having((e) => e.retryAfter, 'retryAfter', isNull)));
    });

    test('parseRetryAfter accepts delta-seconds only', () {
      expect(parseRetryAfter('0'), Duration.zero);
      expect(parseRetryAfter(' 45 '), const Duration(seconds: 45));
      expect(parseRetryAfter(null), isNull);
      expect(parseRetryAfter('-3'), isNull);
      expect(parseRetryAfter('soon'), isNull);
      expect(parseRetryAfter('Wed, 21 Oct 2015 07:28:00 GMT'), isNull);
    });

    test('network failures are NetworkError', () async {
      final a = AuthApi(
          baseUrl: 'https://x',
          client: MockClient((_) async => throw const SocketException('x')));
      await expectLater(a.login('a', 'b'), throwsA(isA<NetworkError>()));
    });
  });
}
