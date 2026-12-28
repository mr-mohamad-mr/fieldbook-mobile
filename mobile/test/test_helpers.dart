import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:fieldbook_mobile/app.dart';
import 'package:fieldbook_mobile/screens/login_screen.dart';
import 'package:fieldbook_mobile/state/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:http/testing.dart';

/// Accepts every mutation and echoes it back as the server record. Optionally offline.
class FakeApi implements SyncApi {
  bool offline = false;
  final List<Map<String, dynamic>> received = [];
  final Map<String, int> _versions = {};

  /// Server copy of a row the test seeded straight into the local database.
  Map<String, dynamic>? Function(String entity, String id)? seedRecord;

  @override
  Future<PushResponse> push(List<Map<String, dynamic>> mutations) async {
    if (offline) throw NetworkError('offline');
    final results = <MutationResult>[];
    for (final m in mutations) {
      received.add(m);
      final id = m['id'] as String;
      final v = (_versions[id] ?? 0) + 1;
      _versions[id] = v;
      results.add(
        MutationResult(
          idempotencyKey: m['idempotency_key'] as String,
          status: 'applied',
          record: SyncRecord(
            entity: m['entity'] as String,
            id: id,
            seq: received.length,
            version: v,
            deletedAt: m['op'] == 'delete' ? DateTime.utc(2026) : null,
            data: m['op'] == 'delete' ? null : _data(m, v),
          ),
        ),
      );
    }
    return PushResponse(results, received.length);
  }

  /// Full server-side copy per id, so patch-style updates and status changes echo complete records.
  final Map<String, Map<String, dynamic>> _records = {};

  Map<String, dynamic> _data(Map<String, dynamic> m, int v) {
    final id = m['id'] as String;
    final d = (m['data'] as Map).cast<String, dynamic>();
    final rec = _records.putIfAbsent(
      id,
      () =>
          seedRecord?.call(m['entity'] as String, id) ??
          {if (m['entity'] == 'job') 'status': 'scheduled'},
    );
    rec
      ..addAll(d)
      ..['id'] = id
      ..['version'] = v;
    return Map<String, dynamic>.from(rec);
  }

  @override
  Future<ChangesResponse> changes(int since, {int limit = 200}) async {
    if (offline) throw NetworkError('offline');
    return ChangesResponse(const [], since, false);
  }
}

class TestEnv {
  TestEnv({String? token = 'tok'})
    : db = LocalDb.inMemory(),
      api = FakeApi(),
      store = MemorySessionStore(token: token) {
    api.seedRecord = (entity, id) {
      if (entity != 'job') return null;
      final j = db.job(id);
      if (j == null) return null;
      return {'status': j.status.wire, 'version': j.version, ...j.toData()};
    };
  }

  final LocalDb db;
  final FakeApi api;
  final MemorySessionStore store;

  List<Override> get overrides => overridesWith();

  /// The standard overrides, optionally swapping in another [SyncApi].
  ///
  /// Riverpod 3 rejects a provider overridden twice in one container, so a
  /// test that needs a different API passes it here instead of appending a
  /// second `syncApiProvider` override.
  List<Override> overridesWith({SyncApi? syncApi}) => [
    dbProvider.overrideWithValue(db),
    sessionStoreProvider.overrideWithValue(store),
    syncApiProvider.overrideWithValue(syncApi ?? api),
    syncIntervalProvider.overrideWithValue(null),
  ];

  Widget app() =>
      ProviderScope(overrides: overrides, child: const FieldBookApp());

  ProviderContainer container() => ProviderContainer(overrides: overrides);

  /// A customer, a service and a job tomorrow at 09:00 local time.
  ({Customer customer, Service service}) seedBasics() {
    const c = Customer(
      id: 'c1',
      name: 'Ann Lee',
      phone: '555-0100',
      version: 1,
    );
    const s = Service(
      id: 's1',
      name: 'Deep clean',
      durationMinutes: 90,
      priceCents: 12000,
      version: 1,
    );
    db.putCustomer(c);
    db.putService(s);
    return (customer: c, service: s);
  }

  Job seedJobToday({JobStatus status = JobStatus.scheduled, int hour = 9}) {
    final n = DateTime.now();
    final start = DateTime(n.year, n.month, n.day, hour).toUtc();
    final j = Job(
      id: 'j1',
      customerId: 'c1',
      serviceId: 's1',
      status: status,
      startsAt: start,
      endsAt: start.add(const Duration(minutes: 90)),
      version: 1,
    );
    db.putJob(j);
    return j;
  }
}

/// The login screen alone, optionally with a mocked auth backend.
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
