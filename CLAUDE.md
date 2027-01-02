<!-- sync-timestamp: 1798876139 (2027-01-02T07:48:59Z) -->
# Lore (Storyteller Flutter client): repo context

Flutter rewrite of the Storyteller mobile app (original: React Native / Expo, `applications/mobile`).
Talks to the existing Storyteller server at `/api/v2`, so libraries, statuses and reading positions carry over.
Handles ebooks, audiobooks and "readalouds" (EPUB with SMIL media overlays: synced text and audio).

- Package name `lore`, Android id `com.example.lore` (placeholder, not yet customised). Version 0.0.1.
- SDK: Dart >=3.6, Flutter >=3.27. State: Riverpod 2 `Notifier`s. Routing: go_router. HTTP: dio. Storage: sqflite + flutter_secure_storage.
- Status: builds as an Android release APK. Licence AGPL-3.0-or-later (reader CSS follows Readest); see `THIRD_PARTY_NOTICES.md`.
- Only `android/` is present in this snapshot (no `ios/`). Tests: `test/security_test.dart` (`flutter test`) covers the untrusted-input boundaries.

## Commands

```bash
flutter pub get
flutter analyze          # lints: flutter_lints; prefer_const_constructors and avoid_print are off
flutter run
```

Android manifest already has INTERNET, WAKE_LOCK, FOREGROUND_SERVICE(_MEDIA_PLAYBACK), CAMERA, POST_NOTIFICATIONS, the audio_service service/receiver, and the `storyteller://` callback activity for web auth. iOS needs deployment target 13.0+.

## Layout (`lib/`, ~6.4k lines)

