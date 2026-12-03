import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/locator.dart';
import '../models/prefs.dart';

class AppDb {
  final Database db;
  AppDb(this.db);

  static Future<AppDb> open() async {
    final path = p.join(await getDatabasesPath(), 'storyteller.db');
    final db = await openDatabase(path, version: 1, onCreate: (db, v) async {
      await db.execute('CREATE TABLE server(uuid TEXT PRIMARY KEY, baseUrl TEXT NOT NULL, username TEXT, createdAt INTEGER)');
      await db.execute('CREATE TABLE book(uuid TEXT PRIMARY KEY, serverUuid TEXT NOT NULL, json TEXT NOT NULL)');
      await db.execute('CREATE TABLE status(uuid TEXT PRIMARY KEY, serverUuid TEXT, name TEXT, isDefault INTEGER)');
      await db.execute('CREATE TABLE download(bookUuid TEXT, format TEXT, status TEXT NOT NULL, progress REAL DEFAULT 0, path TEXT, extra TEXT, PRIMARY KEY(bookUuid, format))');
      await db.execute('CREATE TABLE position(bookUuid TEXT PRIMARY KEY, locator TEXT NOT NULL, timestamp INTEGER NOT NULL, synced INTEGER NOT NULL DEFAULT 1)');
      await db.execute('CREATE TABLE bookmark(uuid TEXT PRIMARY KEY, bookUuid TEXT, locator TEXT, createdAt INTEGER)');
      await db.execute('CREATE TABLE highlight(uuid TEXT PRIMARY KEY, bookUuid TEXT, color TEXT, locator TEXT, createdAt INTEGER)');
      await db.execute('CREATE TABLE kv(key TEXT PRIMARY KEY, value TEXT)');
    });
    return AppDb(db);
  }

