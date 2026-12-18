import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:fieldbook_mobile/screens/login_screen.dart';
import 'package:fieldbook_mobile/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'test_helpers.dart';

Widget loginApp(TestEnv env, {MockClient? client}) => ProviderScope(
  overrides: [
    ...env.overrides,
    if (client != null)
      authApiProvider.overrideWithValue(
        AuthApi(baseUrl: 'http://x', client: client),
      ),
  ],
  child: const MaterialApp(home: LoginScreen()),
);

void main() {
  testWidgets('empty submit shows required errors and does not call the API', (
    tester,
  ) async {
    var calls = 0;
    final env = TestEnv(token: null);
    await tester.pumpWidget(
      loginApp(
        env,
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pump();
    expect(find.text('Email is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('bad email is rejected', (tester) async {
    final env = TestEnv(token: null);
    await tester.pumpWidget(loginApp(env));
    await tester.enterText(find.byKey(const ValueKey('email')), 'nope');
    await tester.enterText(find.byKey(const ValueKey('password')), 'secret');
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pump();
    expect(find.text('Enter a valid email'), findsOneWidget);
  });

  testWidgets(
    'toggling to register shows business fields and enforces password length',
    (tester) async {
      final env = TestEnv(token: null);
      await tester.pumpWidget(loginApp(env));
      expect(find.byKey(const ValueKey('business')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('toggle-mode')));
      await tester.pump();
      expect(find.byKey(const ValueKey('business')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('business')),
        'Clean Co',
      );
      await tester.enterText(find.byKey(const ValueKey('fullName')), 'Ann');
      await tester.enterText(
        find.byKey(const ValueKey('email')),
        'a@example.com',
      );
      await tester.enterText(find.byKey(const ValueKey('password')), 'short');
      await tester.tap(find.byKey(const ValueKey('submit')));
      await tester.pump();
      expect(find.text('Use at least 8 characters'), findsOneWidget);
    },
  );

  testWidgets('wrong password shows the server message', (tester) async {
    final env = TestEnv(token: null);
    await tester.pumpWidget(
      loginApp(
        env,
        client: MockClient(
          (_) async =>
              http.Response('{"detail":"Incorrect email or password"}', 401),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('email')),
      'a@example.com',
    );
    await tester.enterText(find.byKey(const ValueKey('password')), 'wrongpass');
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('login-error')), findsOneWidget);
    expect(find.text('Incorrect email or password'), findsOneWidget);
    expect(env.store.token, isNull);
  });

  testWidgets('throttled sign-in shows how long to wait', (tester) async {
    final env = TestEnv(token: null);
    await tester.pumpWidget(
      loginApp(
        env,
        client: MockClient(
          (_) async => http.Response(
            '{"detail":"Too many failed sign-in attempts. Try again later."}',
            429,
            headers: {'retry-after': '840'},
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('email')),
      'a@example.com',
    );
    await tester.enterText(find.byKey(const ValueKey('password')), 'secret123');
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(
      find.text('Too many failed sign-in attempts. Try again in 14 minutes.'),
      findsOneWidget,
    );
    expect(env.store.token, isNull);
  });

  testWidgets('unreachable server shows a connection message', (tester) async {
    final env = TestEnv(token: null);
    await tester.pumpWidget(
      loginApp(
        env,
        client: MockClient((_) async => throw http.ClientException('down')),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('email')),
      'a@example.com',
    );
    await tester.enterText(find.byKey(const ValueKey('password')), 'secret123');
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cannot reach the server'), findsOneWidget);
  });

  testWidgets('successful login stores the token', (tester) async {
    final env = TestEnv(token: null);
    await tester.pumpWidget(
      loginApp(
        env,
        client: MockClient(
          (_) async => http.Response('{"access_token":"jwt-1"}', 200),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('email')),
      'a@example.com',
    );
    await tester.enterText(find.byKey(const ValueKey('password')), 'secret123');
    await tester.tap(find.byKey(const ValueKey('submit')));
    await tester.pumpAndSettle();
    expect(env.store.token, 'jwt-1');
  });
}
