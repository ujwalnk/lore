import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import 'audio/audio_handler.dart';
import 'data/db.dart';
import 'core/theme.dart';
import 'providers/providers.dart';
import 'router.dart';
import 'startup.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Anything that escapes a try/catch ends up in Settings > Logs (release too).
  FlutterError.onError = (d) {
    log.e('Flutter error: ${d.exceptionAsString()}', error: d.exception, stackTrace: d.stack);
    if (kDebugMode) FlutterError.presentError(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    log.e('Uncaught error: $e', error: e, stackTrace: st);
    return true;
  };

  final db = await AppDb.open();
  final prefs = await db.loadPrefs();
  // The media session / notification. Headset and Bluetooth next / previous
  // are skip forward / back (see LoreAudioHandler); the lengths come live from
  // Settings once PlayerController is up, the prefs values only cover a
  // headless start.
  final audioHandler = await AudioService.init(
    builder: () => LoreAudioHandler(
      AudioPlayer(),
      fallbackForward: prefs.skipForwardSeconds,
      fallbackBack: prefs.skipBackSeconds,
    ),
    config: AudioServiceConfig(
      androidNotificationChannelId: 'app.storyteller.audio',
      androidNotificationChannelName: 'Storyteller playback',
      // res/drawable/ic_stat_lore.xml (kept from shrinking by res/raw/keep.xml).
      androidNotificationIcon: 'drawable/ic_stat_lore',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );
  final container = ProviderContainer(overrides: [
    dbProvider.overrideWithValue(db),
    audioHandlerProvider.overrideWithValue(audioHandler),
    initialPrefsProvider.overrideWithValue(prefs),
  ]);
  runApp(UncontrolledProviderScope(container: container, child: const StorytellerApp()));
  unawaited(runStartupTasks(container));
}

class StorytellerApp extends ConsumerWidget {
  const StorytellerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(prefsProvider);
    // Touch the providers that kick off background loading.
    ref.watch(serversProvider);
    ref.watch(downloadsProvider);
    final mode = switch (prefs.darkMode) {
      'on' => ThemeMode.dark,
      'off' => ThemeMode.light,
      _ => ThemeMode.system, // auto: follow the system
    };
    // App colours depend only on: light/dark/auto + dynamic colour on/off.
    // They never depend on the reader theme.
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        final s = buildSchemes(
          lightDynamic: lightDynamic,
          darkDynamic: darkDynamic,
          useDynamic: prefs.dynamicColor,
        );
        return MaterialApp.router(
          title: 'Storyteller',
          debugShowCheckedModeBanner: false,
          theme: buildTheme(s.light),
          darkTheme: buildTheme(s.dark),
          themeMode: mode,
          routerConfig: router,
        );
      },
    );
  }
}
