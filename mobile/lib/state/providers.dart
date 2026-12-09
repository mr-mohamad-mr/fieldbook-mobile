import 'dart:async';

import 'package:fieldbook_core/fieldbook_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the access token and API address live. Swapped for a fake in tests.
abstract class SessionStore {
  String? get token;
  String get baseUrl;
  Future<void> save({required String token});
  Future<void> setBaseUrl(String url);
  Future<void> clear();
}

class PrefsSessionStore implements SessionStore {
  PrefsSessionStore(this._prefs);
  final SharedPreferences _prefs;
  static const _tokenKey = 'fb.token';
  static const _urlKey = 'fb.baseUrl';
  // 10.0.2.2 is the Android emulator's alias for the host machine.
  static const defaultBaseUrl = 'http://10.0.2.2:8000';

  @override
  String? get token => _prefs.getString(_tokenKey);
  @override
  String get baseUrl => _prefs.getString(_urlKey) ?? defaultBaseUrl;
  @override
  Future<void> save({required String token}) =>
      _prefs.setString(_tokenKey, token);
  @override
  Future<void> setBaseUrl(String url) => _prefs.setString(_urlKey, url.trim());
  @override
  Future<void> clear() => _prefs.remove(_tokenKey);
}

class MemorySessionStore implements SessionStore {
  MemorySessionStore({this.token, this.baseUrl = 'http://localhost:8000'});
  @override
  String? token;
  @override
  String baseUrl;
  @override
  Future<void> save({required String token}) async => this.token = token;
  @override
  Future<void> setBaseUrl(String url) async => baseUrl = url;
  @override
  Future<void> clear() async => token = null;
}

/// How often to sync while the app is open; null turns the timer off (tests).
final syncIntervalProvider = Provider<Duration?>(
  (ref) => const Duration(seconds: 60),
);

final dbProvider = Provider<LocalDb>(
  (ref) => throw UnimplementedError('override dbProvider'),
);
final sessionStoreProvider = Provider<SessionStore>(
  (ref) => throw UnimplementedError('override sessionStoreProvider'),
);

/// Builds the API used by the sync engine. Overridden in tests with a fake.
final syncApiProvider = Provider<SyncApi>((ref) {
  final store = ref.watch(sessionStoreProvider);
  return HttpSyncApi(baseUrl: store.baseUrl, token: () => store.token ?? '');
});

final authApiProvider = Provider<AuthApi>(
  (ref) => AuthApi(baseUrl: ref.watch(sessionStoreProvider).baseUrl),
);

final repositoryProvider = Provider<Repository>(
  (ref) => Repository(ref.watch(dbProvider)),
);

/// Signed-in state: the token, or null when signed out.
class SessionController extends Notifier<String?> {
  @override
  String? build() => ref.watch(sessionStoreProvider).token;

  Future<void> signIn(String token) async {
    await ref.read(sessionStoreProvider).save(token: token);
    state = token;
  }

  /// Explicit sign-out: forget the token and all local data, including unsent edits.
  Future<void> signOut() async {
    await ref.read(sessionStoreProvider).clear();
    ref.read(dbProvider).wipe(includeOutbox: true);
    ref.read(dataRevisionProvider.notifier).bump();
    state = null;
  }

  /// The server refused the token: sign in again, but keep local data and queued edits.
  Future<void> sessionExpired() async {
    await ref.read(sessionStoreProvider).clear();
    state = null;
  }
}

final sessionProvider = NotifierProvider<SessionController, String?>(
  SessionController.new,
);

/// Bumped after every local write or sync so screens re-read SQLite.
class DataRevision extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final dataRevisionProvider = NotifierProvider<DataRevision, int>(
  DataRevision.new,
);

final customersProvider = Provider<List<Customer>>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(dbProvider).customers();
});

final servicesProvider = Provider<List<Service>>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(dbProvider).services();
});

final jobsProvider = Provider<List<Job>>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(dbProvider).jobs();
});

final conflictsProvider = Provider<List<LocalConflict>>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(dbProvider).conflicts();
});

final pendingCountProvider = Provider<int>((ref) {
  ref.watch(dataRevisionProvider);
  return ref.watch(dbProvider).outboxCount();
});

class SyncState {
  const SyncState({
    this.syncing = false,
    this.message = 'Not synced yet',
    this.lastReport,
  });
  final bool syncing;
  final String message;
  final SyncReport? lastReport;
  SyncState copyWith({
    bool? syncing,
    String? message,
    SyncReport? lastReport,
  }) => SyncState(
    syncing: syncing ?? this.syncing,
    message: message ?? this.message,
    lastReport: lastReport ?? this.lastReport,
  );
}

class SyncController extends Notifier<SyncState> {
  Timer? _timer;

  @override
  SyncState build() {
    ref.onDispose(() => _timer?.cancel());
    return const SyncState();
  }

  SyncEngine get _engine =>
      SyncEngine(ref.read(dbProvider), ref.read(syncApiProvider));

  /// Sync every [every] while the app is open.
  void startPeriodic({Duration every = const Duration(seconds: 60)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => sync());
  }

  void stopPeriodic() => _timer?.cancel();

  Future<void> sync() async {
    if (state.syncing || ref.read(sessionProvider) == null) return;
    state = state.copyWith(syncing: true);
    final report = await _engine.sync();
    ref.read(dataRevisionProvider.notifier).bump();
    if (report.unauthorized) {
      await ref.read(sessionProvider.notifier).sessionExpired();
    }
    state = SyncState(
      syncing: false,
      message: describe(report),
      lastReport: report,
    );
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncState>(
  SyncController.new,
);

/// Local write helper: run [body], refresh screens, and try to sync in the background.
extension WriteRef on WidgetRef {
  T write<T>(T Function(Repository repo) body) {
    final result = body(read(repositoryProvider));
    read(dataRevisionProvider.notifier).bump();
    unawaited(read(syncControllerProvider.notifier).sync());
    return result;
  }
}
