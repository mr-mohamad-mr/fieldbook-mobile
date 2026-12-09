import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:test/test.dart';

void main() {
  group('JobStatus', () {
    test('parse round-trips every wire value', () {
      for (final s in JobStatus.values) {
        expect(JobStatus.parse(s.wire), s);
      }
    });
    test('parse rejects unknown', () {
      expect(() => JobStatus.parse('nope'), throwsFormatException);
    });
    test('terminal and active flags', () {
      expect(JobStatus.completed.isTerminal, isTrue);
      expect(JobStatus.cancelled.isTerminal, isTrue);
      expect(JobStatus.scheduled.isActive, isTrue);
      expect(JobStatus.inProgress.isActive, isTrue);
    });
    test('allowed transitions match the backend', () {
      expect(
          JobStatus.scheduled.next, {JobStatus.enRoute, JobStatus.cancelled});
      expect(JobStatus.enRoute.next,
          {JobStatus.inProgress, JobStatus.scheduled, JobStatus.cancelled});
      expect(JobStatus.inProgress.next,
          {JobStatus.completed, JobStatus.cancelled});
      expect(JobStatus.completed.next, isEmpty);
      expect(JobStatus.cancelled.next, isEmpty);
    });
    test('canMoveTo', () {
      expect(JobStatus.scheduled.canMoveTo(JobStatus.inProgress), isFalse);
      expect(JobStatus.scheduled.canMoveTo(JobStatus.enRoute), isTrue);
      expect(JobStatus.completed.canMoveTo(JobStatus.scheduled), isFalse);
    });
    for (final from in JobStatus.values) {
      for (final to in JobStatus.values) {
        test('transition ${from.wire} -> ${to.wire}', () {
          expect(from.canMoveTo(to), allowedTransitions[from]!.contains(to));
        });
      }
    }
    test('InvalidTransition message', () {
      expect(
          InvalidTransition(JobStatus.completed, JobStatus.scheduled)
              .toString(),
          "Cannot move job from 'completed' to 'scheduled'");
    });
  });

  group('models', () {
    test('Customer.fromServer and toData', () {
      final c = Customer.fromServer({
        'id': 'a',
        'name': 'Ann',
        'phone': '1',
        'email': null,
        'address': 'x',
        'notes': null,
        'version': 3
      });
      expect(c.version, 3);
      expect(c.toData(), {
        'name': 'Ann',
        'phone': '1',
        'email': null,
        'address': 'x',
        'notes': null
      });
      expect(c, c.copyWith());
      expect(c == c.copyWith(name: 'Bob'), isFalse);
    });
    test('Service.fromServer and toData', () {
      final s = Service.fromServer({
        'id': 's',
        'name': 'Clean',
        'description': null,
        'duration_minutes': 90,
        'price_cents': 5000,
        'version': 1
      });
      expect(s.durationMinutes, 90);
      expect(s.toData()['price_cents'], 5000);
    });
    test('Job.fromServer parses UTC times and toData emits ISO', () {
      final j = Job.fromServer({
        'id': 'j',
        'customer_id': 'c',
        'service_id': 's',
        'title': 'T',
        'status': 'en_route',
        'starts_at': '2026-12-10T09:00:00+03:30',
        'ends_at': '2026-12-10T10:00:00Z',
        'location': null,
        'notes': null,
        'version': 2,
      });
      expect(j.status, JobStatus.enRoute);
      expect(j.startsAt, DateTime.utc(2026, 12, 10, 5, 30));
      expect(j.toData()['ends_at'], '2026-12-10T10:00:00.000Z');
      expect(j.toData().containsKey('status'), isFalse);
    });
    test('Job.overlaps is half-open and ignores terminal jobs', () {
      Job mk(String id, int h, {JobStatus st = JobStatus.scheduled}) => Job(
          id: id,
          customerId: 'c',
          serviceId: 's',
          status: st,
          startsAt: DateTime.utc(2026, 1, 1, h),
          endsAt: DateTime.utc(2026, 1, 1, h + 1));
      expect(mk('a', 9).overlaps(mk('b', 10)), isFalse);
      expect(mk('a', 9).overlaps(mk('b', 9)), isTrue);
      expect(mk('a', 9).overlaps(mk('a', 9)), isFalse);
      expect(mk('a', 9).overlaps(mk('b', 9, st: JobStatus.cancelled)), isFalse);
    });
    test('OutboxItem.toMutation omits base_version when null', () {
      final i = OutboxItem(
          seq: 1,
          idempotencyKey: 'k',
          entity: Entity.job,
          op: Op.create,
          entityId: 'id',
          clientUpdatedAt: DateTime.utc(2026, 1, 1),
          data: const {'a': 1});
      expect(i.toMutation().containsKey('base_version'), isFalse);
      expect(i.toMutation()['client_updated_at'], '2026-01-01T00:00:00.000Z');
    });
  });
}
