import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';
import 'package:permission_handler/permission_handler.dart';

import 'audio/player_controller.dart';
import 'home_widget_sync.dart';
import 'models/book.dart';
import 'providers/last_opened.dart';
import 'providers/providers.dart';
import 'router.dart';
import 'ui/widgets/format_switch.dart' show routeFor;

bool _ran = false;

/// Polls [test] until it returns non-null or [timeout] passes.
Future<T?> _waitFor<T>(T? Function() test, {Duration timeout = const Duration(seconds: 5)}) async {
  final end = DateTime.now().add(timeout);
  while (true) {
    final v = test();
    if (v != null) return v;
    if (DateTime.now().isAfter(end)) return null;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Android 13+ keeps every notification, the media one included, switched off
/// until the app asks. Asks once the UI is showing (a headless start for a
/// headphone button has no activity to show the dialog on, so it is skipped).
/// No-op on older Android.
Future<void> _askNotificationPermission() async {
  if (!Platform.isAndroid) return;
  try {
    final visible = await _waitFor(
        () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ? true : null,
        timeout: const Duration(seconds: 15));
    if (visible == null) return;
    final status = await Permission.notification.status;
    if (status.isDenied) {
      final r = await Permission.notification.request();
      log.i('Notification permission: $r');
    } else if (status.isPermanentlyDenied) {
      log.w('Notifications are blocked for Lore, so the media notification cannot show. Enable them in Android settings.');
    }
  } catch (e) {
    log.w('notification permission check failed: $e');
  }
}

/// Runs once per process, straight from main() (no widget needed, so it also
/// works when Android starts the app headless for a headphone button):
///  1. Ask for the notification permission (Android 13+), once the UI shows.
///  2. "Open last book" setting: push the last book's screen.
///  3. Load the last audiobook into the player, paused, so the headphone /
///     Bluetooth play button has something to play.
Future<void> runStartupTasks(ProviderContainer c) async {
  if (_ran) return;
  _ran = true;
  unawaited(_askNotificationPermission());
  try {
    final prefs = c.read(prefsProvider);
    final store = c.read(lastBookProvider);
    await c.read(libraryProvider.notifier).reload();
    final lib = c.read(libraryProvider);
    final done = <String>{
      for (final r in await c.read(dbProvider).downloads())
        if (r['status'] == 'DOWNLOADED') '${r['bookUuid']}|${r['format']}'
    };

    startHomeWidgetSync(c);
    final tapped = await _listenToWidget(c);

    BookFormat? launched;
    // A widget tap wins over "Open last book".
    final opened = prefs.openLastBook && tapped == null ? await store.opened() : null;
    final openedBook = opened == null ? null : lib.byUuid(opened.uuid);
    if (opened != null && openedBook != null) {
      launched = resolveLastFormat(
        book: openedBook,
        lastFormat: opened.format,
        mode: prefs.openLastBookMode,
        onDevice: (f) => done.contains('${openedBook.uuid}|${f.apiName}'),
      );
      if (launched != null) unawaited(_openScreen(c, openedBook, launched));
    }

    if (tapped != null) launched = await _openFromWidget(c, tapped);

    // The audiobook screen loads the player itself; otherwise get it ready.
    if (launched != BookFormat.audiobook) await _preloadAudio(c, store, done);
  } catch (e, st) {
    log.w('startup tasks failed: $e', stackTrace: st);
  }
}

/// Handles taps while the app is running; returns the tap that launched it, if any.
Future<Uri?> _listenToWidget(ProviderContainer c) async {
  if (!Platform.isAndroid) return null;
  try {
    HomeWidget.widgetClicked.listen((uri) {
      if (uri != null) unawaited(_openFromWidget(c, uri));
    });
    return await HomeWidget.initiallyLaunchedFromHomeWidget();
  } catch (e) {
    log.w('widget launch check failed: $e');
    return null;
  }
}

/// lorewidget://continue|read|book?uuid=...
Future<BookFormat?> _openFromWidget(ProviderContainer c, Uri uri) async {
  final uuid = uri.queryParameters['uuid'];
  final book = uuid == null ? null : c.read(libraryProvider).byUuid(uuid);
  if (book == null) return null;
  final done = <BookFormat>{
    for (final r in await c.read(dbProvider).downloads())
      if (r['status'] == 'DOWNLOADED' && r['bookUuid'] == book.uuid)
        ...BookFormat.values.where((f) => f.apiName == r['format'])
  };
  final last = await c.read(lastBookProvider).opened();
  final lastFormat = last?.uuid == book.uuid ? last!.format : BookFormat.ebook;

  BookFormat? format;
  var play = false;
  if (uri.host == 'continue') {
    format = resolveLastFormat(book: book, lastFormat: lastFormat, mode: kLastModeLast, onDevice: done.contains);
    // Last read silently: stay silent even if only the readaloud copy is on the device.
    if (lastFormat == BookFormat.ebook && format == BookFormat.readaloud) format = BookFormat.ebook;
    play = format == BookFormat.audiobook || format == BookFormat.readaloud;
  } else if (uri.host == 'read') {
    if (done.contains(BookFormat.ebook) || done.contains(BookFormat.readaloud)) format = BookFormat.ebook;
  }

  // Start from the library so the same reader is never stacked twice.
  router.go('/');
  await Future<void>.delayed(const Duration(milliseconds: 400));
  if (format == null) {
    router.push('/book/${book.uuid}'); // not downloaded: offer it there
    return null;
  }
  // "Read" may resolve to the readaloud copy, so wait for whichever is on the device.
  final needed = done.contains(format) ? format : BookFormat.readaloud;
  await _openScreen(c, book, needed, route: routeFor(book, format, play: play));
  return format;
}

Future<void> _openScreen(ProviderContainer c, Book book, BookFormat f, {String? route}) async {
  // The reader and player read the downloads state when they open.
  await _waitFor(() => c.read(downloadsProvider)['${book.uuid}|${f.apiName}']?.done == true ? true : null);
  // Only navigate once the UI is actually showing (not for a headless start).
  final visible = await _waitFor(
      () => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ? true : null,
      timeout: const Duration(seconds: 15));
  if (visible == null) return;
  log.i('Opening last book "${book.title}" as ${f.apiName}');
  router.push(route ?? routeFor(book, f));
}

Future<void> _preloadAudio(ProviderContainer c, LastBookStore store, Set<String> done) async {
  final played = await store.played();
  if (played == null) return;
  final book = c.read(libraryProvider).byUuid(played.uuid);
  if (book == null || !book.hasAudiobook || !done.contains('${book.uuid}|${BookFormat.audiobook.apiName}')) return;
  // open() needs the server list (cover headers); it loads asynchronously.
  final ready = await _waitFor(() => c.read(serversProvider).any((s) => s.uuid == book.serverUuid) ? true : null);
  if (ready == null) return;
  final ctl = c.read(playerProvider.notifier);
  if (c.read(playerProvider).book != null) return; // a screen got there first
  final start = c.read(libraryProvider).positions[book.uuid]?.locator;
  log.i('Preloading "${book.title}" for the headphone play button');
  await ctl.open(book, BookFormat.audiobook, start: start, autoplay: false);
}
