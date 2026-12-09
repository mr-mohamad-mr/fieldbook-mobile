import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:fieldbook_mobile/screens/calendar_screen.dart';
import 'package:fieldbook_mobile/screens/customers_screen.dart';
import 'package:fieldbook_mobile/screens/job_detail_screen.dart';
import 'package:fieldbook_mobile/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

Future<void> open(WidgetTester tester, TestEnv env) async {
  await tester.pumpWidget(env.app());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('signed-out users see the login screen', (tester) async {
    final env = TestEnv(token: null);
    await open(tester, env);
    expect(find.text('Sign in to your business'), findsOneWidget);
  });

  testWidgets('signed-in users land on the calendar with an empty state', (
    tester,
  ) async {
    final env = TestEnv();
    await open(tester, env);
    expect(find.text('Nothing booked'), findsOneWidget);
    expect(find.byKey(const ValueKey('sync-banner')), findsOneWidget);
  });

  testWidgets('calendar lists today\'s job with customer, time and status', (
    tester,
  ) async {
    final env = TestEnv();
    env.seedBasics();
    env.seedJobToday();
    await open(tester, env);
    expect(find.byKey(const ValueKey('job-j1')), findsOneWidget);
    expect(find.textContaining('Ann Lee'), findsWidgets);
    expect(find.text('09:00'), findsOneWidget);
    expect(find.byKey(const ValueKey('status-scheduled')), findsOneWidget);
  });

  testWidgets(
    'day navigation hides today\'s job on the next day and brings it back',
    (tester) async {
      final env = TestEnv();
      env.seedBasics();
      env.seedJobToday();
      await open(tester, env);
      await tester.tap(find.byKey(const ValueKey('next-day')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('job-j1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('prev-day')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('job-j1')), findsOneWidget);
    },
  );

  testWidgets('overlapping jobs are flagged in the list', (tester) async {
    final env = TestEnv();
    env.seedBasics();
    env.seedJobToday();
    final n = DateTime.now();
    final s = DateTime(n.year, n.month, n.day, 10).toUtc();
    env.db.putJob(
      Job(
        id: 'j2',
        customerId: 'c1',
        serviceId: 's1',
        status: JobStatus.scheduled,
        startsAt: s,
        endsAt: s.add(const Duration(hours: 1)),
        version: 1,
      ),
    );
    await open(tester, env);
    expect(find.textContaining('overlaps another job'), findsNWidgets(2));
  });

  testWidgets('job detail walks the status flow and queues each change', (
    tester,
  ) async {
    final env = TestEnv();
    env.seedBasics();
    env.seedJobToday();
    await open(tester, env);
    await tester.tap(find.byKey(const ValueKey('job-j1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('status-scheduled')), findsOneWidget);
    // Only legal moves are offered.
    expect(find.byKey(const ValueKey('to-en_route')), findsOneWidget);
    expect(find.byKey(const ValueKey('to-in_progress')), findsNothing);
    expect(find.byKey(const ValueKey('to-completed')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('to-en_route')));
    await tester.pumpAndSettle();
    expect(env.db.job('j1')!.status, JobStatus.enRoute);
    expect(find.byKey(const ValueKey('to-in_progress')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('to-in_progress')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('to-completed')));
    await tester.pumpAndSettle();
    expect(env.db.job('j1')!.status, JobStatus.completed);
    expect(find.textContaining('can no longer change'), findsOneWidget);
    // Each change reached the (fake) server as its own status mutation.
    final sent = env.api.received
        .where((m) => m['op'] == 'status')
        .map((m) => (m['data'] as Map)['status'])
        .toList();
    expect(sent, ['en_route', 'in_progress', 'completed']);
  });

  testWidgets('cancelling asks for confirmation', (tester) async {
    final env = TestEnv();
    env.seedBasics();
    env.seedJobToday();
    await tester.pumpWidget(env.app());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('job-j1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('to-cancelled')));
    await tester.pumpAndSettle();
    expect(find.text('Cancel this job?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
    expect(env.db.job('j1')!.status, JobStatus.scheduled);
    await tester.tap(find.byKey(const ValueKey('to-cancelled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    expect(env.db.job('j1')!.status, JobStatus.cancelled);
  });

  testWidgets(
    'offline edits show as waiting and sync when the connection returns',
    (tester) async {
      final env = TestEnv();
      env.seedBasics();
      env.seedJobToday();
      env.api.offline = true;
      await open(tester, env);
      await tester.tap(find.byKey(const ValueKey('job-j1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('to-en_route')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pending-label')), findsOneWidget);
      expect(env.db.outboxCount(), 1);
      env.api.offline = false;
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sync-banner')));
      await tester.pumpAndSettle();
      expect(env.db.outboxCount(), 0);
      expect(find.byKey(const ValueKey('pending-label')), findsNothing);
    },
  );

  testWidgets('deleting a job removes it from the calendar', (tester) async {
    final env = TestEnv();
    env.seedBasics();
    env.seedJobToday();
    await open(tester, env);
    await tester.tap(find.byKey(const ValueKey('job-j1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('delete-job')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-delete')));
    await tester.pumpAndSettle();
    expect(env.db.job('j1'), isNull);
    expect(find.text('Nothing booked'), findsOneWidget);
  });

  testWidgets('customers: add through the form, search, open detail', (
    tester,
  ) async {
    final env = TestEnv();
    await open(tester, env);
    await tester.tap(find.text('Customers'));
    await tester.pumpAndSettle();
    expect(find.text('No customers yet'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('add-customer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-customer')));
    await tester.pump();
    expect(find.text('Name is required'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('name')), 'Bob Stone');
    await tester.enterText(find.byKey(const ValueKey('phone')), '555-0111');
    await tester.tap(find.byKey(const ValueKey('save-customer')));
    await tester.pumpAndSettle();
    expect(find.text('Bob Stone'), findsOneWidget);
    expect(env.db.customers().single.name, 'Bob Stone');

    await tester.enterText(
      find.byKey(const ValueKey('customer-search')),
      'zzz',
    );
    await tester.pumpAndSettle();
    expect(find.text('No matches'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('customer-search')),
      'bob',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bob Stone'));
    await tester.pumpAndSettle();
    expect(find.text('Jobs (0)'), findsOneWidget);
  });

  testWidgets('services: add one with a price', (tester) async {
    final env = TestEnv();
    await open(tester, env);
    await tester.tap(find.text('Services'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('add-service')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('service-name')),
      'Window wash',
    );
    await tester.enterText(
      find.byKey(const ValueKey('service-price')),
      '49.90',
    );
    await tester.tap(find.byKey(const ValueKey('save-service')));
    await tester.pumpAndSettle();
    final s = env.db.services().single;
    expect(
      (s.name, s.durationMinutes, s.priceCents),
      ('Window wash', 60, 4990),
    );
  });

  testWidgets('new job needs a customer and a service first', (tester) async {
    final env = TestEnv();
    await open(tester, env);
    await tester.tap(find.byKey(const ValueKey('add-job')));
    await tester.pumpAndSettle();
    expect(find.text('Add a customer and a service first'), findsOneWidget);
  });

  testWidgets('conflicts screen lists what the sync engine resolved', (
    tester,
  ) async {
    final env = TestEnv();
    env.db.logConflict(
      entity: Entity.job,
      entityId: 'j1',
      resolution: 'server_wins',
      reason: 'stale base_version',
      fields: ['notes'],
      at: DateTime.utc(2026, 12, 9),
    );
    await open(tester, env);
    await tester.tap(find.byKey(const ValueKey('conflicts-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('newer server version'), findsOneWidget);
    expect(find.textContaining('fields: notes'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('clear-conflicts')));
    await tester.pumpAndSettle();
    expect(find.text('No conflicts'), findsOneWidget);
  });

  testWidgets('sign out asks first and returns to login', (tester) async {
    final env = TestEnv();
    await open(tester, env);
    await tester.tap(find.byKey(const ValueKey('menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-signout')));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to your business'), findsOneWidget);
    expect(env.store.token, isNull);
  });

  group('pure helpers', () {
    Job job(String id, DateTime start) => Job(
      id: id,
      customerId: 'c',
      serviceId: 's',
      status: JobStatus.scheduled,
      startsAt: start.toUtc(),
      endsAt: start.add(const Duration(hours: 1)).toUtc(),
    );

    test('jobsOnDay filters by local day and sorts', () {
      final d = DateTime(2026, 12, 10);
      final out = jobsOnDay([
        job('c', DateTime(2026, 12, 11, 8)),
        job('b', DateTime(2026, 12, 10, 14)),
        job('a', DateTime(2026, 12, 10, 8)),
      ], d);
      expect(out.map((j) => j.id), ['a', 'b']);
    });

    test('filterCustomers matches name, phone and email', () {
      const all = [
        Customer(id: '1', name: 'Ann Lee', phone: '555-0100'),
        Customer(id: '2', name: 'Bob', email: 'bob@Example.com'),
      ];
      expect(filterCustomers(all, ''), all);
      expect(filterCustomers(all, 'ann').single.id, '1');
      expect(filterCustomers(all, '0100').single.id, '1');
      expect(filterCustomers(all, 'EXAMPLE').single.id, '2');
      expect(filterCustomers(all, 'nobody'), isEmpty);
    });

    test('status labels and actions cover every status', () {
      for (final s in JobStatus.values) {
        expect(statusLabel(s), isNotEmpty);
        expect(actionLabel(s), isNotEmpty);
      }
    });
  });
}
