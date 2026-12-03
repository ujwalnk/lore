# Storyteller – Flutter port

A Flutter rewrite of the Storyteller mobile app (`applications/mobile`, React Native / Expo).
It talks to the same Storyteller server (`/api/v2`), so your existing library, reading
positions and statuses carry over.

## What is ported

| Original (RN / Expo)                         | Flutter                                              |
|----------------------------------------------|------------------------------------------------------|
| expo-router                                  | `go_router`                                          |
| Redux Toolkit + RTK Query + sagas            | `flutter_riverpod` (Notifiers) + `dio`               |
| Kysely + op-sqlite                           | `sqflite` (`lib/data/db.dart`)                       |
| expo-secure-store                            | `flutter_secure_storage`                             |
| expo-auth-session / web browser login        | `flutter_web_auth_2` (`storyteller://` callback)     |
| expo-camera QR device login                  | `mobile_scanner`                                     |
| react-native-track-player / Readium audio    | `just_audio` + `just_audio_background`               |
| Readium navigator (EPUB, media overlays)     | `flutter_inappwebview` + local loopback server + SMIL parser (`archive`, `xml`) |
| expo-file-system downloads                   | `dio` download + `archive` extraction                |
| expo-keep-awake                              | `wakelock_plus`                                      |
| expo-image                                   | `cached_network_image` (authenticated)               |
| Bookerly / OpenDyslexic / YoungSerif fonts   | bundled in `assets/fonts` (+ Inter for UI, Literata for reading, both OFL) |

Features: server login (browser or QR), library with shelves (on this device, currently reading,
next up, start reading, recently added, collections), series/author/narrator/tag pages, search,
book details with status change, per-format download (readaloud / ebook / audiobook),
audiobook player (background playback, speed, sleep timer, tracks, auto-rewind),
EPUB reader (paginated or scroll, 1/2 columns, themes incl. custom, fonts incl. custom,
TOC, bookmarks, highlights, footnotes), **readaloud** (SMIL-synced highlight, tap-to-seek,
chapter following), reading-position sync with the server (offline queue), logs.

## Not ported (needs native work)

* Android Auto / CarPlay, home-screen mini-player widget, hinge/foldable support, EAS build config.
* Importing local EPUB files.
* Readium's exact `position` numbering (we sync `progression` / `totalProgression` / fragments).

## Setup

```bash
cd storyteller_flutter
flutter create --platforms=android,ios --org app.storyteller .   # generates android/ and ios/
python3 tool/configure_platforms.py                              # patches manifests / Info.plist
flutter pub get
flutter run
```

Notes
* `just_audio_background` allows a single `AudioPlayer`; the app shares one for audiobook and readaloud.
* The default reader font is **Literata** (bundled); Bookerly and OpenDyslexic are still selectable.
* App chrome uses Material 3 with dynamic colour (wallpaper palette on Android 12+, brand seed otherwise);
  light / dark / auto is in Settings. Reader themes (Day / Sepia / Night / custom) apply only inside the reader.
* iOS: after `flutter create`, set a deployment target of 13.0+ in `ios/Podfile`.
* The source has not been compiled in the authoring environment (no Flutter SDK available);
  run `flutter analyze` first and expect small API drift fixes depending on your Flutter / package versions.
