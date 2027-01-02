import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart' show DioException, CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import 'package:logger/logger.dart';
import 'package:uuid/uuid.dart';

import '../core/safe_path.dart';
import '../core/transport.dart';
import '../data/api_client.dart';
import '../data/db.dart';
import '../data/download_service.dart';
import '../models/book.dart';
import '../models/locator.dart';
import '../models/prefs.dart';

const _uuid = Uuid();
String newUuid() => _uuid.v4();

// ---------------------------------------------------------------- logging
class LogBuffer extends LogOutput {
  static final lines = <String>[];
  @override
  void output(OutputEvent event) {
    lines.addAll(event.lines);
    if (lines.length > 2000) lines.removeRange(0, lines.length - 2000);
  }
}

// ProductionFilter: the default filter silences everything in release builds,
// which is why the in-app log screen was empty when downloads failed.
final log = Logger(
  filter: ProductionFilter(),
  level: Level.debug,
  printer: SimplePrinter(printTime: true, colors: false),
  output: LogBuffer(),
);

// ------------------------------------------------------------ foundations
final dbProvider = Provider<AppDb>((ref) => throw UnimplementedError());
final initialPrefsProvider = Provider<Preferences>((ref) => const Preferences());
final secureProvider = Provider((ref) => const FlutterSecureStorage());
final downloadServiceProvider = Provider((ref) => DownloadService(ref.watch(dbProvider)));

// ------------------------------------------------------------------ prefs
class PrefsNotifier extends Notifier<Preferences> {
  @override
  Preferences build() => ref.read(initialPrefsProvider);
  void update(Preferences Function(Preferences) f) {
    state = f(state);
    ref.read(dbProvider).savePrefs(state);
  }
}

final prefsProvider = NotifierProvider<PrefsNotifier, Preferences>(PrefsNotifier.new);

// ---------------------------------------------------------------- servers
class ServerInfo {
  final String uuid, baseUrl;
  final String? username;
  ServerInfo(this.uuid, this.baseUrl, this.username);
}

class ServersNotifier extends Notifier<List<ServerInfo>> {
  @override
  List<ServerInfo> build() {
    _load();
    return [];
  }

  Future<void> _load() async {
    final rows = await ref.read(dbProvider).servers();
    state = rows
        .map((r) => ServerInfo(r['uuid'] as String, r['baseUrl'] as String, r['username'] as String?))
        .toList();
    if (state.isNotEmpty) ref.read(libraryProvider.notifier).refresh();
  }

  Future<String?> token(String serverUuid) =>
      ref.read(secureProvider).read(key: 'server.$serverUuid.token');

  Future<ApiClient> api(String serverUuid) async {
    final s = state.firstWhere((e) => e.uuid == serverUuid);
    return ApiClient(s.baseUrl, await token(serverUuid));
  }

  /// Persist a session obtained from the web-auth or device-code flow.
  Future<void> saveSession(String serverUrl, String accessToken, {String? username, String? existingUuid}) async {
    var url = Uri.parse(serverUrl).resolve('/').toString();
    final db = ref.read(dbProvider);
    final existing = existingUuid ??
        state.where((s) => s.baseUrl == url).map((s) => s.uuid).firstOrNull;
    final uuid = existing ?? newUuid();
    username ??= JwtDecoder.tryDecode(accessToken)?['sub'] as String?;
    await ref.read(secureProvider).write(key: 'server.$uuid.token', value: accessToken);
    await db.upsertServer(uuid, url, username);
    await _load();
  }

  Future<void> remove(String uuid) async {
    await ref.read(secureProvider).delete(key: 'server.$uuid.token');
    await ref.read(dbProvider).deleteServer(uuid);
    await _load();
    await ref.read(libraryProvider.notifier).reload();
  }
}

final serversProvider = NotifierProvider<ServersNotifier, List<ServerInfo>>(ServersNotifier.new);

// ---------------------------------------------------------------- library
class LibraryState {
  final List<Book> books;
  final Map<String, TimestampedLocator> positions;
  final bool loading;
  final String? error;
  const LibraryState({this.books = const [], this.positions = const {}, this.loading = false, this.error});
  LibraryState copyWith({List<Book>? books, Map<String, TimestampedLocator>? positions, bool? loading, String? error}) =>
      LibraryState(
          books: books ?? this.books,
          positions: positions ?? this.positions,
          loading: loading ?? this.loading,
          error: error);

