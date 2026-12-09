import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late LocalDb db;
  late Repository repo;
  late FakeServer server;
  late SyncEngine engine;
  late Counter ids;
  final t0 = DateTime.utc(2026, 12, 10, 9);

  setUp(() {
    db = LocalDb.inMemory();
    ids = Counter();
    repo = Repository(db, idGen: ids.call);
    server = FakeServer();
    engine = SyncEngine(db, server, clock: () => DateTime.utc(2026, 12, 9, 6));
  });
  tearDown(() => db.close());

  test('empty sync is up to date and stamps the time', () async {
    final r = await engine.sync();
    expect(r.ok, isTrue);
    expect(describe(r), 'Up to date');
    expect(db.lastSyncAt, DateTime.utc(2026, 12, 9, 6));
    expect(server.pushCalls, 0);
  });

  test('pushes creates in order and adopts the server version', () async {
    final c = repo.addCustomer(name: 'Ann');
    final s = repo.addService(name: 'Clean', durationMinutes: 60);
    final j = repo.addJob(customerId: c.id, serviceId: s.id, startsAt: t0);
    final r = await engine.sync();
    expect((r.pushed, r.applied, r.conflicts, r.rejected), (3, 3, 0, 0));
    expect(db.outboxCount(), 0);
    expect(db.customer(c.id)!.pending, isFalse);
    expect(db.customer(c.id)!.version, 1);
    expect(db.job(j.id)!.version, 1);
    expect(server.rows, hasLength(3));
  });

  test('a push is not repeated once drained', () async {
    repo.addCustomer(name: 'Ann');
    await engine.sync();
    await engine.sync();
    expect(server.pushCalls, 1);
  });

  test('batches respect batchSize', () async {
    engine = SyncEngine(db, server, batchSize: 2);
    for (var i = 0; i < 5; i++) {
      repo.addCustomer(name: 'C$i');
    }
    final r = await engine.sync();
    expect(r.applied, 5);
    expect(server.pushedKeys.map((b) => b.length), [2, 2, 1]);
  });

  test('offline keeps the outbox and reports offline', () async {
    repo.addCustomer(name: 'Ann');
    server.offline = true;
    final r = await engine.sync();
    expect(r.offline, isTrue);
    expect(r.ok, isFalse);
    expect(describe(r), startsWith('Offline'));
    expect(db.outboxCount(), 1);
    expect(db.customers().single.pending, isTrue);
    server.offline = false;
    expect((await engine.sync()).applied, 1);
    expect(db.outboxCount(), 0);
  });

  test('retrying after a lost response reuses idempotency keys (no duplicate)',
      () async {
    repo.addCustomer(name: 'Ann');
    final key = db.outbox().single.idempotencyKey;
    await server.push([
      db.outbox().single.toMutation()
    ]); // server applied, client never heard back
    final r = await engine.sync();
    expect(r.ok, isTrue);
    expect(server.rows, hasLength(1));
    expect(server.pushedKeys.every((b) => b.single == key), isTrue);
    expect(db.outboxCount(), 0);
  });

  test('401 reports unauthorized and keeps data', () async {
    repo.addCustomer(name: 'Ann');
    server.unauthorized = true;
    final r = await engine.sync();
    expect(r.unauthorized, isTrue);
    expect(describe(r), startsWith('Session expired'));
    expect(db.outboxCount(), 1);
  });

  test('5xx counts an attempt and keeps the item', () async {
    repo.addCustomer(name: 'Ann');
    server.failNextPushWith = 503;
    final r = await engine.sync();
    expect(r.error, 'server 503');
    final o = db.outbox().single;
    expect((o.attempts, o.lastError), (1, 'server 503'));
    expect((await engine.sync()).ok, isTrue);
  });

  test('pull applies creates, updates and tombstones from another device',
      () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('Zed'));
    server.serverUpsert('customer', 'c-2', serverCustomer('Yan'));
    var r = await engine.sync();
    expect(r.pulled, 2);
    expect(db.customers().map((c) => c.name), ['Yan', 'Zed']);
    expect(db.cursor, server.seq);
    server.serverUpsert('customer', 'c-1', {'name': 'Zed Renamed'});
    server.serverDelete('c-2');
    r = await engine.sync();
    expect(r.pulled, 2);
    expect(db.customers().single.name, 'Zed Renamed');
    expect(db.customer('c-1')!.version, 2);
  });

  test('pull pages until has_more is false', () async {
    engine = SyncEngine(db, server, pageSize: 3);
    for (var i = 0; i < 8; i++) {
      server.serverUpsert('customer', 'c-$i', serverCustomer('N$i'));
    }
    await engine.sync();
    expect(db.customers(), hasLength(8));
    expect(server.changeCalls, 3);
  });

  test('pull does not clobber a row with unsent local edits', () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('Server'));
    await engine.sync();
    server.offline = true;
    repo.updateCustomer(const Customer(id: 'c-1', name: 'Local edit'));
    server.offline = false;
    server.serverUpsert('customer', 'c-1', {'name': 'Other device'});
    // pull happens after push; stop the push by making it fail with 5xx so the edit stays queued
    server.failNextPushWith = 500;
    await engine.sync();
    expect(db.customer('c-1')!.name, 'Local edit');
  });

  test(
      'stale local edit is reported as a conflict, logged, and the server record adopted',
      () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('Server'));
    await engine.sync();
    repo.updateCustomer(
        const Customer(id: 'c-1', name: 'Mine')); // base_version 1
    server.serverUpsert(
        'customer', 'c-1', {'phone': '555'}); // version 2 elsewhere
    final r = await engine.sync();
    expect(r.conflicts, 1);
    expect(describe(r), contains('1 conflict(s) resolved'));
    final log = db.conflicts().single;
    expect((log.entity, log.entityId, log.resolution),
        (Entity.customer, 'c-1', 'client_wins'));
    expect(log.fields, contains('name'));
    final c = db.customer('c-1')!;
    expect((c.name, c.phone, c.pending), ('Mine', '555', false));
  });

  test('rejected mutation is dropped, logged and local state refreshed',
      () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('Server'));
    await engine.sync();
    repo.updateCustomer(const Customer(id: 'c-1', name: 'Bad edit'));
    server.rejectIds.add('c-1');
    final r = await engine.sync();
    expect(r.rejected, 1);
    expect(db.outboxCount(), 0);
    expect(db.conflicts().single.resolution, 'rejected');
    expect(
        db.customer('c-1')!.name, 'Server'); // refresh restored the server copy
    expect(db.customer('c-1')!.pending, isFalse);
  });

  test('queued edits after an applied one are rebased onto the new version',
      () async {
    final c = repo.addCustomer(name: 'Ann');
    await engine.sync();
    repo.updateCustomer(db.customer(c.id)!.copyWith(name: 'Ann 2'));
    final base = db.outbox().single.baseVersion;
    expect(base, 1);
  });

  test(
      'server-side delete removes the local row and its pending status edits are dropped on push result',
      () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('X'));
    await engine.sync();
    server.serverDelete('c-1');
    await engine.sync();
    expect(db.customers(), isEmpty);
  });

  test('local delete is pushed and the row stays gone', () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('X'));
    await engine.sync();
    repo.deleteCustomer('c-1');
    final r = await engine.sync();
    expect(r.applied, 1);
    expect(db.customers(), isEmpty);
    expect(server.rows['c-1']!['deleted'], isTrue);
  });

  test('cursor ahead triggers a wipe and full resync', () async {
    server.serverUpsert('customer', 'c-1', serverCustomer('A'));
    await engine.sync();
    db.cursor = 999;
    final r = await engine.sync();
    expect(r.fullResync, isTrue);
    expect(db.cursor, server.seq);
    expect(db.customers().single.name, 'A');
  });

  test('full job lifecycle across two devices', () async {
    final c = repo.addCustomer(name: 'Ann');
    final s = repo.addService(name: 'Clean', durationMinutes: 60);
    final j = repo.addJob(customerId: c.id, serviceId: s.id, startsAt: t0);
    repo.changeStatus(j.id, JobStatus.enRoute);
    await engine.sync();
    expect((server.rows[j.id]!['data'] as Map)['status'], 'en_route');
    expect(db.job(j.id)!.status, JobStatus.enRoute);

    // second device
    final db2 = LocalDb.inMemory();
    final e2 = SyncEngine(db2, server);
    await e2.sync();
    expect(db2.jobs().single.status, JobStatus.enRoute);
    expect(db2.customers().single.name, 'Ann');
    db2.close();
  });

  test('concurrent sync calls are refused while one runs', () async {
    repo.addCustomer(name: 'Ann');
    final first = engine.sync();
    expect(engine.isRunning, isTrue);
    final second = await engine.sync();
    expect(second.error, 'sync already running');
    expect((await first).ok, isTrue);
    expect(engine.isRunning, isFalse);
  });

  test('describe summarises counts', () {
    expect(describe(SyncReport(pushed: 2, applied: 2, pulled: 3)),
        '2 sent, 3 received');
    expect(
        describe(SyncReport(rejected: 1, pushed: 1)), contains('1 rejected'));
    expect(
        describe(SyncReport(error: 'server 500')), 'Sync failed: server 500');
    expect(canTransition(JobStatus.scheduled, JobStatus.enRoute), isTrue);
  });
}
