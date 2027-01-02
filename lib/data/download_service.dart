import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/safe_path.dart';
import '../models/book.dart';
import '../providers/providers.dart' show log;
import 'api_client.dart';
import 'epub_package.dart' show audioExtensions;
import 'db.dart';
import 'secure_http.dart';

/// Top-level on purpose: the closure passed to Isolate.run captures only
/// Strings and a SendPort. Written inline inside [DownloadService.download],
/// the closure shared a context with the progress callback / `this` (DB handle,
/// Riverpod closures) and Isolate.run failed with "object is unsendable" -
/// after the download had finished, which showed up as a silent "Retry".
///
/// Extracts entry by entry (each one streamed straight to disk) instead of
/// extractFileToDisk, which gave no feedback for big audiobooks, so the UI sat
/// on "unpacking" with nothing moving. [onProgress] gets a 0..1 fraction.
Future<void> _extractZip(String zipPath, String dest, void Function(double) onProgress) async {
  final port = ReceivePort();
  final sub = port.listen((m) {
    if (m is double) onProgress(m);
    if (m is String) log.d(m); // the isolate has its own log buffer, so it mails lines home
  });
  final send = port.sendPort;
  try {
    await _runExtractIsolate(zipPath, dest, send);
  } finally {
    await sub.cancel();
    port.close();
  }
}

/// Separate top-level function so the closure's context holds nothing but
/// these three sendable values (see the note on [_extractZip]).
Future<void> _runExtractIsolate(String zipPath, String dest, SendPort send) =>
    Isolate.run(() => _extractZipSync(zipPath, dest, send));

Future<void> _extractZipSync(String zipPath, String dest, SendPort progress) async {
  final sw = Stopwatch()..start();
  void say(String m) => progress.send('Extract [${sw.elapsedMilliseconds} ms]: $m');
  final input = InputFileStream(zipPath);
  try {
    say('reading zip directory of $zipPath');
    final archive = ZipDecoder().decodeBuffer(input);
    final root = p.normalize(p.absolute(dest));
    var total = 0, fileCount = 0;
    for (final f in archive.files) {
      if (f.isFile) {
        total += f.size;
        fileCount++;
      }
    }
    say('${archive.files.length} entries ($fileCount files, $total bytes uncompressed) -> $dest');
    var done = 0, lastSent = -1.0, n = 0;
    for (final f in archive.files) {
      final out = p.normalize(p.absolute(p.join(dest, f.name)));
      // Zip-slip guard: never write outside the destination folder.
      if (out != root && !p.isWithin(root, out)) {
        say('SKIPPED entry outside destination: ${f.name}');
        continue;
      }
      if (!f.isFile) {
        await Directory(out).create(recursive: true);
        continue;
      }
      await Directory(p.dirname(out)).create(recursive: true);
      n++;
      if (n <= 30 || n % 25 == 0) say('file $n/$fileCount: ${f.name} (${f.size} bytes)');
      final os = OutputFileStream(out);
      try {
        f.writeContent(os);
      } catch (e) {
        say('FAILED on ${f.name}: $e');
        rethrow;
      } finally {
        await os.close();
      }
      done += f.size;
      final frac = total > 0 ? done / total : 0.0;
      if (frac - lastSent >= 0.01) {
        lastSent = frac;
        progress.send(frac);
      }
    }
    say('done, $n files written');
  } catch (e) {
    say('FAILED while reading/extracting: $e');
    rethrow;
  } finally {
    await input.close();
  }
}

/// The connection ended before the whole file arrived. The partial zip is kept
/// so the download can continue from where it stopped.
class DownloadIncomplete implements Exception {
  final int received, total;
  DownloadIncomplete(this.received, this.total);
  @override
  String toString() => 'connection closed early ($received of $total bytes) - tap Resume to continue';
}

/// What we remember about the partial zip so a later request can continue it.
class _Meta {
  final int total; // size of the whole zip in bytes (0 = unknown)
  final String? validator; // strong ETag or Last-Modified, sent back as If-Range
  final String? filename; // from Content-Disposition; used when the download is a single file, not a zip
  const _Meta({this.total = 0, this.validator, this.filename});

