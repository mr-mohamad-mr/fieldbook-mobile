import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  late LocalDb db;
  late Repository repo;
  late Counter ids;
  var now = DateTime.utc(2026, 12, 9, 6);

  setUp(() {
    db = LocalDb.inMemory();
    ids = Counter();
    repo = Repository(db, clock: () => now, idGen: ids.call);
  });
  tearDown(() => db.close());

  test('newId looks like a v4 UUID and is unique', () {
    final re = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    final seen = <String>{};
    for (var i = 0; i < 200; i++) {
      final id = newId();
      expect(id, matches(re));
      seen.add(id);
    }
    expect(seen, hasLength(200));
  });

  group('customers', () {
    test('add writes the row as pending and queues one create', () {
      final c = repo.addCustomer(name: '  Ann ', phone: '123');
      expect(db.customer(c.id)!.pending, isTrue);
      expect(db.customer(c.id)!.name, 'Ann');
      final o = db.outbox().single;
      expect((o.op, o.entity, o.entityId), (Op.create, Entity.customer, c.id));
      expect(o.baseVersion, isNull);
      expect(o.data['name'], 'Ann');
    });
    test('add rejects blank name', () {
      expect(() => repo.addCustomer(name: '  '), throwsArgumentError);
      expect(db.outboxCount(), 0);
    });
    test('editing an unsynced customer folds into the create', () {
      final c = repo.addCustomer(name: 'Ann');
      repo.updateCustomer(c.copyWith(name: 'Anna'));
      repo.updateCustomer(c.copyWith(name: 'Annabel'));
      final o = db.outbox().single;
      expect((o.op, o.data['name']), (Op.create, 'Annabel'));
    });
    test(
        'editing a synced customer queues an update with the base version, then folds',
        () {
      db.putCustomer(const Customer(id: 'c1', name: 'Old', version: 3));
      repo.updateCustomer(const Customer(id: 'c1', name: 'New'));
      repo.updateCustomer(const Customer(id: 'c1', name: 'Newer', phone: '9'));
      final o = db.outbox().single;
      expect((o.op, o.baseVersion, o.data['name'], o.data['phone']),
          (Op.update, 3, 'Newer', '9'));
      expect(
          o.data.keys.toSet(), {'name', 'phone'}); // only changed fields travel
      expect(db.customer('c1')!.version, 3);
      expect(db.customer('c1')!.pending, isTrue);
    });
    test('a no-op edit queues nothing and leaves the row clean', () {
      db.putCustomer(const Customer(id: 'c1', name: 'Same', version: 3));
      repo.updateCustomer(const Customer(id: 'c1', name: 'Same'));
      expect(db.outboxCount(), 0);
      expect(db.customer('c1')!.pending, isFalse);
    });
    test('update of a missing customer throws NotFound', () {
      expect(() => repo.updateCustomer(const Customer(id: 'zz', name: 'x')),
          throwsA(isA<NotFound>()));
    });
    test('deleting an unsynced customer leaves nothing to push', () {
      final c = repo.addCustomer(name: 'Ann');
      repo.deleteCustomer(c.id);
      expect(db.customer(c.id), isNull);
      expect(db.outboxCount(), 0);
    });
    test('deleting a synced customer drops queued edits and queues a delete',
        () {
      db.putCustomer(const Customer(id: 'c1', name: 'A', version: 2));
      repo.updateCustomer(const Customer(id: 'c1', name: 'B'));
      repo.deleteCustomer('c1');
      final o = db.outbox().single;
      expect((o.op, o.baseVersion), (Op.delete, 2));
      expect(db.customer('c1'), isNull);
    });
    test('delete of a missing customer throws', () {
      expect(() => repo.deleteCustomer('nope'), throwsA(isA<NotFound>()));
    });
  });

  group('services', () {
    test('add validates and queues', () {
      final s =
          repo.addService(name: 'Clean', durationMinutes: 90, priceCents: 5000);
      expect(db.service(s.id)!.pending, isTrue);
      expect(db.outbox().single.data['duration_minutes'], 90);
    });
    test('add rejects bad input', () {
      expect(() => repo.addService(name: '', durationMinutes: 30),
          throwsArgumentError);
      expect(() => repo.addService(name: 'x', durationMinutes: 0),
          throwsArgumentError);
      expect(() => repo.addService(name: 'x', durationMinutes: 1441),
          throwsArgumentError);
      expect(
          () => repo.addService(name: 'x', durationMinutes: 30, priceCents: -1),
          throwsArgumentError);
    });
    test('update and delete synced service', () {
      db.putService(
          const Service(id: 's1', name: 'A', durationMinutes: 30, version: 1));
      repo.updateService(
          const Service(id: 's1', name: 'B', durationMinutes: 45));
      expect(db.outbox().single.op, Op.update);
      repo.deleteService('s1');
      expect(db.outbox().single.op, Op.delete);
    });
  });

  group('jobs', () {
    late Customer cust;
    late Service svc;
    final nine = DateTime.utc(2026, 12, 10, 9);
    setUp(() {
      db.putCustomer(const Customer(id: 'c1', name: 'Ann', version: 1));
      db.putService(const Service(
          id: 's1', name: 'Clean', durationMinutes: 90, version: 1));
      cust = db.customer('c1')!;
      svc = db.service('s1')!;
    });

    test('add defaults the end from the service duration', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      expect(j.endsAt, DateTime.utc(2026, 12, 10, 10, 30));
      expect(j.status, JobStatus.scheduled);
      expect(db.outbox().single.data['ends_at'], '2026-12-10T10:30:00.000Z');
    });
    test('add requires existing customer and service', () {
      expect(
          () => repo.addJob(customerId: 'x', serviceId: svc.id, startsAt: nine),
          throwsA(isA<NotFound>()));
      expect(
          () =>
              repo.addJob(customerId: cust.id, serviceId: 'x', startsAt: nine),
          throwsA(isA<NotFound>()));
    });
    test('add rejects end before start', () {
      expect(
          () => repo.addJob(
              customerId: cust.id,
              serviceId: svc.id,
              startsAt: nine,
              endsAt: nine),
          throwsArgumentError);
    });
    test('overlapping add throws unless allowed', () {
      repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      expect(
          () => repo.addJob(
              customerId: cust.id,
              serviceId: svc.id,
              startsAt: nine.add(const Duration(minutes: 30))),
          throwsA(isA<OverlapException>()));
      repo.addJob(
          customerId: cust.id,
          serviceId: svc.id,
          startsAt: nine.add(const Duration(minutes: 30)),
          allowOverlap: true);
      expect(db.jobs(), hasLength(2));
    });
    test('back-to-back jobs do not overlap', () {
      repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      repo.addJob(
          customerId: cust.id,
          serviceId: svc.id,
          startsAt: DateTime.utc(2026, 12, 10, 10, 30));
      expect(db.jobs(), hasLength(2));
    });
    test('cancelled jobs free their slot', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      repo.changeStatus(j.id, JobStatus.cancelled);
      repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      expect(db.jobs(), hasLength(2));
    });
    test('changeStatus validates the state machine', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      expect(() => repo.changeStatus(j.id, JobStatus.completed),
          throwsA(isA<InvalidTransition>()));
      expect(db.job(j.id)!.status, JobStatus.scheduled);
      repo.changeStatus(j.id, JobStatus.enRoute);
      expect(db.job(j.id)!.status, JobStatus.enRoute);
    });
    test(
        'status mutations queue separately, in order, with base version for synced jobs',
        () {
      db.putJob(Job(
          id: 'j1',
          customerId: 'c1',
          serviceId: 's1',
          status: JobStatus.scheduled,
          startsAt: nine,
          endsAt: nine.add(const Duration(hours: 1)),
          version: 4));
      repo.changeStatus('j1', JobStatus.enRoute);
      repo.changeStatus('j1', JobStatus.inProgress);
      final q = db.outbox();
      expect(q.map((o) => o.data['status']), ['en_route', 'in_progress']);
      expect(q.every((o) => o.op == Op.status && o.baseVersion == 4), isTrue);
    });
    test('status on an unsynced job omits base version', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      repo.changeStatus(j.id, JobStatus.enRoute);
      expect(db.outbox().last.baseVersion, isNull);
    });
    test('updateJob ignores a status in the payload', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      final u = repo.updateJob(
          j.copyWith(status: JobStatus.completed, notes: 'gate code 1234'));
      expect(u.status, JobStatus.scheduled);
      expect(db.job(j.id)!.notes, 'gate code 1234');
    });
    test('updateJob checks overlap against others but not itself', () {
      final a =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      final b = repo.addJob(
          customerId: cust.id,
          serviceId: svc.id,
          startsAt: DateTime.utc(2026, 12, 10, 12));
      repo.updateJob(a.copyWith(notes: 'x'));
      expect(
          () => repo.updateJob(b.copyWith(
              startsAt: nine, endsAt: nine.add(const Duration(hours: 1)))),
          throwsA(isA<OverlapException>()));
    });
    test('deleting an unsynced job removes create and status mutations', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      repo.changeStatus(j.id, JobStatus.enRoute);
      repo.deleteJob(j.id);
      expect(db.outboxCount(), 0);
    });
    test('overlapsFor excludes terminal jobs and the excluded id', () {
      final j =
          repo.addJob(customerId: cust.id, serviceId: svc.id, startsAt: nine);
      expect(
          repo.overlapsFor(nine, nine.add(const Duration(hours: 1))).single.id,
          j.id);
      expect(
          repo.overlapsFor(nine, nine.add(const Duration(hours: 1)),
              excludeId: j.id),
          isEmpty);
    });
  });
}
