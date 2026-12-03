import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/book.dart';
import '../providers/providers.dart' show log;
import 'api_client.dart';
import 'db.dart';

/// Top-level on purpose: the closure passed to Isolate.run captures only these
/// two Strings. Written inline inside [DownloadService.download], the closure
/// shared a context with the progress callback / `this` (DB handle, Riverpod
/// closures) and Isolate.run failed with "object is unsendable" - after the
/// download had finished, which showed up as a silent "Retry".
Future<void> _extractZip(String zipPath, String dest) =>
    Isolate.run(() => extractFileToDisk(zipPath, dest));

class DownloadService {
  final AppDb db;
  DownloadService(this.db);

  final _cancel = <String, CancelToken>{};

  static Future<Directory> booksDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'books'));
    await d.create(recursive: true);
    return d;
  }

  static Future<String> pathFor(String bookUuid, BookFormat f) async =>
      p.join((await booksDir()).path, bookUuid, f.apiName);

  Future<void> download(
    Book book,
    BookFormat format,
    ApiClient api,
    void Function(double progress, String status) onUpdate,
  ) async {
    final key = '${book.uuid}|${format.apiName}';
    final token = CancelToken();
    _cancel[key] = token;
    final dest = await pathFor(book.uuid, format);
    // extractFileToDisk picks the decoder from the extension, so it must be .zip
    final zipPath = '$dest.zip';
    try {
      await db.setDownload(book.uuid, format.apiName, 'DOWNLOADING', progress: 0);
      onUpdate(0, 'DOWNLOADING');
      await Directory(p.dirname(dest)).create(recursive: true);
      var last = 0.0;
      await Dio().download(
        api.downloadUrl(book.uuid, format.apiName),
        zipPath,
        cancelToken: token,
        options: Options(headers: api.authHeaders, receiveTimeout: const Duration(minutes: 30)),
        onReceiveProgress: (r, t) {
          if (t <= 0) return;
          final prog = r / t * 0.9; // last 10% reserved for extraction
          if (prog - last > 0.01) {
            last = prog;
            onUpdate(prog, 'DOWNLOADING');
          }
        },
      );
      onUpdate(0.92, 'DOWNLOADING');
      final d = Directory(dest);
      if (await d.exists()) await d.delete(recursive: true);
      await d.create(recursive: true);
      log.i('Download finished (${await File(zipPath).length()} bytes), extracting');
      await _extractZip(zipPath, dest);
      await File(zipPath).delete();
      await db.setDownload(book.uuid, format.apiName, 'DOWNLOADED', progress: 1, path: dest);
      log.i('Download complete: ${book.uuid} (${format.apiName})');
      onUpdate(1, 'DOWNLOADED');
    } on DioException catch (e) {
      final cancelled = CancelToken.isCancel(e);
      log.e('Dio error: ${e.type.name} status=${e.response?.statusCode} ${e.message}');
      await _cleanup(zipPath);
      await db.deleteDownload(book.uuid, format.apiName);
      onUpdate(0, cancelled ? 'NONE' : 'ERROR');
      if (!cancelled) rethrow;
    } catch (e, st) {
      log.e('Download/extract failed: $e', error: e, stackTrace: st);
      await _cleanup(zipPath);
      await db.setDownload(book.uuid, format.apiName, 'ERROR');
      onUpdate(0, 'ERROR');
      rethrow;
    } finally {
      _cancel.remove(key);
    }
  }

  void cancel(String bookUuid, BookFormat f) =>
      _cancel['$bookUuid|${f.apiName}']?.cancel('cancelled');

  Future<void> _cleanup(String zip) async {
    final f = File(zip);
    if (await f.exists()) await f.delete();
  }

  Future<void> remove(String bookUuid, BookFormat f) async {
    final d = Directory(await pathFor(bookUuid, f));
    if (await d.exists()) await d.delete(recursive: true);
    await db.deleteDownload(bookUuid, f.apiName);
  }
}