| Path | Role |
|---|---|
| `main.dart` | Init order: error hooks, `AppDb.open()`, load prefs, `AudioService.init` (creates `LoreAudioHandler` + the one `AudioPlayer`), `ProviderScope` overrides (`dbProvider`, `audioHandlerProvider`, `initialPrefsProvider`). `StorytellerApp` applies Material 3 + `dynamic_color`; theme mode from prefs. |
| `router.dart` | Global `router` (go_router). Routes: `/`, `/search`, `/settings`, `/log`, `/custom-theme`, `/custom-fonts`, `/server?uuid=`, `/book/:uuid`, `/listen/:uuid`, `/read/:uuid?format=readaloud\|ebook`, `/shelf/:type`, `/{collection,series,author,narrator,tag}/:uuid`. Unknown routes fall back to Home. |
| `core/` | `constants.dart` (`kAppScheme='storyteller'`, `kApiPrefix='/api/v2'`, `kFontRoute='/__st/fonts/'`), `theme.dart` (`buildSchemes`, `buildTheme`), `safe_path.dart` (id and package-path checks), `transport.dart` (which addresses may receive a token). |
| `data/secure_http.dart` | `secureDio()`: every server request goes through it. Applies `core/transport.dart` to each redirect hop. Do not create a bare `Dio()`. |
| `data/api_client.dart` | `ApiClient(baseUrl, token)`: books, statuses, positions, image/cover/download URLs, `validate()`. Static auth helpers: `exchangeAppToken`, `exchangeDeviceCode` (polls, honours `slow_down`), `currentUsername`. |
| `data/db.dart` | `AppDb` (sqflite, schema version 1, no migrations yet). Tables: `server`, `book` (raw server JSON), `status`, `download`, `position`, `bookmark`, `highlight`, `kv` (prefs JSON under key `prefs`). |
| `data/download_service.dart` | Resumable zip download (HTTP `Range`), then extraction in `Isolate.run`; pause/cancel/retry. |
| `data/epub_package.dart` | Parses an extracted EPUB: spine, TOC (EPUB3 nav, NCX fallback), SMIL media-overlay clips; natural-sorted audio file list for audiobooks. |
| `data/local_server.dart` | Loopback `HttpServer` (random port) serving the extracted EPUB and fonts to the reader WebView under a random per-reader path token; contains every path to its root and sends a CSP that blocks book scripts. |
| `models/` | `book.dart` (Book, `BookFormat {readaloud, ebook, audiobook}`), `locator.dart` (Readium-compatible `BookLocator`, keeps raw JSON), `prefs.dart` (`Preferences`, `ColorTheme`; ~600 lines). |
| `providers/providers.dart` | Global `log` (500-line in-memory buffer shown in Settings > Logs), `prefsProvider`, `serversProvider`, `libraryProvider`, `statusesProvider`, `positionServiceProvider`, `downloadsProvider`, shelf selectors. |
| `audio/audio_handler.dart` | `LoreAudioHandler` (audio_service `BaseAudioHandler`): Android media session + notification, owns the single `AudioPlayer`. `audioHandlerProvider` is overridden in `main()`. |
| `audio/player_controller.dart` | `PlayerController` (`playerProvider`) around that player, shared by audiobook and readaloud; registers `onPlay` / `onSkipForward` / `onSkipBack` hooks on the handler. |
| `startup.dart`, `providers/last_opened.dart` | Run once from `main()` (no widget needed): "Open last book" setting (pushes the last book's screen, format chosen by `resolveLastFormat`) and a paused preload of the last audiobook so the headphone play button works. `lastOpened` / `lastPlayed` live in the `kv` table. |
| `reader/` | `reader_page.dart` (flutter_inappwebview host), `reader_js.dart` (injected JS/CSS, fonts), `reading_settings.dart`, `navigation_sheet.dart` (TOC / bookmarks / highlights). |
| `ui/screens`, `ui/widgets` | Home, Book, Listen, Server (login), list/search, Settings pages; shelf, cover, mini-player, speed control, format switch. |

## Key architecture and behaviour

- **Auth**: browser login via `flutter_web_auth_2` (`storyteller://` callback) or QR device-code login (`mobile_scanner`). Tokens live in secure storage under `server.<uuid>.token`; server rows in SQLite. Multiple servers supported; `ServersNotifier.api(serverUuid)` builds an authenticated client.
- **Library**: `LibraryNotifier.reload()` reads cached books from SQLite; `refresh()` re-fetches from servers and replaces per-server rows. Offline-first.
- **Positions**: saved locally with a `synced` flag, pushed to the server by `PositionService` (offline queue, `flush()`). Only `progression` / `totalProgression` / fragments are synced, not Readium's exact `position` numbers.
- **Position pull**: `PositionService.pull` fetches the server position when the reader / listen screen opens or resumes; the newer timestamp wins. The reader does not save its first (restore) progress report.
- **Seek lock and times**: `lockSeek` disables slider and long-press seeking; `timeAtSpeed` divides audiobook times by the speed.
- **Downloads**: state `NONE | DOWNLOADING | PAUSED | EXTRACTING | DOWNLOADED | ERROR`. Partial zip is kept on drop/pause and continued via `Range`; an HTTP error discards it; extraction or disk errors restart. Progress falls back to bytes received when the server gives no size.
- **Reader**: EPUB extracted to disk, served by `LocalServer`, rendered in an InAppWebView with injected JS. Paginated or scroll, 1/2 columns, themes (Day/Sepia/Night/custom), fonts (default EB Garamond; OpenDyslexic, system, custom). Chapter title and progress are drawn by Flutter in the margins so they never affect pagination. Readaloud highlights follow SMIL clips; audio is prepared in the background and the reader works without it.
- **Audio**: one shared `AudioPlayer` (owned by `LoreAudioHandler`) for audiobook and readaloud. Switching audiobook to ebook saves the audio position first so the reader opens at the matching place; coming from audiobook carries only overall progress.
- **Skip buttons / headphones / notification**: skip lengths are `skipBackSeconds` / `skipForwardSeconds` prefs (`PlayerController.skipBack/skipForward`, `SkipButton`). `LoreAudioHandler` maps headset / Bluetooth / lock-screen *next* and *previous* (and the dedicated fast-forward / rewind keys) to those same skips through the controller hooks, live (no restart). `just_audio_background` was dropped because it hard-wires next/previous to "next/previous file". The notification is media-style (rewind, play/pause, forward) with its own small icon `res/drawable/ic_stat_lore.xml`; `res/raw/keep.xml` stops R8's resource shrinker stripping it (audio_service looks icons up by name; the default `mipmap/ic_launcher` is not even referenced by this app, it uses `launcher_icon`). Android 13+ needs the `POST_NOTIFICATIONS` runtime permission, requested in `startup.dart` via `permission_handler`. A media-button play with nothing loaded is a no-op, which is why the last audiobook is preloaded at start.
- **Theming**: app chrome is Material 3 (dynamic colour on Android 12+, brand seed otherwise) and is independent of reader themes.

## Gotchas and conventions

- Books and servers are untrusted. Build file paths from book content only with `resolvePackagePath` / `containedFile`, and from server ids only after `isSafeId` (`Book.fromJson` enforces it).
- Publisher scripts never run (CSP). Reader behaviour belongs in `readerScript`, which the WebView injects and the CSP does not affect. The WebView never navigates on its own.
- HTTPS is required except for private-network hosts, which ask for confirmation at sign-in. `usesCleartextTraffic` stays on for those and for the loopback reader.
- Paginated reader: a chapter's scroll range ends at the last text column, so `pages()` in `reader_js.dart` pads it to whole pages with an invisible `<st-tail>` element. Call `pages()` before `scrollTo` on a page that may be the last, and do not go back to `round(scrollWidth / W)` (cuts off or skips the last page).
- Closures passed to `Isolate.run` must capture only simple values (Strings). Capturing `this`, DB handles or Riverpod closures fails with "object is unsendable". The extraction function is top-level for this reason. Keep it that way.
- `extractFileToDisk` picks its decoder from the file extension, so the partial/downloaded file must end in `.zip`.
- The logger uses `ProductionFilter` deliberately; the default filter silences release builds and left the in-app log empty. Errors escaping try/catch are routed to the log via `FlutterError.onError` and `PlatformDispatcher.onError`.
- Write downloads through an awaited `RandomAccessFile`, not an `IOSink` (which buffers in memory on large audiobooks). Always close the file so its length is exact for the next `Range` request.
- DB schema is version 1 with only `onCreate`. Any schema change needs an `onUpgrade` and a version bump.
- `AppDb.setDownload` preserves existing `path`/`extra` when they are not passed.
- Preferences persist as one JSON blob in `kv`; `PrefsNotifier.update` writes on every change.
- Unknown locator fields must round-trip untouched to the server (`BookLocator` keeps the raw map).
- Release builds are currently signed with debug keys (TODO in `android/app/build.gradle.kts`).

## Not ported / known gaps

Android Auto / CarPlay, hinge/foldable support, EAS build config, importing local EPUB files, exact Readium `position` numbering.

## Assets

`assets/fonts/`: EB Garamond, Cormorant Garamond (OFL), Literata, OpenDyslexic, Young Serif (all OFL, notices in `OFL.txt`; do not bundle proprietary fonts). `assets/images/` (icon, logo), `assets/app_icon.png` (for `flutter_launcher_icons`). Note: the `pubspec.yaml` asset list covers only `assets/images/` plus the declared font families.
## Quick open and home screen widgets (Android)

- Reader selection bar (long press with read-aloud off): highlight colours, "read aloud from here" (books with a readaloud; uses the `fragment` sent with the JS `selection` call; deliberate, so not blocked by `lockSeek`), copy.
- Long press / double tap on a `BookTile` opens ebook or audiobook (`longPressOpens` pref; `ui/widgets/open_book.dart`).
- Widgets (2x2, 2x4, no seek bar): `lib/home_widget_sync.dart` pushes data via `home_widget`; native side is `LoreWidgets.kt` + `res/*/lore_widget_*`.
- Widget look: translucent tinted "glass" (`lore_widget_bg`; launchers allow no real blur), minimal. The cover bitmap is cropped in Kotlin to its slot, so keep the size maths in `cover()` in step with the layouts.
- Widget taps are `lorewidget://` URIs handled in `startup.dart`; Flutter deep linking is disabled in the manifest.
- Widgets show the latest audiobook (`lastPlayed`). Rewind / play / forward send media-button broadcasts to audio_service; `LoreAudioHandler.markReady` holds cold-start presses until preload finishes.
