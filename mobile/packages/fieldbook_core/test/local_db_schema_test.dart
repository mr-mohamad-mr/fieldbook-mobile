import 'dart:io';

import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Job _job(String id, String customer, DateTime start) => Job(
      id: id,
      customerId: customer,
      serviceId: 's1',
      status: JobStatus.scheduled,
      startsAt: start,
      endsAt: start.add(const Duration(hours: 1)),
      version: 1,
    );

int _userVersion(String path) {
  final raw = sqlite3.open(path);
  try {
    return raw.select('PRAGMA user_version').first.values.first as int;
  } finally {
    raw.dispose();
  }
}

void main() {
  late Directory dir;
  late String path;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('fieldbook_schema_');
    path = '${dir.path}/fieldbook.db';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('schema', () {
    test('a new database is created at the current schema version', () {
      LocalDb.open(path).close();
      expect(LocalDb.schemaVersion, 2);
      expect(_userVersion(path), LocalDb.schemaVersion);
    });

    test('a version 1 file upgrades in place and keeps its data', () {
      final db = LocalDb.open(path);
      db.putJob(_job('j1', 'c1', DateTime.utc(2026, 1, 1, 9)));
      db.close();
      // Turn the file back into what version 1 of the app left on the phone.
      final raw = sqlite3.open(path);
      raw.execute('DROP INDEX jobs_customer_start');
      raw.execute('PRAGMA user_version = 1');
      raw.dispose();

      final upgraded = LocalDb.open(path);
      addTearDown(upgraded.close);
      expect(upgraded.job('j1')?.customerId, 'c1');
      expect(
          upgraded.explain('SELECT * FROM jobs WHERE customer_id = ?', ['c1']),
          contains(contains('jobs_customer_start')));
      expect(_userVersion(path), 2);
    });

    test('reopening a current database changes nothing', () {
      final db = LocalDb.open(path);
      db.putCustomer(const Customer(id: 'c', name: 'Ann', version: 1));
      db.close();
      final again = LocalDb.open(path);
      addTearDown(again.close);
      expect(again.customers().single.name, 'Ann');
    });
  });

  group('performance', () {
    test('database files use write-ahead logging', () {
      final db = LocalDb.open(path);
      addTearDown(db.close);
      expect(db.journalMode, 'wal');
    });

    test("a customer's jobs come from the index, already in order", () {
      final db = LocalDb.inMemory();
      addTearDown(db.close);
      final plan = db.explain(
          'SELECT * FROM jobs WHERE customer_id = ? ORDER BY starts_at, id',
          ['c1']);
      expect(plan.join(' | '), contains('USING INDEX jobs_customer_start'));
      expect(plan.join(' | '), isNot(contains('TEMP B-TREE')));
    });

    test('jobs(customerId:) returns only that customer, ordered by start', () {
      final db = LocalDb.inMemory();
      addTearDown(db.close);
      db.putJob(_job('b', 'c1', DateTime.utc(2026, 1, 2)));
      db.putJob(_job('x', 'c2', DateTime.utc(2026, 1, 1)));
      db.putJob(_job('a', 'c1', DateTime.utc(2026, 1, 1)));
      db.putJob(_job('c', 'c1', DateTime.utc(2026, 1, 2)));
      expect(db.jobs(customerId: 'c1').map((j) => j.id), ['a', 'b', 'c']);
    });
  });
}