  String encode() => jsonEncode({
        'total': total,
        if (validator != null) 'validator': validator,
        if (filename != null) 'filename': filename,
      });

  static _Meta decode(String? s) {
    if (s == null || s.isEmpty) return const _Meta();
    try {
      final m = (jsonDecode(s) as Map).cast<String, dynamic>();
      return _Meta(total: (m['total'] as num?)?.toInt() ?? 0, validator: m['validator'] as String?, filename: m['filename'] as String?);
    } catch (_) {
      return const _Meta();
    }
  }
}

class DownloadService {
  final AppDb db;
  DownloadService(this.db);

  final _cancel = <String, CancelToken>{};
  final _pausing = <String>{};

  static String _key(String bookUuid, BookFormat f) => '$bookUuid|${f.apiName}';

  static Future<Directory> booksDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'books'));
    await d.create(recursive: true);
    return d;
  }

  static Future<String> pathFor(String bookUuid, BookFormat f) async {
    // Last line of defence: everything written or deleted goes through here.
    if (!isSafeId(bookUuid)) throw ArgumentError.value(bookUuid, 'bookUuid', 'not a valid book id');
    return p.join((await booksDir()).path, bookUuid, f.apiName);
  }

  // extractFileToDisk picks the decoder from the extension, so it must be .zip
  static Future<String> zipPathFor(String bookUuid, BookFormat f) async => '${await pathFor(bookUuid, f)}.zip';

  bool isRunning(String bookUuid, BookFormat f) => _cancel.containsKey(_key(bookUuid, f));

  /// Fraction (0..0.9) of a partial download left on disk, or null if there is none.
  Future<double?> partialProgress(String bookUuid, BookFormat f) async {
    final zip = File(await zipPathFor(bookUuid, f));
    if (!await zip.exists()) return null;
    final have = await zip.length();
    if (have == 0) return null;
    final meta = await _loadMeta(bookUuid, f);
    return meta.total > 0 ? (have / meta.total * 0.9).clamp(0.0, 0.9).toDouble() : 0.0;
  }

  Future<_Meta> _loadMeta(String bookUuid, BookFormat f) async {
    final rows = await db.downloads();
    final r = rows.where((r) => r['bookUuid'] == bookUuid && r['format'] == f.apiName).firstOrNull;
    return _Meta.decode(r?['extra'] as String?);
  }

  /// Downloads (or continues downloading) [format] of [book].
  ///
  /// If a partial zip is on disk the request carries a `Range` header and the
  /// bytes are appended, so pausing, losing the connection or restarting the
  /// app never throws away what has already arrived. A server that ignores
  /// `Range` just answers 200 and the file is restarted from zero.
  Future<void> download(
    Book book,
    BookFormat format,
    ApiClient api,
    void Function(double progress, String status, [int received]) onUpdate,
  ) async {
    final key = _key(book.uuid, format);
    if (_cancel.containsKey(key)) return; // already running
    final token = CancelToken();
    _cancel[key] = token;
    _pausing.remove(key);
    final dest = await pathFor(book.uuid, format);
    final zip = File('$dest.zip');
    var progress = 0.0;
    final sw = Stopwatch()..start();
    log.d('Download start: "${book.title}" ${book.uuid} (${format.apiName}) -> $dest');
    try {
      await Directory(p.dirname(dest)).create(recursive: true);
      var meta = await _loadMeta(book.uuid, format);
      var have = await zip.exists() ? await zip.length() : 0;
      if (have == 0) meta = const _Meta();
      progress = meta.total > 0 ? (have / meta.total * 0.9).clamp(0.0, 0.9).toDouble() : 0.0;
      await db.setDownload(book.uuid, format.apiName, 'DOWNLOADING', progress: progress);
      onUpdate(progress, 'DOWNLOADING');
      if (have > 0) log.i('Resuming download of ${book.uuid} (${format.apiName}) at $have bytes');

      if (!(meta.total > 0 && have == meta.total)) {
        var last = progress, lastBytes = 0, lastLogged = -1;
        meta = await _fetch(
          api: api,
          book: book,
          format: format,
          zip: zip,
          meta: meta,
          token: token,
          onProgress: (received, total) {
            if (total <= 0) {
              // Server didn't say how big the file is (zip built on the fly):
              // there's no percentage, so report megabytes instead.
              if (received - lastBytes >= 512 * 1024) {
                lastBytes = received;
                onUpdate(0, 'DOWNLOADING', received);
              }
              return;
            }
            progress = received / total * 0.9; // last 10% reserved for extraction
            if (progress - last > 0.01) {
              last = progress;
              onUpdate(progress, 'DOWNLOADING', received);
            }
            final tenth = (progress / 0.9 * 10).floor();
            if (tenth != lastLogged) {
              lastLogged = tenth;
              log.i('Download ${book.uuid} (${format.apiName}): ${tenth * 10}% ($received of $total bytes)');
            }
          },
        );
      }

      // Past this point the transfer is finished; extraction can't be paused.
      progress = 0.92;
      await db.setDownload(book.uuid, format.apiName, 'EXTRACTING', progress: progress);
      onUpdate(progress, 'EXTRACTING');
      final d = Directory(dest);
      if (await d.exists()) await d.delete(recursive: true);
      await d.create(recursive: true);
      log.i('Download finished (${await zip.length()} bytes) after ${sw.elapsed.inSeconds}s');
      // The server sends an EPUB (a zip) for ebook / readaloud, but a single
      // audio file (e.g. .m4b) for audiobooks. Only zips are extracted.
      if (await _logZipHead(zip)) {
        log.i('Extracting zip');
        var lastExtract = 0.0;
        await _extractZip(zip.path, dest, (f) {
          final pr = 0.92 + f * 0.08; // extraction fills the last 8%
          if (pr - lastExtract >= 0.01) {
            lastExtract = pr;
            onUpdate(pr, 'EXTRACTING');
          }
        });
        log.d('Extraction finished after ${sw.elapsed.inSeconds}s total, deleting zip');
        await zip.delete();
      } else {
        final name = meta.filename ?? 'audiobook.m4b';
        final target = p.join(dest, name);
        log.i('Not a zip: keeping it as a single file: $target');
        await zip.rename(target);
      }
      await _logDestSummary(dest);
      await db.setDownload(book.uuid, format.apiName, 'DOWNLOADED', progress: 1, path: dest, extra: '');
      log.i('Download complete: ${book.uuid} (${format.apiName}) in ${sw.elapsed.inSeconds}s');
      onUpdate(1, 'DOWNLOADED');
    } catch (e, st) {
      // Cancelling can surface as a DioException, a socket error or a clean
      // end of stream depending on the platform, so go by the token.
      if (token.isCancelled) {
        if (_pausing.contains(key)) {
          log.i('Download paused: ${book.uuid} (${format.apiName}) at ${(progress * 100).round()}%');
          await db.setDownload(book.uuid, format.apiName, 'PAUSED', progress: progress);
          onUpdate(progress, 'PAUSED');
        } else {
          log.i('Download cancelled: ${book.uuid} (${format.apiName})');
          await _discard(book.uuid, format);
          onUpdate(0, 'NONE');
        }
        return;
      }
      if (e is DioException) {
        log.e('Dio error: ${e.type.name} status=${e.response?.statusCode} ${e.message} error=${e.error} url=${e.requestOptions.uri} at ${(progress * 100).round()}% after ${sw.elapsed.inSeconds}s');
        // An HTTP error means the server refused: the partial file is useless.
        // A dropped connection keeps it, so Retry continues instead of restarting.
        final refused = e.response != null;
        if (refused) await _cleanup(zip.path);
        final keep = refused ? 0.0 : progress;
        await db.setDownload(book.uuid, format.apiName, 'ERROR', progress: keep);
        onUpdate(keep, 'ERROR');
      } else if (e is DownloadIncomplete || e is SocketException || e is HttpException || e is TimeoutException) {
        log.e('Download interrupted: $e (${e.runtimeType}) at ${(progress * 100).round()}% after ${sw.elapsed.inSeconds}s');
        await db.setDownload(book.uuid, format.apiName, 'ERROR', progress: progress);
        onUpdate(progress, 'ERROR');
      } else {
        // Extraction or disk problems: the zip may be corrupt, start over next time.
        log.e('Download/extract failed: $e (${e.runtimeType}) after ${sw.elapsed.inSeconds}s', error: e, stackTrace: st);
        await _cleanup(zip.path);
        await db.setDownload(book.uuid, format.apiName, 'ERROR');
        onUpdate(0, 'ERROR');
      }
      rethrow;
    } finally {
      _cancel.remove(key);
      _pausing.remove(key);
    }
  }

  /// Logs the first bytes of the downloaded file. A real zip starts with "PK";
  /// anything else (an HTML/JSON error page, say) is shown as text.
  Future<bool> _logZipHead(File zip) async {
    try {
      final raf = await zip.open();
      final head = await raf.read(256);
      await raf.close();
      final isZip = head.length >= 4 && head[0] == 0x50 && head[1] == 0x4B;
      if (isZip) {
        log.d('File header: PK zip signature');
      } else {
        final isMp4 = head.length >= 12 && utf8.decode(head.sublist(4, 8), allowMalformed: true) == 'ftyp';
        log.d(isMp4
            ? 'File header: MP4/M4A/M4B audio (ftyp), not a zip'
            : 'File header is not a zip. First bytes as text: ${utf8.decode(head, allowMalformed: true).replaceAll(RegExp(r'\s+'), ' ')}');
      }
      return isZip;
    } catch (e) {
      log.w('Could not inspect downloaded file: $e');
      return true; // fall back to the old behaviour (try to extract)
    }
  }

  /// A safe file name for a single-file download, from Content-Disposition
  /// (`filename="Dragon Haven.m4b"`), with an extension guessed from the
  /// content type if the name has no audio extension.
  static String? _filenameFrom(String? disposition, String? contentType) {
    String? raw;
    if (disposition != null) {
      final star = RegExp(r"filename\*\s*=\s*[^']*'[^']*'([^;]+)", caseSensitive: false).firstMatch(disposition);
      final plain = RegExp(r'filename\s*=\s*"?([^";]+)"?', caseSensitive: false).firstMatch(disposition);
      if (star != null) {
        try {
          raw = Uri.decodeComponent(star.group(1)!.trim());
        } catch (_) {}
      }
      raw ??= plain?.group(1)?.trim();
    }
    var name = raw == null ? '' : p.basename(raw).replaceAll(RegExp(r'[^\p{L}\p{N} ._-]', unicode: true), '').trim();
    if (name.isEmpty || name.startsWith('.')) name = 'audiobook';
    if (!audioExtensions.contains(p.extension(name).toLowerCase())) {
      final ct = (contentType ?? '').toLowerCase();
      name += ct.contains('mpeg') ? '.mp3' : ct.contains('ogg') ? '.ogg' : ct.contains('flac') ? '.flac' : '.m4b';
    }
    return name;
  }

  /// Logs what ended up on disk after extraction.
  Future<void> _logDestSummary(String dest) async {
    try {
      var files = 0, bytes = 0;
      final sample = <String>[];
      await for (final e in Directory(dest).list(recursive: true, followLinks: false)) {
        if (e is File) {
          files++;
          bytes += await e.length();
          if (sample.length < 8) sample.add(p.relative(e.path, from: dest));
        }
      }
      log.d('On disk: $files files, $bytes bytes in $dest; e.g. ${sample.join(', ')}');
    } catch (e) {
      log.w('Could not summarise $dest: $e');
    }
  }

  /// Streams the zip into [zip], appending when the server honours `Range`.
  /// Returns the metadata of the finished file.
  Future<_Meta> _fetch({
    required ApiClient api,
    required Book book,
    required BookFormat format,
    required File zip,
    required _Meta meta,
    required CancelToken token,
    required void Function(int received, int total) onProgress,
  }) async {
    var have = await zip.exists() ? await zip.length() : 0;
    for (var attempt = 0; attempt < 2; attempt++) {
      final resume = have > 0;
      log.d('Fetch attempt ${attempt + 1}: GET ${api.downloadUrl(book.uuid, format.apiName)} '
          '${resume ? 'Range: bytes=$have-' : 'no Range'}${resume && meta.validator != null ? ' If-Range: ${meta.validator}' : ''}');
      final resp = await secureDio().get<ResponseBody>(
        api.downloadUrl(book.uuid, format.apiName),
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          headers: {
            ...api.authHeaders,
            if (resume) 'Range': 'bytes=$have-',
            if (resume && meta.validator != null) 'If-Range': meta.validator!,
          },
          receiveTimeout: const Duration(minutes: 30),
          validateStatus: (s) => s == 200 || s == 206 || s == 416,
        ),
      );
      final body = resp.data!;
      final status = resp.statusCode ?? 200;
      final headers = resp.headers;
      log.d('Response: HTTP $status, content-type=${headers.value('content-type')}, '
          'content-length=${headers.value('content-length')}, content-range=${headers.value('content-range')}, '
          'accept-ranges=${headers.value('accept-ranges')}, etag=${headers.value('etag')}, '
          'content-disposition=${headers.value('content-disposition')}, '
          'content-encoding=${headers.value('content-encoding')}, transfer-encoding=${headers.value('transfer-encoding')}');

      if (status == 416) {
        // Range not satisfiable: either we already have everything, or the
        // partial file doesn't match the server any more.
        await body.stream.drain<void>();
        if (meta.total > 0 && have == meta.total) return meta;
        await _cleanup(zip.path);
        have = 0;
        meta = const _Meta();
        continue;
      }

      final bool append;
      final int total;
      if (status == 206) {
        // Content-Range: bytes 100-999/1000
        final m = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(headers.value('content-range') ?? '');
        final start = m == null ? have : int.parse(m.group(1)!);
        if (start != have) {
          // The server resumed somewhere else; don't stitch mismatched bytes.
          await body.stream.drain<void>();
          await _cleanup(zip.path);
          have = 0;
          meta = const _Meta();
          continue;
        }
        total = (m != null && m.group(3) != '*')
            ? int.parse(m.group(3)!)
            : (int.tryParse(headers.value('content-length') ?? '') ?? 0) + have;
        append = true;
      } else {
        // 200: the whole file (no Range support, or the file changed).
        total = int.tryParse(headers.value('content-length') ?? '') ?? 0;
        append = false;
        have = 0;
      }

      final etag = headers.value('etag');
      final validator = (etag != null && !etag.startsWith('W/')) ? etag : headers.value('last-modified');
      meta = _Meta(total: total, validator: validator, filename: _filenameFrom(headers.value('content-disposition'), headers.value('content-type')));
      log.d('Expecting $total bytes total (${append ? 'appending to $have existing' : 'fresh file'}), validator=$validator');
      await db.setDownload(book.uuid, format.apiName, 'DOWNLOADING', extra: meta.encode());

      var received = have;
      // Written through a RandomAccessFile with every write awaited, so the
      // network is held back while the disk catches up (an IOSink just buffers
      // in memory, which on a big audiobook bogs the app down).
      final raf = await zip.open(mode: append ? FileMode.append : FileMode.write);
      try {
        // A connection that goes silent would otherwise hang forever.
        await for (final chunk in body.stream.timeout(const Duration(seconds: 60))) {
          await raf.writeFrom(chunk);
          received += chunk.length;
          onProgress(received, total);
        }
      } finally {
        // Always close: the file length must be exact for the next Range.
        try {
          await raf.close();
        } catch (_) {}
      }
      if (total > 0 && received < total) throw DownloadIncomplete(received, total);
      return meta;
    }
    throw Exception('The server did not accept the download request');
  }

  /// Stop the transfer but keep the partial file so it can continue later.
  void pause(String bookUuid, BookFormat f) {
    final k = _key(bookUuid, f);
    final t = _cancel[k];
    if (t == null) return;
    _pausing.add(k);
    t.cancel('paused');
  }

  /// Abort a running download, or throw away what a paused / failed one left.
  Future<void> cancel(String bookUuid, BookFormat f) async {
    final k = _key(bookUuid, f);
    final t = _cancel[k];
    if (t != null) {
      _pausing.remove(k);
      t.cancel('cancelled');
      return;
    }
    await _discard(bookUuid, f);
  }

  Future<void> _discard(String bookUuid, BookFormat f) async {
    await _cleanup(await zipPathFor(bookUuid, f));
    await db.deleteDownload(bookUuid, f.apiName);
  }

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
