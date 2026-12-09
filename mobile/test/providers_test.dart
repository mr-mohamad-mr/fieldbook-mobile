import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:fieldbook_mobile/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  test(
    'session starts from the stored token and signs out wiping local data',
    () async {
      final env = TestEnv();
      env.seedBasics();
      final c = env.container();
      addTearDown(c.dispose);
      expect(c.read(sessionProvider), 'tok');
      await c.read(sessionProvider.notifier).signOut();
      expect(c.read(sessionProvider), isNull);
      expect(env.store.token, isNull);
      expect(env.db.customers(), isEmpty);
    },
  );

  test('session expiry keeps local data and queued edits', () async {
    final env = TestEnv();
    env.seedBasics();
    Repository(env.db).addCustomer(name: 'Offline Olga');
    final c = env.container();
    addTearDown(c.dispose);
    await c.read(sessionProvider.notifier).sessionExpired();
    expect(c.read(sessionProvider), isNull);
    expect(env.db.customers(), hasLength(2));
    expect(env.db.outboxCount(), 1);
  });

  test('signIn stores the token', () async {
    final env = TestEnv(token: null);
    final c = env.container();
    addTearDown(c.dispose);
    expect(c.read(sessionProvider), isNull);
    await c.read(sessionProvider.notifier).signIn('abc');
    expect(c.read(sessionProvider), 'abc');
    expect(env.store.token, 'abc');
  });

  test('data providers follow the revision counter', () {
    final env = TestEnv();
    final c = env.container();
    addTearDown(c.dispose);
    expect(c.read(customersProvider), isEmpty);
    env.db.putCustomer(const Customer(id: 'x', name: 'X', version: 1));
    expect(
      c.read(customersProvider),
      isEmpty,
    ); // cached until the revision moves
    c.read(dataRevisionProvider.notifier).bump();
    expect(c.read(customersProvider), hasLength(1));
  });

  test('sync pushes the outbox, applies the result and reports', () async {
    final env = TestEnv();
    Repository(env.db).addCustomer(name: 'Ann');
    final c = env.container();
    addTearDown(c.dispose);
    await c.read(syncControllerProvider.notifier).sync();
    expect(env.api.received, hasLength(1));
    expect(env.db.outboxCount(), 0);
    expect(c.read(syncControllerProvider).syncing, isFalse);
    expect(c.read(syncControllerProvider).message, '1 sent');
    expect(c.read(pendingCountProvider), 0);
  });

  test('offline sync keeps edits and says so', () async {
    final env = TestEnv();
    env.api.offline = true;
    Repository(env.db).addCustomer(name: 'Ann');
    final c = env.container();
    addTearDown(c.dispose);
    await c.read(syncControllerProvider.notifier).sync();
    expect(c.read(syncControllerProvider).lastReport!.offline, isTrue);
    expect(c.read(syncControllerProvider).message, startsWith('Offline'));
    expect(env.db.outboxCount(), 1);
  });

  test('sync does nothing while signed out', () async {
    final env = TestEnv(token: null);
    Repository(env.db).addCustomer(name: 'Ann');
    final c = env.container();
    addTearDown(c.dispose);
    await c.read(syncControllerProvider.notifier).sync();
    expect(env.api.received, isEmpty);
  });

  test('unauthorized sync signs the user out but keeps data', () async {
    final env = TestEnv();
    Repository(env.db).addCustomer(name: 'Ann');
    final c = env.container();
    addTearDown(c.dispose);
    final api = _Unauthorized();
    final c2 = ProviderContainer(
      overrides: [...env.overrides, syncApiProvider.overrideWithValue(api)],
    );
    addTearDown(c2.dispose);
    await c2.read(syncControllerProvider.notifier).sync();
    expect(c2.read(sessionProvider), isNull);
    expect(env.db.outboxCount(), 1);
  });

  test('MemorySessionStore round trip', () async {
    final s = MemorySessionStore();
    await s.save(token: 't');
    await s.setBaseUrl('http://x');
    expect((s.token, s.baseUrl), ('t', 'http://x'));
    await s.clear();
    expect(s.token, isNull);
  });
}

class _Unauthorized extends FakeApi {
  @override
  Future<PushResponse> push(List<Map<String, dynamic>> mutations) async =>
      throw Unauthorized();
}
