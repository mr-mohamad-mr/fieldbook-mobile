import 'dart:math';

import 'local_db.dart';
import 'models.dart';
import 'status.dart';

String newId() {
  final r = Random.secure();
  String h(int n) =>
      List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  final variant = '89ab'[r.nextInt(4)];
  return '${h(8)}-${h(4)}-4${h(3)}-$variant${h(3)}-${h(12)}';
}

class NotFound implements Exception {
  NotFound(this.what);
  final String what;
  @override
  String toString() => '$what not found';
}

class OverlapException implements Exception {
  OverlapException(this.conflicts);
  final List<Job> conflicts;
  @override
  String toString() => 'Slot overlaps ${conflicts.length} other job(s)';
}

/// Local-first writes: every change updates SQLite and queues an outbox mutation in one
/// transaction. Edits to a row that has not reached the server yet are folded into its
/// queued create, so an offline create + edits + delete never touches the network.
class Repository {
  Repository(this.db, {DateTime Function()? clock, String Function()? idGen})
      : _clock = clock ?? DateTime.now,
        _newId = idGen ?? newId;

  final LocalDb db;
  final DateTime Function() _clock;
  final String Function() _newId;

  String _key() => _newId();

  OutboxItem? _pending(String entityId, Op op) {
    for (final i in db.outbox(entityId: entityId)) {
      if (i.op == op) return i;
    }
    return null;
  }

  // ---- customers
  Customer addCustomer({
    required String name,
    String? phone,
    String? email,
    String? address,
    String? notes,
  }) {
    final c = Customer(
        id: _newId(),
        name: name.trim(),
        phone: phone,
        email: email,
        address: address,
        notes: notes,
        pending: true);
    if (c.name.isEmpty) throw ArgumentError('Customer name is required');
    db.transaction(() {
      db.putCustomer(c);
      _enqueueCreate(Entity.customer, c.id, c.toData());
    });
    return c;
  }

  Customer updateCustomer(Customer next) {
    final cur = db.customer(next.id) ?? (throw NotFound('Customer'));
    if (next.name.trim().isEmpty) {
      throw ArgumentError('Customer name is required');
    }
    final saved = next.copyWith(version: cur.version, pending: true);
    db.transaction(() {
      db.putCustomer(saved);
      _enqueueUpdate(
          Entity.customer, saved.id, saved.toData(), cur.toData(), cur.version);
      if (db.outbox(entityId: saved.id).isEmpty) {
        db.putCustomer(saved.copyWith(pending: false));
      }
    });
    return saved;
  }

  void deleteCustomer(String id) {
    final cur = db.customer(id) ?? (throw NotFound('Customer'));
    db.transaction(() {
      db.deleteCustomer(id);
      _enqueueDelete(Entity.customer, id, cur.version);
    });
  }

  // ---- services
  Service addService({
    required String name,
    String? description,
    required int durationMinutes,
    int priceCents = 0,
  }) {
    if (name.trim().isEmpty) throw ArgumentError('Service name is required');
    if (durationMinutes <= 0 || durationMinutes > 1440) {
      throw ArgumentError('Duration must be 1-1440 minutes');
    }
    if (priceCents < 0) throw ArgumentError('Price cannot be negative');
    final s = Service(
        id: _newId(),
        name: name.trim(),
        description: description,
        durationMinutes: durationMinutes,
        priceCents: priceCents,
        pending: true);
    db.transaction(() {
      db.putService(s);
      _enqueueCreate(Entity.service, s.id, s.toData());
    });
    return s;
  }

  Service updateService(Service next) {
    final cur = db.service(next.id) ?? (throw NotFound('Service'));
    final saved = next.copyWith(version: cur.version, pending: true);
    db.transaction(() {
      db.putService(saved);
      _enqueueUpdate(
          Entity.service, saved.id, saved.toData(), cur.toData(), cur.version);
      if (db.outbox(entityId: saved.id).isEmpty) {
        db.putService(saved.copyWith(pending: false));
      }
    });
    return saved;
  }

  void deleteService(String id) {
    final cur = db.service(id) ?? (throw NotFound('Service'));
    db.transaction(() {
      db.deleteService(id);
      _enqueueDelete(Entity.service, id, cur.version);
    });
  }

  // ---- jobs
  /// Jobs (other than [excludeId]) whose active slot overlaps [startsAt, endsAt).
  List<Job> overlapsFor(DateTime startsAt, DateTime endsAt,
          {String? excludeId}) =>
      db
          .jobsBetween(startsAt, endsAt)
          .where((j) => j.status.isActive && j.id != excludeId)
          .toList();

