@Tags(['integration'])
library;

import 'dart:io';

import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:test/test.dart';

/// Runs the real client against a live backend. Skipped unless FIELDBOOK_API_URL is set:
///   FIELDBOOK_API_URL=http://127.0.0.1:8000 dart test -t integration
void main() {
  final url = Platform.environment['FIELDBOOK_API_URL'];
  final skip = url == null
      ? 'set FIELDBOOK_API_URL to run against a live backend'
      : null;

  late String token, email;
  const password = 'integration-pass-1';
  late LocalDb a, b;
  late Repository repoA, repoB;
  late SyncEngine engA, engB;

  setUpAll(() async {
    if (url == null) return;
    email = 'it${DateTime.now().microsecondsSinceEpoch}@example.com';
    token = await AuthApi(baseUrl: url).register(
        businessName: 'Integration Co',
        fullName: 'Tester',
        email: email,
        password: password,
        timezone: 'UTC');
    a = LocalDb.inMemory();
    b = LocalDb.inMemory();
    repoA = Repository(a);
    repoB = Repository(b);
    engA = SyncEngine(a, HttpSyncApi(baseUrl: url, token: () => token));
    engB = SyncEngine(b, HttpSyncApi(baseUrl: url, token: () => token));
  });

  test('device A creates offline, syncs, device B receives everything',
      skip: skip, () async {
    final c = repoA.addCustomer(name: 'Ann Lee', phone: '555-0100');
    final s = repoA.addService(
        name: 'Deep clean', durationMinutes: 90, priceCents: 12000);
    final j = repoA.addJob(
        customerId: c.id,
        serviceId: s.id,
        startsAt: DateTime.utc(2030, 1, 7, 9),
        title: 'Kitchen',
        location: '1 Main St');
    repoA.changeStatus(j.id, JobStatus.enRoute);
    final r = await engA.sync();
    expect(r.ok, isTrue, reason: r.error);
    expect((r.applied, r.conflicts, r.rejected), (4, 0, 0));
    expect(a.outboxCount(), 0);
    expect(a.job(j.id)!.status, JobStatus.enRoute);

    final rb = await engB.sync();
    expect(rb.ok, isTrue);
    expect(b.customers().single.name, 'Ann Lee');
    expect(b.services().single.durationMinutes, 90);
    final jb = b.job(j.id)!;
    expect((jb.status, jb.endsAt, jb.title),
        (JobStatus.enRoute, DateTime.utc(2030, 1, 7, 10, 30), 'Kitchen'));
  });

  test(
      'a stale edit made after the other device synced wins and merges field by field',
      skip: skip, () async {
    final c = a.customers().single;
    repoA.updateCustomer(c.copyWith(email: 'ann@example.com'));
    expect((await engA.sync()).ok, isTrue);
    // Device B has not pulled yet, but edits later than A's push: last write wins, only touched fields travel.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    repoB.updateCustomer(b.customer(c.id)!.copyWith(address: '2 Side St'));
    final rb = await engB.sync();
    expect(rb.ok, isTrue);
    expect(
        rb.conflicts, 1); // stale base_version is reported, client edit applied
    expect((await engA.sync()).ok, isTrue);
    for (final db in [a, b]) {
      final x = db.customer(c.id)!;
      expect((x.email, x.address, x.pending),
          ('ann@example.com', '2 Side St', false));
    }
    expect(b.conflicts().single.resolution, 'client_wins');
  });

  test('a stale edit older than the server copy loses and the loss is logged',
      skip: skip, () async {
    final c = a.customers().single;
    repoB.updateCustomer(b.customer(c.id)!.copyWith(notes: 'offline note'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    repoA.updateCustomer(a.customer(c.id)!.copyWith(phone: '555-0199'));
    expect((await engA.sync()).ok, isTrue);
    final rb = await engB.sync();
    expect(rb.conflicts, 1);
    expect(b.conflicts().first.resolution, 'server_wins');
    expect(b.customer(c.id)!.phone, '555-0199');
    expect(b.customer(c.id)!.notes, isNull);
  });

  test('delete on one device is a tombstone on the other', skip: skip,
      () async {
    final j = a.jobs().single;
    repoA.changeStatus(j.id, JobStatus.cancelled);
    repoA.deleteJob(j.id);
    expect((await engA.sync()).ok, isTrue);
    expect((await engB.sync()).ok, isTrue);
    expect(b.jobs(), isEmpty);
  });

  test('a bad token is reported as unauthorized', skip: skip, () async {
    final bad = SyncEngine(
        LocalDb.inMemory(), HttpSyncApi(baseUrl: url!, token: () => 'garbage'));
    final r = await bad.sync();
    expect(r.unauthorized, isTrue);
  });

  // Runs last: it locks this test account out of password sign-in.
  test('repeated wrong passwords are throttled with Retry-After', skip: skip,
      () async {
    final auth = AuthApi(baseUrl: url!);
    expect(await auth.login(email, password), isNotEmpty);
    // The backend default is 5 failures per account per 15 minutes.
    for (var i = 0; i < 5; i++) {
      await expectLater(auth.login(email, 'wrong-password-$i'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
    }
    // Even the right password is refused until the window passes.
    await expectLater(
        auth.login(email, password),
        throwsA(isA<ApiException>()
            .having((e) => e.isRateLimited, 'isRateLimited', isTrue)
            .having(
                (e) => e.retryAfter?.inSeconds, 'retryAfter', greaterThan(0))));
  });
}
