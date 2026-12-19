import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'models.dart';
import 'status.dart';

/// SQLite storage: synced entity tables, the outbox, sync cursor and the conflict log.
///
/// All methods are synchronous (sqlite3 FFI); the app calls them from the UI
/// isolate, which is fine for the data volumes of a single business.
class LocalDb {
  LocalDb._(this._db) {
    _migrate();
  }

  factory LocalDb.inMemory() => LocalDb._(sqlite3.openInMemory());

  /// Opens (or creates) the database file at [path] in write-ahead-log mode:
  /// each commit appends to the log instead of rewriting pages, so the many
  /// small outbox transactions are cheaper and reads never wait on a write.
  /// `synchronous` stays at its default (FULL) so a committed outbox entry
  /// survives a power cut.
  factory LocalDb.open(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode = WAL');
    return LocalDb._(db);
  }

  final Database _db;

  /// Schema history, applied in order by [_migrate]; `PRAGMA user_version`
  /// records how far a database file has got.
  ///  1. tables, outbox and conflict log
  ///  2. index for a customer's jobs (customer detail screen)
  static const schemaVersion = 2;

  void close() => _db.dispose();

  /// The journal mode SQLite is using (`wal` for files, `memory` in memory).
  String get journalMode =>
      _db.select('PRAGMA journal_mode').first.values.first as String;

  /// SQLite's plan for [sql], one line per step, for performance tests.
  List<String> explain(String sql, [List<Object?> params = const []]) => _db
      .select('EXPLAIN QUERY PLAN $sql', params)
      .map((r) => r['detail'] as String)
      .toList();

  void _migrate() {
    final v = _db.select('PRAGMA user_version').first.values.first as int;
    if (v >= schemaVersion) return;
    transaction(() {
      if (v < 1) _createV1();
      if (v < 2) {
        // jobs(customerId:) filters on customer_id and orders by start time;
        // without this it scanned every job and sorted the matches.
        _db.execute(
            'CREATE INDEX jobs_customer_start ON jobs (customer_id, starts_at, id)');
      }
      _db.execute('PRAGMA user_version = $schemaVersion');
    });
  }

  void _createV1() {
    _db.execute('''
      CREATE TABLE customers (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT, email TEXT,
        address TEXT, notes TEXT, version INTEGER NOT NULL, pending INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE services (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
        duration_minutes INTEGER NOT NULL, price_cents INTEGER NOT NULL,
        version INTEGER NOT NULL, pending INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE jobs (
        id TEXT PRIMARY KEY, customer_id TEXT NOT NULL, service_id TEXT NOT NULL,
        title TEXT, status TEXT NOT NULL, starts_at TEXT NOT NULL, ends_at TEXT NOT NULL,
        location TEXT, notes TEXT, version INTEGER NOT NULL, pending INTEGER NOT NULL DEFAULT 0);
      CREATE INDEX jobs_starts_at ON jobs (starts_at);
      CREATE TABLE outbox (
        seq INTEGER PRIMARY KEY AUTOINCREMENT, idempotency_key TEXT NOT NULL UNIQUE,
        entity TEXT NOT NULL, op TEXT NOT NULL, entity_id TEXT NOT NULL, base_version INTEGER,
        client_updated_at TEXT NOT NULL, data TEXT NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT);
      CREATE INDEX outbox_entity ON outbox (entity_id);
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      CREATE TABLE conflicts (
        id INTEGER PRIMARY KEY AUTOINCREMENT, entity TEXT NOT NULL, entity_id TEXT NOT NULL,
        resolution TEXT NOT NULL, reason TEXT NOT NULL, fields TEXT NOT NULL, created_at TEXT NOT NULL);
    ''');
  }