  /// Creates a job. Overlaps throw [OverlapException] unless [allowOverlap]; the server
  /// accepts offline overlaps either way and reports them, so this is a UX guard.
  Job addJob({
    required String customerId,
    required String serviceId,
    String? title,
    required DateTime startsAt,
    DateTime? endsAt,
    String? location,
    String? notes,
    bool allowOverlap = false,
  }) {
    if (db.customer(customerId) == null) throw NotFound('Customer');
    final svc = db.service(serviceId) ?? (throw NotFound('Service'));
    final end = endsAt ?? startsAt.add(Duration(minutes: svc.durationMinutes));
    if (!end.isAfter(startsAt)) {
      throw ArgumentError('Job must end after it starts');
    }
    if (!allowOverlap) {
      final o = overlapsFor(startsAt, end);
      if (o.isNotEmpty) throw OverlapException(o);
    }
    final j = Job(
        id: _newId(),
        customerId: customerId,
        serviceId: serviceId,
        title: title,
        status: JobStatus.scheduled,
        startsAt: startsAt.toUtc(),
        endsAt: end.toUtc(),
        location: location,
        notes: notes,
        pending: true);
    db.transaction(() {
      db.putJob(j);
      _enqueueCreate(Entity.job, j.id, j.toData());
    });
    return j;
  }

  Job updateJob(Job next, {bool allowOverlap = false}) {
    final cur = db.job(next.id) ?? (throw NotFound('Job'));
    if (!next.endsAt.isAfter(next.startsAt)) {
      throw ArgumentError('Job must end after it starts');
    }
    if (!allowOverlap && cur.status.isActive) {
      final o = overlapsFor(next.startsAt, next.endsAt, excludeId: next.id);
      if (o.isNotEmpty) throw OverlapException(o);
    }
    // Status only changes through changeStatus.
    final saved =
        next.copyWith(status: cur.status, version: cur.version, pending: true);
    db.transaction(() {
      db.putJob(saved);
      _enqueueUpdate(
          Entity.job, saved.id, saved.toData(), cur.toData(), cur.version);
      if (db.outbox(entityId: saved.id).isEmpty) {
        db.putJob(saved.copyWith(pending: false));
      }
    });
    return saved;
  }

  Job changeStatus(String jobId, JobStatus target) {
    final cur = db.job(jobId) ?? (throw NotFound('Job'));
    if (!cur.status.canMoveTo(target)) {
      throw InvalidTransition(cur.status, target);
    }
    final saved = cur.copyWith(status: target, pending: true);
    db.transaction(() {
      db.putJob(saved);
      db.enqueue(
        idempotencyKey: _key(),
        entity: Entity.job,
        op: Op.status,
        entityId: jobId,
        baseVersion: cur.version == 0 ? null : cur.version,
        clientUpdatedAt: _clock(),
        data: {'status': target.wire},
      );
    });
    return saved;
  }

  void deleteJob(String id) {
    final cur = db.job(id) ?? (throw NotFound('Job'));
    db.transaction(() {
      db.deleteJob(id);
      _enqueueDelete(Entity.job, id, cur.version);
    });
  }

  // ---- outbox folding
  void _enqueueCreate(Entity e, String id, Map<String, dynamic> data) =>
      db.enqueue(
        idempotencyKey: _key(),
        entity: e,
        op: Op.create,
        entityId: id,
        clientUpdatedAt: _clock(),
        data: data,
      );

  /// Queues only the fields that changed, so an edit never overwrites fields another
  /// device changed meanwhile. Edits of a row whose create is still queued rewrite that create.
  void _enqueueUpdate(Entity e, String id, Map<String, dynamic> next,
      Map<String, dynamic> cur, int version) {
    final create = _pending(id, Op.create);
    if (create != null) {
      db.replaceOutboxData(create.idempotencyKey, next, _clock());
      return;
    }
    final patch = <String, dynamic>{
      for (final k in next.keys)
        if (next[k] != cur[k]) k: next[k],
    };
    final upd = _pending(id, Op.update);
    if (upd != null) {
      final merged = {...upd.data, ...patch};
      db.replaceOutboxData(upd.idempotencyKey, merged, _clock());
      return;
    }
    if (patch.isEmpty) return;
    db.enqueue(
      idempotencyKey: _key(),
      entity: e,
      op: Op.update,
      entityId: id,
      baseVersion: version,
      clientUpdatedAt: _clock(),
      data: patch,
    );
  }

  void _enqueueDelete(Entity e, String id, int version) {
    if (_pending(id, Op.create) != null) {
      // Never reached the server: forget it entirely.
      db.removeOutboxFor(id);
      return;
    }
    db.removeOutboxFor(id, ops: {Op.update, Op.status});
    db.enqueue(
      idempotencyKey: _key(),
      entity: e,
      op: Op.delete,
      entityId: id,
      baseVersion: version,
      clientUpdatedAt: _clock(),
      data: const {},
    );
  }
}
