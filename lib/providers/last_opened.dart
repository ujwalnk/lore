import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/db.dart';
import '../models/book.dart';
import 'providers.dart';

const kLastModeEbook = 'ebook';
const kLastModeAudiobook = 'audiobook';
const kLastModeLast = 'last';

class LastBook {
  final String uuid;
  final BookFormat format;
  const LastBook(this.uuid, this.format);
}

/// Remembers two things in the `kv` table:
///  * `lastOpened`: the book + format whose reader / player screen was opened last
///    (drives "Open last book on start");
///  * `lastPlayed`: the last audiobook loaded into the player
///    (drives resuming from the headphone play button).
class LastBookStore {
  final AppDb _db;
  LastBookStore(this._db);

  /// Set by the home screen widget sync, to redraw when another book is opened.
  void Function()? onOpened;

  Future<void> recordOpened(String uuid, BookFormat f) async {
    await _write('lastOpened', uuid, f);
    onOpened?.call();
  }
  Future<LastBook?> opened() => _read('lastOpened');
  Future<void> recordPlayed(String uuid, BookFormat f) async {
    await _write('lastPlayed', uuid, f);
    onOpened?.call();
  }
  Future<LastBook?> played() => _read('lastPlayed');

  Future<void> _write(String key, String uuid, BookFormat f) =>
      _db.setKv(key, jsonEncode({'uuid': uuid, 'format': f.apiName}));

  Future<LastBook?> _read(String key) async {
    try {
      final s = await _db.getKv(key);
      if (s == null) return null;
      final m = (jsonDecode(s) as Map).cast<String, dynamic>();
      final f = BookFormat.values.where((e) => e.apiName == m['format']).firstOrNull;
      final uuid = m['uuid'] as String?;
      return (f == null || uuid == null) ? null : LastBook(uuid, f);
    } catch (_) {
      return null;
    }
  }
}

final lastBookProvider = Provider((ref) => LastBookStore(ref.read(dbProvider)));

/// Which format "Open last book" should use. [mode] is one of the kLastMode*
/// values. The preferred formats come first; if none of them is on the device
/// it falls back to the last opened format, then to anything downloaded.
BookFormat? resolveLastFormat({
  required Book book,
  required BookFormat lastFormat,
  required String mode,
  required bool Function(BookFormat) onDevice,
}) {
  final preferred = switch (mode) {
    kLastModeAudiobook => [BookFormat.audiobook],
    kLastModeEbook => [
        if (lastFormat != BookFormat.audiobook) lastFormat,
        BookFormat.ebook,
        BookFormat.readaloud,
      ],
    _ => [lastFormat],
  };
  final order = [...preferred, lastFormat, BookFormat.readaloud, BookFormat.ebook, BookFormat.audiobook];
  for (final f in order) {
    if (book.has(f) && onDevice(f)) return f;
  }
  return null;
}