  Book? byUuid(String uuid) => books.where((b) => b.uuid == uuid).firstOrNull;
}

class LibraryNotifier extends Notifier<LibraryState> {
  @override
  LibraryState build() {
    reload();
    return const LibraryState();
  }

  AppDb get _db => ref.read(dbProvider);

  Future<void> reload() async {
    final rows = await _db.bookRows();
    final books = <Book>[];
    for (final r in rows) {
      try {
        books.add(Book.fromJson((jsonDecode(r['json'] as String) as Map).cast(), r['serverUuid'] as String));
      } catch (e) {
        log.w('skipped an unreadable cached book: $e');
      }
    }
    final positions = <String, TimestampedLocator>{};
    for (final b in books) {
      final p = await _db.position(b.uuid);
      if (p != null) positions[b.uuid] = p;
    }
    state = state.copyWith(books: books, positions: positions);
  }

  Future<void> refresh() async {
    final servers = ref.read(serversProvider);
    if (servers.isEmpty) return;
    state = state.copyWith(loading: true, error: null);
    String? error;
    for (final s in servers) {
      try {
        final api = await ref.read(serversProvider.notifier).api(s.uuid);
        final received = await api.listBooks();
        // Validate before storing, so one bad record cannot poison the cache.
        final books = <Map<String, dynamic>>[];
        final parsed = <Book>[];
        for (final j in received) {
          try {
            parsed.add(Book.fromJson(j, s.uuid));
            books.add(j);
          } catch (e) {
            log.w('skipped an invalid book from the server: $e');
          }
        }
        if (books.isEmpty && received.isNotEmpty) throw const FormatException('no valid books in the response');
        await _db.replaceServerBooks(s.uuid, books);
        try {
          await _db.saveStatuses(s.uuid, await api.listStatuses());
        } catch (_) {}
        for (final b in parsed) {
          final sp = b.position;
          if (sp == null) continue;
          final local = await _db.position(b.uuid);
          if (local == null || sp.timestamp > local.timestamp) {
            await _db.savePosition(b.uuid, sp.locator, sp.timestamp, synced: true);
          }
        }
      } catch (e) {
        log.e('Failed to list books for ${s.baseUrl}: $e');
        final u = Uri.parse(s.baseUrl);
        error = transportFor(u) == Transport.refused
            ? '${u.host} needs HTTPS: log in again with an https:// address'
            : 'Failed to reach ${u.host}';
      }
    }
    await reload();
    state = state.copyWith(loading: false, error: error);
    ref.read(positionServiceProvider).flush();
  }

  Future<void> refreshBook(Book b) async {
    try {
      final api = await ref.read(serversProvider.notifier).api(b.serverUuid);
      final json = await api.getBook(b.uuid);
      if (Book.fromJson(json, b.serverUuid).uuid != b.uuid) throw const FormatException('server returned another book');
      await _db.upsertBook(b.serverUuid, json);
      await reload();
    } catch (e) {
      log.e('refreshBook failed: $e');
    }
  }

  Future<void> setStatus(Book b, StatusRef status) async {
    final api = await ref.read(serversProvider.notifier).api(b.serverUuid);
    await api.updateStatus(b.uuid, status.uuid);
    await refreshBook(b);
  }

  void setPosition(String bookUuid, TimestampedLocator p) {
    state = state.copyWith(positions: {...state.positions, bookUuid: p});
  }
}

final libraryProvider = NotifierProvider<LibraryNotifier, LibraryState>(LibraryNotifier.new);

final statusesProvider = FutureProvider.family<List<StatusRef>, String>((ref, serverUuid) async {
  final rows = await ref.read(dbProvider).statuses(serverUuid);
  return rows.map((r) => StatusRef(r['uuid'] as String, r['name'] as String, r['isDefault'] == 1)).toList();
});

// -------------------------------------------------------------- positions
class PositionService {
  final Ref ref;
  PositionService(this.ref);
  final _timers = <String, Timer>{};

