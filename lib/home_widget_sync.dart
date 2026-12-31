import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'audio/player_controller.dart';
import 'models/book.dart';
import 'providers/last_opened.dart';
import 'providers/providers.dart';
import 'ui/widgets/book_cover.dart' show coverUrlFor;

const _providers = ['com.example.lore.LoreWidgetSmall', 'com.example.lore.LoreWidgetWide'];

/// Keeps the Android home screen widgets showing the latest audiobook.
void startHomeWidgetSync(ProviderContainer c) {
  if (!Platform.isAndroid) return;
  Timer? timer;
  String? shown;

  Future<void> sync() async {
    try {
      final last = await c.read(lastBookProvider).played();
      final lib = c.read(libraryProvider);
      final book = last == null ? null : lib.byUuid(last.uuid);
      if (book == null) return;
      final pct = lib.positions[book.uuid]?.locator.totalProgression;
      final player = c.read(playerProvider);
      final data = <String, String>{
        'lore_uuid': book.uuid,
        'lore_title': book.title,
        'lore_author': book.authorLabel,
        'lore_progress': pct == null ? '' : '${(pct * 100).round()}%',
        'lore_playing': '${player.playing && player.book?.uuid == book.uuid && player.format == BookFormat.audiobook}',
        'lore_has_text': '${book.hasEbook || book.hasReadaloud}',
        'lore_cover': await _cover(c, book) ?? '',
      };
      final signature = data.values.join('|');
      if (signature == shown) return;
      for (final e in data.entries) {
        await HomeWidget.saveWidgetData<String>(e.key, e.value);
      }
      for (final name in _providers) {
        await HomeWidget.updateWidget(qualifiedAndroidName: name);
      }
      shown = signature;
    } catch (e) {
      log.w('home widget update failed: $e');
    }
  }

  // Throttled, not debounced: playback saves positions continuously.
  void schedule() {
    if (timer?.isActive ?? false) return;
    timer = Timer(const Duration(seconds: 2), sync);
  }

  c.read(lastBookProvider).onOpened = schedule;
  c.listen(libraryProvider, (_, __) => schedule(), fireImmediately: true);
  // The play / pause icon has to follow the player straight away.
  c.listen(playerProvider.select((s) => s.playing), (_, __) => sync());
}

/// Widgets can't load authenticated URLs, so keep a local copy of the cover.
Future<String?> _cover(ProviderContainer c, Book book) async {
  try {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'widget_cover_audio_${book.uuid}.jpg'));
    if (await file.exists()) return file.path;
    final api = await c.read(serversProvider.notifier).api(book.serverUuid);
    final r = await api.dio.get<List<int>>(
      coverUrlFor(api, api.baseUrl, book, audio: true),
      options: Options(responseType: ResponseType.bytes),
    );
    await file.writeAsBytes(r.data!, flush: true);
    return file.path;
  } catch (_) {
    return null;
  }
}
