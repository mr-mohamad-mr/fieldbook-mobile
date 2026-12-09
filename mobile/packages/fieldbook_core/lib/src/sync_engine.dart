import 'local_db.dart';
import 'models.dart';
import 'status.dart';
import 'sync_api.dart';

class SyncReport {
  SyncReport({
    this.pushed = 0,
    this.applied = 0,
    this.conflicts = 0,
    this.rejected = 0,
    this.pulled = 0,
    this.overlaps = 0,
    this.offline = false,
    this.unauthorized = false,
    this.error,
    this.fullResync = false,
  });
  int pushed, applied, conflicts, rejected, pulled, overlaps;
  bool offline, unauthorized, fullResync;
  String? error;

  bool get ok => !offline && !unauthorized && error == null;
}

/// Push the outbox, then pull the changes feed.
class SyncEngine {
  SyncEngine(this.db, this.api,
      {DateTime Function()? clock, this.batchSize = 100, this.pageSize = 200})
      : _clock = clock ?? DateTime.now;

  final LocalDb db;
  final SyncApi api;
  final DateTime Function() _clock;
  final int batchSize, pageSize;
  bool _running = false;

  bool get isRunning => _running;

  Future<SyncReport> sync() async {
    if (_running) return SyncReport(error: 'sync already running');
    _running = true;
    final report = SyncReport();
    try {
      var needsRefresh = false;
      try {
        needsRefresh = await _push(report);
        await _pull(report);
        if (needsRefresh) await _refresh(report);
        db.lastSyncAt = _clock();
      } on NetworkError catch (e) {
        report.offline = true;
        report.error = e.message;
      } on Unauthorized {
        report.unauthorized = true;
        report.error = 'unauthorized';
      } on ServerError catch (e) {
        report.error = 'server ${e.status}';
      }
    } finally {
      _running = false;
    }
    return report;
  }

  Future<bool> _push(SyncReport report) async {
    var needsRefresh = false;
    while (true) {
      final batch = db.outbox(limit: batchSize);
      if (batch.isEmpty) return needsRefresh;
      final PushResponse resp;
      try {
        resp = await api.push(batch.map((b) => b.toMutation()).toList());
      } on ServerError catch (e) {
        for (final b in batch) {
          db.recordAttempt(b.idempotencyKey, 'server ${e.status}');
        }
        rethrow;
      }
      report.pushed += batch.length;
      final byKey = {for (final b in batch) b.idempotencyKey: b};
      var progressed = false;
      for (final r in resp.results) {
        final item = byKey[r.idempotencyKey];
        if (item == null) continue;
        progressed = true;
        report.overlaps += r.overlaps.isEmpty ? 0 : 1;
        if (r.status == 'rejected') {
          report.rejected++;
          needsRefresh = true;
          db.transaction(() {
            db.logConflict(
              entity: item.entity,
              entityId: item.entityId,
              resolution: 'rejected',
              reason: r.errorMessage ?? r.errorCode ?? 'rejected',
              fields: const [],
              at: _clock(),
            );
            db.removeOutbox(item.idempotencyKey);
            _settleRow(item.entity, item.entityId);
          });
          continue;
        }
        db.transaction(() {
          if (r.status == 'conflict') {
            report.conflicts++;
            final c = r.conflict ?? const {};
            db.logConflict(
              entity: item.entity,
              entityId: item.entityId,
              resolution: (c['resolution'] as String?) ?? 'server_wins',
              reason: (c['reason'] as String?) ?? 'conflict',
              fields: ((c['fields'] as List?) ?? const []).cast<String>(),
              at: _clock(),
            );
          } else {
            report.applied++;
          }
          db.removeOutbox(item.idempotencyKey);
          final rec = r.record;
          if (rec != null) {
            _applyAfterPush(rec);
          } else if (item.op == Op.delete) {
            _remove(item.entity, item.entityId);
          }
        });
      }
      if (!progressed) {
        return needsRefresh; // defensive: never loop on an unusable response
      }
    }
  }