  Future<void> save(Book book, BookLocator l) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    await ref.read(dbProvider).savePosition(book.uuid, l, ts);
    ref.read(libraryProvider.notifier).setPosition(book.uuid, TimestampedLocator(l, ts));
    _timers[book.uuid]?.cancel();
    _timers[book.uuid] = Timer(const Duration(seconds: 3), flush);
  }

  /// Ask the server for [book]'s position and keep it if it is newer than ours.
  /// Returns it only in that case; offline or slow servers return null.
  Future<TimestampedLocator?> pull(Book book) async {
    try {
      final api = await ref.read(serversProvider.notifier).api(book.serverUuid);
      final j = await api.getPosition(book.uuid).timeout(const Duration(seconds: 4));
      if (j == null || j['locator'] == null) return null;
      final remote = TimestampedLocator(
          BookLocator((j['locator'] as Map).cast<String, dynamic>()), (j['timestamp'] as num?)?.toInt() ?? 0);
      final db = ref.read(dbProvider);
      final local = await db.position(book.uuid);
      if (local != null && local.timestamp >= remote.timestamp) return null;
      await db.savePosition(book.uuid, remote.locator, remote.timestamp, synced: true);
      ref.read(libraryProvider.notifier).setPosition(book.uuid, remote);
      return remote;
    } catch (e) {
      log.w('position pull failed for ${book.uuid}: $e');
      return null;
    }
  }

  Future<void> flush() async {
    final db = ref.read(dbProvider);
    for (final r in await db.unsyncedPositions()) {
      final uuid = r['bookUuid'] as String;
      final book = ref.read(libraryProvider).byUuid(uuid);
      if (book == null) continue;
      try {
        final api = await ref.read(serversProvider.notifier).api(book.serverUuid);
        await api.updatePosition(uuid, (jsonDecode(r['locator'] as String) as Map).cast(), r['timestamp'] as int);
        await db.markPositionSynced(uuid, r['timestamp'] as int);
      } catch (e) {
        // 409: the server already holds a newer position, so stop retrying.
        if (e is DioException && e.response?.statusCode == 409) {
          await db.markPositionSynced(uuid, r['timestamp'] as int);
          continue;
        }
        log.w('position sync failed for $uuid: $e');
      }
    }
  }
}

final positionServiceProvider = Provider((ref) => PositionService(ref));

// -------------------------------------------------------------- downloads
class DownloadInfo {
  /// NONE | DOWNLOADING | PAUSED | EXTRACTING | DOWNLOADED | ERROR
  final String status;
  final double progress;
  final String? error; // human-readable reason when status == ERROR
  final int received; // bytes so far (the only progress when the size is unknown)
  const DownloadInfo(this.status, [this.progress = 0, this.error, this.received = 0]);
  bool get done => status == 'DOWNLOADED';
  bool get downloading => status == 'DOWNLOADING';
  bool get extracting => status == 'EXTRACTING';
  bool get paused => status == 'PAUSED';
  bool get failed => status == 'ERROR';

  /// A transfer or extraction is in flight (so don't start another one).
  bool get active => downloading || extracting;

  /// Part of the file is on disk, so Resume / Retry continues rather than restarts.
  bool get resumable => paused || (failed && progress > 0);
}

class DownloadsNotifier extends Notifier<Map<String, DownloadInfo>> {
  @override
  Map<String, DownloadInfo> build() {
    _load();
    return {};
  }

  Future<void> _load() async {
    final rows = await ref.read(dbProvider).downloads();
    final svc = ref.read(downloadServiceProvider);
    final out = <String, DownloadInfo>{};
    for (final r in rows) {
      final uuid = r['bookUuid'] as String;
      final fmt = BookFormat.values.where((f) => f.apiName == r['format']).firstOrNull;
      if (fmt == null || !isSafeId(uuid)) continue;
      var status = r['status'] as String;
      var progress = (r['progress'] as num?)?.toDouble() ?? 0;
      if (status == 'DOWNLOADING' || status == 'PAUSED' || status == 'EXTRACTING') {
        // The app died mid-transfer. If the partial zip is still there the
        // download can simply be resumed; otherwise it has to be retried.
        final partial = await svc.partialProgress(uuid, fmt);
        status = partial == null ? 'ERROR' : 'PAUSED';
        progress = partial ?? 0;
      }
      out['$uuid|${r['format']}'] = DownloadInfo(status, progress);
    }
    state = out;
  }

  static String key(String uuid, BookFormat f) => '$uuid|${f.apiName}';
  DownloadInfo of(String uuid, BookFormat f) => state[key(uuid, f)] ?? const DownloadInfo('NONE');

