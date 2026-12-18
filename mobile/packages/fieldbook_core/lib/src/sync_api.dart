import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// No connectivity / timeout. The outbox is kept and retried later.
class NetworkError implements Exception {
  NetworkError(this.message);
  final String message;
  @override
  String toString() => 'NetworkError: $message';
}

/// The access token was refused (HTTP 401).
class Unauthorized implements Exception {
  @override
  String toString() => 'Unauthorized';
}

/// Our cursor is ahead of the server (HTTP 409 cursor_ahead): wipe and full-sync.
class CursorAhead implements Exception {
  @override
  String toString() => 'CursorAhead';
}

class ServerError implements Exception {
  ServerError(this.status, this.body);
  final int status;
  final String body;
  @override
  String toString() => 'ServerError($status): $body';
}

class ApiException implements Exception {
  ApiException(this.status, this.message, {this.retryAfter});
  final int status;
  final String message;

  /// How long the server asked us to wait (HTTP 429 `Retry-After`, in seconds).
  /// Null when the server gave no usable value.
  final Duration? retryAfter;

  /// The server is throttling failed sign-ins for this account or device.
  bool get isRateLimited => status == 429;
  @override
  String toString() => message;
}

class SyncRecord {
  SyncRecord({
    required this.entity,
    required this.id,
    required this.seq,
    required this.version,
    this.deletedAt,
    this.data,
  });
  final String entity, id;
  final int seq, version;
  final DateTime? deletedAt;
  final Map<String, dynamic>? data;

  bool get isTombstone => deletedAt != null || data == null;

  factory SyncRecord.fromJson(Map<String, dynamic> j) => SyncRecord(
        entity: j['entity'] as String,
        id: j['id'] as String,
        seq: j['seq'] as int,
        version: j['version'] as int,
        deletedAt: j['deleted_at'] == null
            ? null
            : DateTime.parse(j['deleted_at'] as String),
        data: (j['data'] as Map?)?.cast<String, dynamic>(),
      );
}

class MutationResult {
  MutationResult({
    required this.idempotencyKey,
    required this.status,
    this.record,
    this.conflict,
    this.errorCode,
    this.errorMessage,
    this.overlaps = const [],
  });
  final String idempotencyKey;

  /// applied | conflict | rejected
  final String status;
  final SyncRecord? record;
  final Map<String, dynamic>? conflict;
  final String? errorCode, errorMessage;
  final List<String> overlaps;

  factory MutationResult.fromJson(Map<String, dynamic> j) => MutationResult(
        idempotencyKey: j['idempotency_key'] as String,
        status: j['status'] as String,
        record: j['record'] == null
            ? null
            : SyncRecord.fromJson((j['record'] as Map).cast<String, dynamic>()),
        conflict: (j['conflict'] as Map?)?.cast<String, dynamic>(),
        errorCode: (j['error'] as Map?)?['code'] as String?,
        errorMessage: (j['error'] as Map?)?['message'] as String?,
        overlaps: ((j['overlaps'] as List?) ?? const []).cast<String>(),
      );
}

class PushResponse {
  PushResponse(this.results, this.cursor);
  final List<MutationResult> results;
  final int cursor;
}

class ChangesResponse {
  ChangesResponse(this.changes, this.cursor, this.hasMore);
  final List<SyncRecord> changes;
  final int cursor;
  final bool hasMore;
}

abstract class SyncApi {
  Future<PushResponse> push(List<Map<String, dynamic>> mutations);
  Future<ChangesResponse> changes(int since, {int limit = 200});
}

class AuthSession {
  AuthSession(this.token);
  final String token;
}