  /// After a rejection the row may hold edits the server refused: re-pull it.
  void _settleRow(Entity e, String id) {
    // Mark as not pending when nothing else is queued; the refresh pass restores server state.
    if (db.outbox(entityId: id).isNotEmpty) return;
    switch (e) {
      case Entity.customer:
        final c = db.customer(id);
        if (c != null) db.putCustomer(c.copyWith(pending: false));
      case Entity.service:
        final s = db.service(id);
        if (s != null) db.putService(s.copyWith(pending: false));
      case Entity.job:
        final j = db.job(id);
        if (j != null) db.putJob(j.copyWith(pending: false));
    }
  }

  void _applyAfterPush(SyncRecord rec) {
    final entity = Entity.values.byName(rec.entity);
    if (rec.isTombstone) {
      _remove(entity, rec.id);
      db.removeOutboxFor(rec.id);
      return;
    }
    final stillQueued = db.outbox(entityId: rec.id).isNotEmpty;
    if (stillQueued) {
      // Keep unsent edits visible; just move the base version forward.
      db.rebaseOutbox(rec.id, rec.version);
      _setVersion(entity, rec.id, rec.version);
    } else {
      _upsert(entity, rec);
    }
  }

  Future<void> _pull(SyncReport report) async {
    while (true) {
      final ChangesResponse resp;
      try {
        resp = await api.changes(db.cursor, limit: pageSize);
      } on CursorAhead {
        report.fullResync = true;
        db.wipe();
        continue;
      }
      db.transaction(() {
        for (final rec in resp.changes) {
          _applyPulled(rec);
          report.pulled++;
        }
        if (resp.cursor > db.cursor) db.cursor = resp.cursor;
      });
      if (!resp.hasMore) return;
    }
  }

  /// Re-read everything from cursor 0 (after a rejected mutation). Rows with queued edits are kept.
  Future<void> _refresh(SyncReport report) async {
    var since = 0;
    while (true) {
      final resp = await api.changes(since, limit: pageSize);
      db.transaction(() {
        for (final rec in resp.changes) {
          _applyPulled(rec);
        }
      });
      since = resp.cursor;
      if (!resp.hasMore) return;
    }
  }

  void _applyPulled(SyncRecord rec) {
    final entity = Entity.values.byName(rec.entity);
    if (db.outbox(entityId: rec.id).isNotEmpty) {
      // Local edit pending: the push result decides. Only track the version for rebasing.
      if (!rec.isTombstone) db.rebaseOutbox(rec.id, rec.version);
      return;
    }
    if (rec.isTombstone) {
      _remove(entity, rec.id);
    } else {
      _upsert(entity, rec);
    }
  }

  void _upsert(Entity e, SyncRecord rec) {
    final d = rec.data!;
    switch (e) {
      case Entity.customer:
        db.putCustomer(Customer.fromServer(d));
      case Entity.service:
        db.putService(Service.fromServer(d));
      case Entity.job:
        db.putJob(Job.fromServer(d));
    }
  }

  void _remove(Entity e, String id) {
    switch (e) {
      case Entity.customer:
        db.deleteCustomer(id);
      case Entity.service:
        db.deleteService(id);
      case Entity.job:
        db.deleteJob(id);
    }
  }

  void _setVersion(Entity e, String id, int v) {
    switch (e) {
      case Entity.customer:
        final c = db.customer(id);
        if (c != null) db.putCustomer(c.copyWith(version: v));
      case Entity.service:
        final s = db.service(id);
        if (s != null) db.putService(s.copyWith(version: v));
      case Entity.job:
        final j = db.job(id);
        if (j != null) db.putJob(j.copyWith(version: v));
    }
  }
}

/// Summary line for the UI.
String describe(SyncReport r) {
  if (r.offline) return 'Offline: changes are saved and will sync later';
  if (r.unauthorized) return 'Session expired: sign in again';
  if (r.error != null) return 'Sync failed: ${r.error}';
  final parts = <String>[
    if (r.pushed > 0) '${r.applied} sent',
    if (r.pulled > 0) '${r.pulled} received',
    if (r.conflicts > 0) '${r.conflicts} conflict(s) resolved',
    if (r.rejected > 0) '${r.rejected} rejected',
  ];
  return parts.isEmpty ? 'Up to date' : parts.join(', ');
}

// Keep the state machine reachable from the engine's public surface for callers that
// want to pre-check a transition without importing status.dart directly.
bool canTransition(JobStatus from, JobStatus to) => from.canMoveTo(to);