  T transaction<T>(T Function() body) {
    _db.execute('BEGIN');
    try {
      final r = body();
      _db.execute('COMMIT');
      return r;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // ---- customers
  Customer _customer(Row r) => Customer(
        id: r['id'] as String,
        name: r['name'] as String,
        phone: r['phone'] as String?,
        email: r['email'] as String?,
        address: r['address'] as String?,
        notes: r['notes'] as String?,
        version: r['version'] as int,
        pending: (r['pending'] as int) == 1,
      );

  List<Customer> customers() => _db
      .select('SELECT * FROM customers ORDER BY name COLLATE NOCASE, id')
      .map(_customer)
      .toList();

  Customer? customer(String id) {
    final rs = _db.select('SELECT * FROM customers WHERE id = ?', [id]);
    return rs.isEmpty ? null : _customer(rs.first);
  }

  void putCustomer(Customer c) => _db.execute(
        'INSERT OR REPLACE INTO customers (id,name,phone,email,address,notes,version,pending) VALUES (?,?,?,?,?,?,?,?)',
        [
          c.id,
          c.name,
          c.phone,
          c.email,
          c.address,
          c.notes,
          c.version,
          c.pending ? 1 : 0
        ],
      );

  void deleteCustomer(String id) =>
      _db.execute('DELETE FROM customers WHERE id = ?', [id]);

  // ---- services
  Service _service(Row r) => Service(
        id: r['id'] as String,
        name: r['name'] as String,
        description: r['description'] as String?,
        durationMinutes: r['duration_minutes'] as int,
        priceCents: r['price_cents'] as int,
        version: r['version'] as int,
        pending: (r['pending'] as int) == 1,
      );

  List<Service> services() => _db
      .select('SELECT * FROM services ORDER BY name COLLATE NOCASE, id')
      .map(_service)
      .toList();

  Service? service(String id) {
    final rs = _db.select('SELECT * FROM services WHERE id = ?', [id]);
    return rs.isEmpty ? null : _service(rs.first);
  }

  void putService(Service s) => _db.execute(
        'INSERT OR REPLACE INTO services (id,name,description,duration_minutes,price_cents,version,pending) VALUES (?,?,?,?,?,?,?)',
        [
          s.id,
          s.name,
          s.description,
          s.durationMinutes,
          s.priceCents,
          s.version,
          s.pending ? 1 : 0
        ],
      );

  void deleteService(String id) =>
      _db.execute('DELETE FROM services WHERE id = ?', [id]);

  // ---- jobs
  Job _job(Row r) => Job(
        id: r['id'] as String,
        customerId: r['customer_id'] as String,
        serviceId: r['service_id'] as String,
        title: r['title'] as String?,
        status: JobStatus.parse(r['status'] as String),
        startsAt: DateTime.parse(r['starts_at'] as String).toUtc(),
        endsAt: DateTime.parse(r['ends_at'] as String).toUtc(),
        location: r['location'] as String?,
        notes: r['notes'] as String?,
        version: r['version'] as int,
        pending: (r['pending'] as int) == 1,
      );

  List<Job> jobs({String? customerId}) {
    final rs = customerId == null
        ? _db.select('SELECT * FROM jobs ORDER BY starts_at, id')
        : _db.select(
            'SELECT * FROM jobs WHERE customer_id = ? ORDER BY starts_at, id',
            [customerId]);
    return rs.map(_job).toList();
  }

  /// Jobs overlapping the half-open window [from, to).
  List<Job> jobsBetween(DateTime from, DateTime to) => _db
      .select(
          'SELECT * FROM jobs WHERE starts_at < ? AND ends_at > ? ORDER BY starts_at, id',
          [to.toUtc().toIso8601String(), from.toUtc().toIso8601String()])
      .map(_job)
      .toList();

  Job? job(String id) {
    final rs = _db.select('SELECT * FROM jobs WHERE id = ?', [id]);
    return rs.isEmpty ? null : _job(rs.first);
  }

  void putJob(Job j) => _db.execute(
        'INSERT OR REPLACE INTO jobs (id,customer_id,service_id,title,status,starts_at,ends_at,location,notes,version,pending) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
        [
          j.id,
          j.customerId,
          j.serviceId,
          j.title,
          j.status.wire,
          j.startsAt.toUtc().toIso8601String(),
          j.endsAt.toUtc().toIso8601String(),
          j.location,
          j.notes,
          j.version,
          j.pending ? 1 : 0,
        ],
      );

  void deleteJob(String id) =>
      _db.execute('DELETE FROM jobs WHERE id = ?', [id]);

  // ---- outbox
  OutboxItem _outbox(Row r) => OutboxItem(
        seq: r['seq'] as int,
        idempotencyKey: r['idempotency_key'] as String,
        entity: Entity.values.byName(r['entity'] as String),
        op: Op.values.byName(r['op'] as String),
        entityId: r['entity_id'] as String,
        baseVersion: r['base_version'] as int?,
        clientUpdatedAt:
            DateTime.parse(r['client_updated_at'] as String).toUtc(),
        data: (jsonDecode(r['data'] as String) as Map).cast<String, dynamic>(),
        attempts: r['attempts'] as int,
        lastError: r['last_error'] as String?,
      );

  void enqueue({
    required String idempotencyKey,
    required Entity entity,
    required Op op,
    required String entityId,
    int? baseVersion,
    required DateTime clientUpdatedAt,
    required Map<String, dynamic> data,
  }) =>
      _db.execute(
        'INSERT INTO outbox (idempotency_key,entity,op,entity_id,base_version,client_updated_at,data) VALUES (?,?,?,?,?,?,?)',
        [
          idempotencyKey,
          entity.name,
          op.name,
          entityId,
          baseVersion,
          clientUpdatedAt.toUtc().toIso8601String(),
          jsonEncode(data)
        ],
      );

  List<OutboxItem> outbox({int? limit, String? entityId}) {
    final where = entityId == null ? '' : 'WHERE entity_id = ?';
    final lim = limit == null ? '' : 'LIMIT $limit';
    return _db
        .select('SELECT * FROM outbox $where ORDER BY seq $lim',
            [if (entityId != null) entityId])
        .map(_outbox)
        .toList();
  }

  int outboxCount() =>
      _db.select('SELECT COUNT(*) c FROM outbox').first['c'] as int;

  void replaceOutboxData(String key, Map<String, dynamic> data, DateTime at) =>
      _db.execute(
        'UPDATE outbox SET data = ?, client_updated_at = ? WHERE idempotency_key = ?',
        [jsonEncode(data), at.toUtc().toIso8601String(), key],
      );

  void removeOutbox(String key) =>
      _db.execute('DELETE FROM outbox WHERE idempotency_key = ?', [key]);

  void removeOutboxFor(String entityId, {Set<Op>? ops}) {
    for (final i in outbox(entityId: entityId)) {
      if (ops == null || ops.contains(i.op)) removeOutbox(i.idempotencyKey);
    }
  }

  void recordAttempt(String key, String error) => _db.execute(
      'UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE idempotency_key = ?',
      [error, key]);

  /// Point the remaining queued edits of an entity at the version the server now holds.
  void rebaseOutbox(String entityId, int version) => _db.execute(
      'UPDATE outbox SET base_version = ? WHERE entity_id = ? AND base_version IS NOT NULL',
      [version, entityId]);

  // ---- meta + conflicts
  int get cursor => int.tryParse(_meta('cursor') ?? '') ?? 0;
  set cursor(int v) => _setMeta('cursor', '$v');

  String? _meta(String k) {
    final rs = _db.select('SELECT value FROM meta WHERE key = ?', [k]);
    return rs.isEmpty ? null : rs.first['value'] as String;
  }

  void _setMeta(String k, String v) => _db
      .execute('INSERT OR REPLACE INTO meta (key,value) VALUES (?,?)', [k, v]);

  DateTime? get lastSyncAt {
    final v = _meta('last_sync_at');
    return v == null ? null : DateTime.parse(v);
  }

  set lastSyncAt(DateTime? v) {
    if (v != null) _setMeta('last_sync_at', v.toUtc().toIso8601String());
  }

  void logConflict({
    required Entity entity,
    required String entityId,
    required String resolution,
    required String reason,
    required List<String> fields,
    required DateTime at,
  }) =>
      _db.execute(
        'INSERT INTO conflicts (entity,entity_id,resolution,reason,fields,created_at) VALUES (?,?,?,?,?,?)',
        [
          entity.name,
          entityId,
          resolution,
          reason,
          jsonEncode(fields),
          at.toUtc().toIso8601String()
        ],
      );

  List<LocalConflict> conflicts() => _db
      .select('SELECT * FROM conflicts ORDER BY id DESC')
      .map((r) => LocalConflict(
            id: r['id'] as int,
            entity: Entity.values.byName(r['entity'] as String),
            entityId: r['entity_id'] as String,
            resolution: r['resolution'] as String,
            reason: r['reason'] as String,
            fields: (jsonDecode(r['fields'] as String) as List).cast<String>(),
            createdAt: DateTime.parse(r['created_at'] as String).toUtc(),
          ))
      .toList();

  void clearConflicts() => _db.execute('DELETE FROM conflicts');

  /// Drop all synced data and the cursor (used when the server says our cursor is ahead,
  /// and on sign-out). The outbox is kept unless [includeOutbox].
  void wipe({bool includeOutbox = false}) {
    transaction(() {
      for (final t in ['customers', 'services', 'jobs']) {
        _db.execute('DELETE FROM $t');
      }
      _db.execute("DELETE FROM meta WHERE key IN ('cursor','last_sync_at')");
      if (includeOutbox) {
        _db.execute('DELETE FROM outbox');
        _db.execute('DELETE FROM conflicts');
      }
    });
  }
}
