import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'data/db.dart';
import 'core/theme.dart';
import 'providers/providers.dart';
import 'router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
    androidNotificationChannelId: 'app.storyteller.audio',
    androidNotificationChannelName: 'Storyteller playback',
    androidNotificationOngoing: true,
  );
  final db = await AppDb.open();
  final prefs = await db.loadPrefs();
  runApp(ProviderScope(
    overrides: [
      dbProvider.overrideWithValue(db),
      initialPrefsProvider.overrideWithValue(prefs),
    ],
    child: const StorytellerApp(),
  ));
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
      _ => ThemeMode.system,
    };
    return MaterialApp.router(
      title: 'Storyteller',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      routerConfig: router,
    );
  }
}
