import 'package:fieldbook_core/fieldbook_core.dart';

/// In-memory stand-in for the backend's sync endpoints (enough semantics for engine tests).
class FakeServer implements SyncApi {
  final Map<String, Map<String, dynamic>> rows =
      {}; // id -> {entity, data, version, seq, deleted}
  final Map<String, MutationResult> _seen = {};
  int seq = 0;
  bool offline = false;
  bool unauthorized = false;
  int failNextPushWith = 0; // http status
  int pushCalls = 0, changeCalls = 0;
  List<List<String>> pushedKeys = [];
  Set<String> rejectIds = {};
  Set<String> conflictIds = {};

  int cursorOverride = -1;

  void _guard() {
    if (offline) throw NetworkError('offline');
    if (unauthorized) throw Unauthorized();
  }

  /// Server-side edit (another device).
  void serverUpsert(String entity, String id, Map<String, dynamic> data) {
    final cur = rows[id];
    rows[id] = {
      'entity': entity,
      'data': <String, dynamic>{
        ...?(cur?['data'] as Map<String, dynamic>?),
        ...data,
        'id': id
      },
      'version': ((cur?['version'] as int?) ?? 0) + 1,
      'seq': ++seq,
      'deleted': false,
    };
    (rows[id]!['data'] as Map<String, dynamic>)['version'] =
        rows[id]!['version'];
  }

  void serverDelete(String id) {
    final cur = rows[id]!;
    cur['deleted'] = true;
    cur['version'] = (cur['version'] as int) + 1;
    cur['seq'] = ++seq;
  }

  SyncRecord _rec(String id) {
    final r = rows[id]!;
    final del = r['deleted'] as bool;
    return SyncRecord(
      entity: r['entity'] as String,
      id: id,
      seq: r['seq'] as int,
      version: r['version'] as int,
      deletedAt: del ? DateTime.utc(2026, 1, 1) : null,
      data: del
          ? null
          : <String, dynamic>{
              ...(r['data'] as Map<String, dynamic>),
              'version': r['version']
            },
    );
  }

  @override
  Future<PushResponse> push(List<Map<String, dynamic>> mutations) async {
    _guard();
    pushCalls++;
    if (failNextPushWith != 0) {
      final s = failNextPushWith;
      failNextPushWith = 0;
      throw ServerError(s, 'boom');
    }
    pushedKeys.add([for (final m in mutations) m['idempotency_key'] as String]);
    final results = <MutationResult>[];
    for (final m in mutations) {
      final key = m['idempotency_key'] as String;
      if (_seen.containsKey(key)) {
        results.add(_seen[key]!);
        continue;
      }
      final id = m['id'] as String;
      final op = m['op'] as String;
      final entity = m['entity'] as String;
      final data = (m['data'] as Map).cast<String, dynamic>();
      MutationResult res;
      if (rejectIds.contains(id)) {
        res = MutationResult(
            idempotencyKey: key,
            status: 'rejected',
            errorCode: 'validation_error',
            errorMessage: 'nope');
      } else if (op == 'create') {
        serverUpsert(
            entity, id, {if (entity == 'job') 'status': 'scheduled', ...data});
        res = MutationResult(
            idempotencyKey: key, status: 'applied', record: _rec(id));
      } else if (!rows.containsKey(id) || (rows[id]!['deleted'] as bool)) {
        res = MutationResult(
            idempotencyKey: key,
            status: 'rejected',
            errorCode: 'not_found',
            errorMessage: 'gone');
      } else if (op == 'delete') {
        serverDelete(id);
        res = MutationResult(
            idempotencyKey: key, status: 'applied', record: _rec(id));
      } else {
        final stale = m['base_version'] != null &&
            m['base_version'] != rows[id]!['version'];
        final patch = op == 'status' ? {'status': data['status']} : data;
        serverUpsert(entity, id, patch);
        res = MutationResult(
          idempotencyKey: key,
          status: stale || conflictIds.contains(id) ? 'conflict' : 'applied',
          record: _rec(id),
          conflict: stale || conflictIds.contains(id)
              ? {
                  'resolution': 'client_wins',
                  'reason': 'stale base_version',
                  'fields': patch.keys.toList()
                }
              : null,
        );
      }
      _seen[key] = res;
      results.add(res);
    }
    return PushResponse(results, seq);
  }

  @override
  Future<ChangesResponse> changes(int since, {int limit = 200}) async {
    _guard();
    changeCalls++;
    if (since > seq) throw CursorAhead();
    final ids = rows.keys
        .where((i) => (rows[i]!['seq'] as int) > since)
        .toList()
      ..sort(
          (a, b) => (rows[a]!['seq'] as int).compareTo(rows[b]!['seq'] as int));
    final page = ids.take(limit).toList();
    final cursor = page.isEmpty ? since : rows[page.last]!['seq'] as int;
    return ChangesResponse(
        [for (final i in page) _rec(i)], cursor, ids.length > limit);
  }
}

Map<String, dynamic> serverCustomer(String name) => {
      'name': name,
      'phone': null,
      'email': null,
      'address': null,
      'notes': null
    };

Map<String, dynamic> serverJob(String cust, String svc, DateTime start,
        {int minutes = 60, String status = 'scheduled'}) =>
    {
      'customer_id': cust,
      'service_id': svc,
      'title': null,
      'status': status,
      'starts_at': start.toUtc().toIso8601String(),
      'ends_at':
          start.add(Duration(minutes: minutes)).toUtc().toIso8601String(),
      'location': null,
      'notes': null,
    };

class Counter {
  int n = 0;
  String call() =>
      '00000000-0000-4000-8000-${(n++).toString().padLeft(12, '0')}';
}
