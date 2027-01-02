# Lore

An unofficial Flutter client for [Storyteller](https://storyteller-platform.dev/), for Android.
Read ebooks, listen to audiobooks, or do both with readalouds, where the text is highlighted in time with the narration.
It connects to your own Storyteller server, so your library, statuses and reading positions carry over.

Lore is not affiliated with the Storyteller project.

## Features

* Sign in in the browser or by QR code; more than one server
* Shelves, collections, series, author, narrator and tag pages, and search
* Downloads for offline use, with pause and resume
* Audiobook player with background playback, speed control and sleep timer
* EPUB reader: paginated or scrolling, one or two columns, themes, custom fonts, contents, bookmarks, highlights and footnotes
* Read aloud with synced highlighting; long-press a sentence to start or jump there
* Reading position sync, queued while offline
* Home screen widgets (2×2 and 4×2) with cover, playback controls and a shortcut to the ebook
* Headphone, Bluetooth and lock-screen buttons: next and previous skip forward and back

## Build

You need the Flutter SDK (3.27 or later) and a Storyteller server.

```bash
flutter pub get
flutter run                  # on a connected device
flutter build apk --release
```

Release builds are currently signed with the debug key. Add your own signing config before distributing an APK.

## Not included yet

* iOS
* Android Auto
* Importing local EPUB files

## Licence

[AGPL-3.0-or-later](LICENSE). Credits and other licences are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