  static String describe(Object e) {
    if (e is DioException) {
      final code = e.response?.statusCode;
      final hint = switch (code) {
        401 || 403 => 'not authorised - log in to the server again (Settings > Servers)',
        404 => 'file not found on the server (format not available?)',
        _ => null,
      };
      return [
        if (code != null) 'HTTP $code',
        e.type.name,
        if (hint != null) hint else if (e.message != null) e.message!,
        if (e.error != null) '${e.error}',
      ].join(' - ');
    }
    return e.toString();
  }

  /// Starts a download, or continues one that was paused / interrupted
  /// (the service picks up the partial file on its own).
  Future<void> start(Book b, BookFormat f) async {
    final k = key(b.uuid, f);
    final svc = ref.read(downloadServiceProvider);
    if (svc.isRunning(b.uuid, f)) return;
    final before = state[k];
    log.i('${before?.resumable ?? false ? 'Resume' : 'Download'} requested: "${b.title}" (${f.apiName})');
    try {
      state = {...state, k: DownloadInfo('DOWNLOADING', before?.resumable ?? false ? before!.progress : 0)};
      final api = await ref.read(serversProvider.notifier).api(b.serverUuid);
      log.d('Using server ${b.serverUuid} (${api.baseUrl}), token ${api.token == null ? 'MISSING' : 'present'}');
      var lastStatus = '';
      await svc.download(b, f, api, (p, s, [r = 0]) {
        if (s != lastStatus) {
          lastStatus = s;
          log.d('Download state ${f.apiName} ${b.uuid}: $s (${(p * 100).toStringAsFixed(1)}%)');
        }
        state = {...state, k: DownloadInfo(s, p, null, r)};
      });
    } catch (e, st) {
      if (e is DioException && CancelToken.isCancel(e)) return;
      log.e('Download failed for ${b.uuid} (${f.apiName}): ${describe(e)}', error: e, stackTrace: st);
      state = {...state, k: DownloadInfo('ERROR', state[k]?.progress ?? 0, describe(e))};
    }
  }

  /// Stop transferring but keep the partial file.
  void pause(Book b, BookFormat f) => ref.read(downloadServiceProvider).pause(b.uuid, f);

  Future<void> resume(Book b, BookFormat f) => start(b, f);

  /// Abort and discard. A paused / failed download has no running task to
  /// report back, so its entry is cleared here.
  Future<void> cancel(Book b, BookFormat f) async {
    final svc = ref.read(downloadServiceProvider);
    final running = svc.isRunning(b.uuid, f);
    await svc.cancel(b.uuid, f);
    if (!running) state = {...state}..remove(key(b.uuid, f));
  }

  Future<void> remove(Book b, BookFormat f) async {
    await ref.read(downloadServiceProvider).remove(b.uuid, f);
    final m = {...state}..remove(key(b.uuid, f));
    state = m;
  }
}

final downloadsProvider = NotifierProvider<DownloadsNotifier, Map<String, DownloadInfo>>(DownloadsNotifier.new);

// ----------------------------------------------------------------- shelves
extension LibraryShelves on LibraryState {
  List<Book> get currentlyReading {
    final r = books.where((b) => b.status?.name == 'Reading').toList();
    r.sort((a, b) => (positions[b.uuid]?.timestamp ?? 0).compareTo(positions[a.uuid]?.timestamp ?? 0));
    return r;
  }

  List<Book> get recentlyAdded {
    final r = [...books]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return r.take(20).toList();
  }

  List<Book> get startReading =>
      books.where((b) => b.status?.name == 'To read' && positions[b.uuid] == null).toList();

  List<Book> get nextUp {
    final bySeries = <String, List<(double, Book)>>{};
    for (final b in books) {
      for (final s in b.series) {
        bySeries.putIfAbsent(s.uuid, () => []).add((s.position ?? 0, b));
      }
    }
    final out = <Book>{};
    for (final list in bySeries.values) {
      list.sort((a, b) => a.$1.compareTo(b.$1));
      final lastRead = list.lastWhere((e) => e.$2.status?.name == 'Read', orElse: () => (-1, list.first.$2));
      final lastUnread = list.lastWhere((e) => e.$2.status?.name != 'Read', orElse: () => (-1, list.first.$2));
      if (lastRead.$1 >= 0 && lastUnread.$1 >= 0 && lastRead.$1 < lastUnread.$1) out.add(lastUnread.$2);
    }
    return out.toList();
  }
}