  // ---- kv / prefs
  Future<String?> getKv(String k) async {
    final r = await db.query('kv', where: 'key=?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  Future<void> setKv(String k, String v) => db.insert(
      'kv', {'key': k, 'value': v}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<Preferences> loadPrefs() async {
    final s = await getKv('prefs');
    return s == null ? const Preferences() : Preferences.fromJson(jsonDecode(s));
  }

  Future<void> savePrefs(Preferences p) => setKv('prefs', jsonEncode(p.toJson()));

  // ---- servers
  Future<List<Map<String, Object?>>> servers() => db.query('server', orderBy: 'createdAt');
  Future<void> upsertServer(String uuid, String baseUrl, String? username) =>
      db.insert(
          'server',
          {'uuid': uuid, 'baseUrl': baseUrl, 'username': username, 'createdAt': DateTime.now().millisecondsSinceEpoch},
          conflictAlgorithm: ConflictAlgorithm.replace);
  Future<void> deleteServer(String uuid) async {
    final books = await db.query('book', columns: ['uuid'], where: 'serverUuid=?', whereArgs: [uuid]);
    for (final b in books) {
      await db.delete('download', where: 'bookUuid=?', whereArgs: [b['uuid']]);
    }
    await db.delete('book', where: 'serverUuid=?', whereArgs: [uuid]);
    await db.delete('server', where: 'uuid=?', whereArgs: [uuid]);
  }

  // ---- books
  Future<List<Map<String, Object?>>> bookRows() => db.query('book');
  Future<void> replaceServerBooks(String serverUuid, List<Map<String, dynamic>> books) async {
    final batch = db.batch();
    batch.delete('book', where: 'serverUuid=?', whereArgs: [serverUuid]);
    for (final b in books) {
      batch.insert('book', {'uuid': b['uuid'], 'serverUuid': serverUuid, 'json': jsonEncode(b)},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<void> upsertBook(String serverUuid, Map<String, dynamic> b) => db.insert(
      'book', {'uuid': b['uuid'], 'serverUuid': serverUuid, 'json': jsonEncode(b)},
      conflictAlgorithm: ConflictAlgorithm.replace);

  // ---- statuses
  Future<void> saveStatuses(String serverUuid, List<Map<String, dynamic>> s) async {
    final batch = db.batch();
    batch.delete('status', where: 'serverUuid=?', whereArgs: [serverUuid]);
    for (final x in s) {
      batch.insert('status', {'uuid': x['uuid'], 'serverUuid': serverUuid, 'name': x['name'], 'isDefault': x['isDefault'] == true ? 1 : 0},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, Object?>>> statuses(String serverUuid) =>
      db.query('status', where: 'serverUuid=?', whereArgs: [serverUuid]);

  // ---- downloads
  Future<List<Map<String, Object?>>> downloads() => db.query('download');
  Future<void> setDownload(String bookUuid, String format, String status,
      {double progress = 0, String? path, String? extra}) async {
    final existing = await db.query('download', where: 'bookUuid=? AND format=?', whereArgs: [bookUuid, format]);
    final keepExtra = extra ?? (existing.isEmpty ? null : existing.first['extra'] as String?);
    final keepPath = path ?? (existing.isEmpty ? null : existing.first['path'] as String?);
    await db.insert('download',
        {'bookUuid': bookUuid, 'format': format, 'status': status, 'progress': progress, 'path': keepPath, 'extra': keepExtra},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteDownload(String bookUuid, String format) =>
      db.delete('download', where: 'bookUuid=? AND format=?', whereArgs: [bookUuid, format]);

  // ---- positions
  Future<TimestampedLocator?> position(String bookUuid) async {
    final r = await db.query('position', where: 'bookUuid=?', whereArgs: [bookUuid]);
    if (r.isEmpty) return null;
    return TimestampedLocator(
        BookLocator((jsonDecode(r.first['locator'] as String) as Map).cast()), r.first['timestamp'] as int);
  }

  Future<void> savePosition(String bookUuid, BookLocator l, int ts, {bool synced = false}) =>
      db.insert('position', {'bookUuid': bookUuid, 'locator': jsonEncode(l.toJson()), 'timestamp': ts, 'synced': synced ? 1 : 0},
          conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> markPositionSynced(String bookUuid, int ts) => db.update('position', {'synced': 1},
      where: 'bookUuid=? AND timestamp=?', whereArgs: [bookUuid, ts]);

  Future<List<Map<String, Object?>>> unsyncedPositions() =>
      db.query('position', where: 'synced=0');

  // ---- bookmarks & highlights
  Future<List<Map<String, Object?>>> bookmarks(String bookUuid) =>
      db.query('bookmark', where: 'bookUuid=?', whereArgs: [bookUuid], orderBy: 'createdAt');
  Future<void> addBookmark(String uuid, String bookUuid, BookLocator l) => db.insert(
      'bookmark', {'uuid': uuid, 'bookUuid': bookUuid, 'locator': jsonEncode(l.toJson()), 'createdAt': DateTime.now().millisecondsSinceEpoch});
  Future<void> deleteBookmark(String uuid) => db.delete('bookmark', where: 'uuid=?', whereArgs: [uuid]);

  Future<List<Map<String, Object?>>> highlights(String bookUuid) =>
      db.query('highlight', where: 'bookUuid=?', whereArgs: [bookUuid], orderBy: 'createdAt');
  Future<void> addHighlight(String uuid, String bookUuid, String color, BookLocator l) => db.insert(
      'highlight', {'uuid': uuid, 'bookUuid': bookUuid, 'color': color, 'locator': jsonEncode(l.toJson()), 'createdAt': DateTime.now().millisecondsSinceEpoch});
  Future<void> updateHighlightColor(String uuid, String color) =>
      db.update('highlight', {'color': color}, where: 'uuid=?', whereArgs: [uuid]);
  Future<void> deleteHighlight(String uuid) => db.delete('highlight', where: 'uuid=?', whereArgs: [uuid]);
}