/// HTTP implementation against the FastAPI backend.
class HttpSyncApi implements SyncApi {
  HttpSyncApi({
    required this.baseUrl,
    required this.token,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _http = client ?? http.Client();

  final String baseUrl;
  final String Function() token;
  final http.Client _http;
  final Duration timeout;

  Uri _uri(String path, [Map<String, String>? q]) =>
      Uri.parse(baseUrl.replaceFirst(RegExp(r'/+$'), '') + path)
          .replace(queryParameters: q);

  Map<String, String> get _headers => {
        'Authorization': 'Bearer ${token()}',
        'Content-Type': 'application/json',
      };

  Future<http.Response> _send(Future<http.Response> Function() f) async {
    try {
      return await f().timeout(timeout);
    } on TimeoutException {
      throw NetworkError('timeout');
    } on SocketException catch (e) {
      throw NetworkError(e.message);
    } on http.ClientException catch (e) {
      throw NetworkError(e.message);
    }
  }

  @override
  Future<PushResponse> push(List<Map<String, dynamic>> mutations) async {
    final r = await _send(() => _http.post(_uri('/sync/push'),
        headers: _headers, body: jsonEncode({'mutations': mutations})));
    final body = _check(r);
    return PushResponse(
      ((body['results'] as List).cast<Map>())
          .map((m) => MutationResult.fromJson(m.cast<String, dynamic>()))
          .toList(),
      body['cursor'] as int,
    );
  }

  @override
  Future<ChangesResponse> changes(int since, {int limit = 200}) async {
    final r = await _send(() => _http.get(
        _uri('/sync/changes', {'since': '$since', 'limit': '$limit'}),
        headers: _headers));
    if (r.statusCode == 409 && r.body.contains('cursor_ahead')) {
      throw CursorAhead();
    }
    final body = _check(r);
    return ChangesResponse(
      ((body['changes'] as List).cast<Map>())
          .map((m) => SyncRecord.fromJson(m.cast<String, dynamic>()))
          .toList(),
      body['cursor'] as int,
      body['has_more'] as bool,
    );
  }

  Map<String, dynamic> _check(http.Response r) {
    if (r.statusCode == 401) throw Unauthorized();
    if (r.statusCode >= 500) throw ServerError(r.statusCode, r.body);
    if (r.statusCode >= 400) throw ServerError(r.statusCode, r.body);
    return (jsonDecode(r.body) as Map).cast<String, dynamic>();
  }
}

/// Register / login (no token needed).
class AuthApi {
  AuthApi(
      {required this.baseUrl,
      http.Client? client,
      this.timeout = const Duration(seconds: 20)})
      : _http = client ?? http.Client();
  final String baseUrl;
  final http.Client _http;
  final Duration timeout;

  Uri _uri(String path) =>
      Uri.parse(baseUrl.replaceFirst(RegExp(r'/+$'), '') + path);

  Future<String> login(String email, String password) =>
      _token('/auth/login', {'email': email, 'password': password});

  Future<String> register({
    required String businessName,
    required String fullName,
    required String email,
    required String password,
    String timezone = 'UTC',
  }) =>
      _token('/auth/register', {
        'business_name': businessName,
        'full_name': fullName,
        'email': email,
        'password': password,
        'timezone': timezone,
      });

  Future<String> _token(String path, Map<String, dynamic> body) async {
    final http.Response r;
    try {
      r = await _http
          .post(_uri(path),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(body))
          .timeout(timeout);
    } on TimeoutException {
      throw NetworkError('timeout');
    } on SocketException catch (e) {
      throw NetworkError(e.message);
    } on http.ClientException catch (e) {
      throw NetworkError(e.message);
    }
    if (r.statusCode == 201 || r.statusCode == 200) {
      return (jsonDecode(r.body) as Map)['access_token'] as String;
    }
    var msg = 'Request failed (${r.statusCode})';
    try {
      final d = (jsonDecode(r.body) as Map)['detail'];
      if (d is String) msg = d;
    } catch (_) {}
    throw ApiException(r.statusCode, msg,
        retryAfter: parseRetryAfter(r.headers['retry-after']));
  }
}

/// Parses a `Retry-After` header given in delta-seconds. HTTP-date values and
/// anything malformed or negative return null rather than a guess.
Duration? parseRetryAfter(String? header) {
  if (header == null) return null;
  final seconds = int.tryParse(header.trim());
  if (seconds == null || seconds < 0) return null;
  return Duration(seconds: seconds);
}
