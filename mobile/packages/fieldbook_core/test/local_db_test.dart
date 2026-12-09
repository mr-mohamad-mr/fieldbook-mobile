import "dart:io";
import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:test/test.dart';

void main() {
  late LocalDb db;
  setUp(() => db = LocalDb.inMemory());
  tearDown(() => db.close());

  test('customers: put, get, list sorted case-insensitively, delete', () {
    db.putCustomer(const Customer(id: '2', name: 'bob', version: 1));
    db.putCustomer(const Customer(id: '1', name: 'Alice', version: 1));
    db.putCustomer(const Customer(id: '3', name: 'Carl', version: 1));
    expect(db.customers().map((c) => c.name), ['Alice', 'bob', 'Carl']);
    expect(db.customer('2')!.name, 'bob');
    db.deleteCustomer('2');
    expect(db.customer('2'), isNull);
    expect(db.customers(), hasLength(2));
  });

  test('customer round trip keeps pending and version', () {
    db.putCustomer(const Customer(
        id: 'x',
        name: 'N',
        phone: 'p',
        email: 'e@example.com',
        address: 'a',
        notes: 'n',
        version: 4,
        pending: true));
    final c = db.customer('x')!;
    expect((c.phone, c.email, c.address, c.notes, c.version, c.pending),
        ('p', 'e@example.com', 'a', 'n', 4, true));
  });

  test('services round trip', () {
    db.putService(const Service(
        id: 's',
        name: 'Clean',
        description: 'd',
        durationMinutes: 60,
        priceCents: 1234,
        version: 2));
    final s = db.service('s')!;
    expect((s.name, s.description, s.durationMinutes, s.priceCents, s.version),
        ('Clean', 'd', 60, 1234, 2));
    expect(db.services(), hasLength(1));
    db.deleteService('s');
    expect(db.service('s'), isNull);
  });

  Job job(String id, int h,
          {String cust = 'c', JobStatus st = JobStatus.scheduled}) =>
      Job(
          id: id,
          customerId: cust,
          serviceId: 's',
          status: st,
          startsAt: DateTime.utc(2026, 12, 10, h),
          endsAt: DateTime.utc(2026, 12, 10, h + 1),
          version: 1);

  test('jobs ordered by start, filtered by customer', () {
    db.putJob(job('b', 11));
    db.putJob(job('a', 9));
    db.putJob(job('c', 10, cust: 'other'));
    expect(db.jobs().map((j) => j.id), ['a', 'c', 'b']);
    expect(db.jobs(customerId: 'c').map((j) => j.id), ['a', 'b']);
  });

  test('jobsBetween uses a half-open window', () {
    db.putJob(job('a', 9));
    db.putJob(job('b', 10));
    final r = db.jobsBetween(
        DateTime.utc(2026, 12, 10, 10), DateTime.utc(2026, 12, 10, 11));
    expect(r.map((j) => j.id), ['b']);
    expect(
        db.jobsBetween(
            DateTime.utc(2026, 12, 10, 8), DateTime.utc(2026, 12, 10, 9)),
        isEmpty);
  });

  test('job status and times survive storage', () {
    db.putJob(job('a', 9, st: JobStatus.inProgress));
    final j = db.job('a')!;
    expect(j.status, JobStatus.inProgress);
    expect(j.startsAt, DateTime.utc(2026, 12, 10, 9));
    expect(db.job('missing'), isNull);
  });

  test('outbox keeps order, supports lookup and removal', () {
    for (var i = 0; i < 3; i++) {
      db.enqueue(
          idempotencyKey: 'key-$i',
          entity: Entity.customer,
          op: Op.create,
          entityId: 'e$i',
          clientUpdatedAt: DateTime.utc(2026),
          data: {'n': i});
    }
    expect(
        db.outbox().map((o) => o.idempotencyKey), ['key-0', 'key-1', 'key-2']);
    expect(db.outbox(limit: 2), hasLength(2));
    expect(db.outbox(entityId: 'e1').single.data, {'n': 1});
    expect(db.outboxCount(), 3);
    db.removeOutbox('key-1');
    expect(db.outboxCount(), 2);
  });

  test('outbox idempotency keys are unique', () {
    db.enqueue(
        idempotencyKey: 'k',
        entity: Entity.job,
        op: Op.create,
        entityId: 'a',
        clientUpdatedAt: DateTime.utc(2026),
        data: {});
    expect(
        () => db.enqueue(
            idempotencyKey: 'k',
            entity: Entity.job,
            op: Op.create,
            entityId: 'b',
            clientUpdatedAt: DateTime.utc(2026),
            data: {}),
        throwsA(anything));
  });

  test('recordAttempt and replaceOutboxData and rebase', () {
    db.enqueue(
        idempotencyKey: 'k',
        entity: Entity.job,
        op: Op.update,
        entityId: 'a',
        baseVersion: 1,
        clientUpdatedAt: DateTime.utc(2026),
        data: {'x': 1});
    db.recordAttempt('k', 'server 503');
    db.replaceOutboxData('k', {'x': 2}, DateTime.utc(2027));
    db.rebaseOutbox('a', 5);
    final o = db.outbox().single;
    expect([
      o.attempts,
      o.lastError,
      Map.of(o.data),
      o.baseVersion
    ], [
      1,
      'server 503',
      {'x': 2},
      5
    ]);
    expect(o.clientUpdatedAt, DateTime.utc(2027));
  });

  test('rebase leaves creates (no base version) alone', () {
    db.enqueue(
        idempotencyKey: 'k',
        entity: Entity.job,
        op: Op.create,
        entityId: 'a',
        clientUpdatedAt: DateTime.utc(2026),
        data: {});
    db.rebaseOutbox('a', 9);
    expect(db.outbox().single.baseVersion, isNull);
  });

  test('removeOutboxFor filters by op', () {
    db.enqueue(
        idempotencyKey: 'k1',
        entity: Entity.job,
        op: Op.update,
        entityId: 'a',
        baseVersion: 1,
        clientUpdatedAt: DateTime.utc(2026),
        data: {});
    db.enqueue(
        idempotencyKey: 'k2',
        entity: Entity.job,
        op: Op.status,
        entityId: 'a',
        clientUpdatedAt: DateTime.utc(2026),
        data: {});
    db.removeOutboxFor('a', ops: {Op.update});
    expect(db.outbox().single.op, Op.status);
    db.removeOutboxFor('a');
    expect(db.outboxCount(), 0);
  });

  test('cursor and last sync default and persist', () {
    expect(db.cursor, 0);
    expect(db.lastSyncAt, isNull);
    db.cursor = 42;
    db.lastSyncAt = DateTime.utc(2026, 12, 9, 6);
    expect(db.cursor, 42);
    expect(db.lastSyncAt, DateTime.utc(2026, 12, 9, 6));
  });

  test('conflict log newest first', () {
    db.logConflict(
        entity: Entity.job,
        entityId: 'a',
        resolution: 'server_wins',
        reason: 'r1',
        fields: ['notes'],
        at: DateTime.utc(2026));
    db.logConflict(
        entity: Entity.customer,
        entityId: 'b',
        resolution: 'rejected',
        reason: 'r2',
        fields: [],
        at: DateTime.utc(2026));
    final c = db.conflicts();
    expect(c.map((x) => x.reason), ['r2', 'r1']);
    expect(c.last.fields, ['notes']);
    db.clearConflicts();
    expect(db.conflicts(), isEmpty);
  });

  test('transaction rolls back on error', () {
    expect(
        () => db.transaction(() {
              db.putCustomer(const Customer(id: '1', name: 'A', version: 1));
              throw StateError('x');
            }),
        throwsStateError);
    expect(db.customers(), isEmpty);
  });

  test('wipe keeps the outbox unless asked', () {
    db.putCustomer(const Customer(id: '1', name: 'A', version: 1));
    db.cursor = 5;
    db.enqueue(
        idempotencyKey: 'k',
        entity: Entity.customer,
        op: Op.create,
        entityId: '1',
        clientUpdatedAt: DateTime.utc(2026),
        data: {});
    db.wipe();
    expect(db.customers(), isEmpty);
    expect(db.cursor, 0);
    expect(db.outboxCount(), 1);
    db.wipe(includeOutbox: true);
    expect(db.outboxCount(), 0);
  });

  test('schema is created once and reopening a file keeps data', () {
    final dir = DateTime.now().microsecondsSinceEpoch;
    final path = '${Directory.systemTemp.path}/fb_$dir.db';
    final a = LocalDb.open(path);
    a.putCustomer(const Customer(id: '1', name: 'Persisted', version: 1));
    a.close();
    final b = LocalDb.open(path);
    expect(b.customer('1')!.name, 'Persisted');
    b.close();
    File(path).deleteSync();
  });
}
