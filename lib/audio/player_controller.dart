import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:path/path.dart' as p;

import '../data/download_service.dart';
import '../data/epub_package.dart';
import '../models/book.dart';
import '../models/locator.dart';
import '../providers/last_opened.dart';
import '../providers/providers.dart';
import '../ui/widgets/book_cover.dart';
import 'audio_handler.dart';

class Track {
  final String href; // root-relative path inside the extracted archive
  final String path; // absolute path on disk
  final String title;
  final Duration duration;
  Track(this.href, this.path, this.title, this.duration);
}

enum ChapterSource { track, ebook, both }

/// A navigable chapter of an audiobook, positioned on the book's overall
/// timeline (all tracks laid end to end).
class Chapter {
  final String title;
  final Duration start;
  final ChapterSource source;
  const Chapter(this.title, this.start, this.source);
}

/// Chapters closer together than this are treated as the same chapter
/// (e.g. a track starting with a few seconds of intro before the ebook's
/// chapter text begins).
const kChapterMergeWindow = Duration(seconds: 15);

/// Merge audiobook-track chapters with chapters derived from the ebook's
/// spine / TOC. Sorted by start; near-duplicates collapse into one entry that
/// keeps the earliest start and prefers the ebook title (track titles are
/// usually just file names).
List<Chapter> mergeChapters(List<Chapter> all) {
  final sorted = [...all]..sort((a, b) => a.start.compareTo(b.start));
  final out = <Chapter>[];
  for (final c in sorted) {
    if (out.isNotEmpty && c.start - out.last.start < kChapterMergeWindow) {
      final last = out.last;
      if (last.source == c.source) {
        // two entries of the same origin are genuinely different chapters
        // unless they are essentially on top of each other
        if (c.start - last.start >= const Duration(seconds: 2)) {
          out.add(c);
        }
        continue;
      }
      final ebook = last.source == ChapterSource.track ? c : last;
      out[out.length - 1] = Chapter(ebook.title, last.start, ChapterSource.both);
      continue;
    }
    out.add(c);
  }
  return out;
}

class PlayerState {
  final Book? book;
  final BookFormat? format;
  final bool playing, loading;
  final Duration position, duration;
  final int trackIndex;
  final List<Track> tracks;
  final List<Chapter> chapters;
  final double speed;
  final MediaClip? clip;
  final Duration? sleepLeft;
  final bool sleepEndOfTrack;

  const PlayerState({
    this.book,
    this.format,
    this.playing = false,
    this.loading = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.trackIndex = 0,
    this.tracks = const [],
    this.chapters = const [],
    this.speed = 1.0,
    this.clip,
    this.sleepLeft,
    this.sleepEndOfTrack = false,
  });

  PlayerState copyWith({
    Book? book, BookFormat? format, bool? playing, bool? loading, Duration? position,
    Duration? duration, int? trackIndex, List<Track>? tracks, List<Chapter>? chapters, double? speed,
    Object? clip = _keep, Object? sleepLeft = _keep, bool? sleepEndOfTrack,
  }) =>
      PlayerState(
        book: book ?? this.book,
        format: format ?? this.format,
        playing: playing ?? this.playing,
        loading: loading ?? this.loading,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        trackIndex: trackIndex ?? this.trackIndex,
        tracks: tracks ?? this.tracks,
        chapters: chapters ?? this.chapters,
        speed: speed ?? this.speed,
        clip: identical(clip, _keep) ? this.clip : clip as MediaClip?,
        sleepLeft: identical(sleepLeft, _keep) ? this.sleepLeft : sleepLeft as Duration?,
        sleepEndOfTrack: sleepEndOfTrack ?? this.sleepEndOfTrack,
      );

  static const _keep = Object();
  bool get hasMedia => book != null && tracks.isNotEmpty;
  Track? get track => tracks.isEmpty ? null : tracks[trackIndex.clamp(0, tracks.length - 1)];
}

class PlayerController extends Notifier<PlayerState> {
  late LoreAudioHandler _handler;

  /// The one shared player; owned by the audio handler (media session).
  AudioPlayer get player => _handler.player;
  final _subs = <StreamSubscription>[];
  Map<String, List<MediaClip>> _clipsByAudio = {};
  List<Duration> _offsets = [];
  Timer? _sleepTimer, _saveTimer;
  DateTime? _pausedAt;
  EpubPackage? _package;

  @override
  PlayerState build() {
    _handler = ref.read(audioHandlerProvider);
    // Headset / Bluetooth / notification buttons go through these, so they get
    // the auto-rewind, the track-boundary handling and the Settings lengths.
    _handler
      ..onPlay = play
      ..onSkipForward = skipForward
      ..onSkipBack = skipBack;
    _subs.add(player.playerStateStream.listen((s) {
      final wasPlaying = state.playing;
      state = state.copyWith(playing: s.playing, loading: s.processingState == ProcessingState.loading || s.processingState == ProcessingState.buffering);
      if (wasPlaying && !s.playing) {
        _pausedAt = DateTime.now();
        _savePosition();
      }
    }));
    _subs.add(player.createPositionStream(minPeriod: const Duration(milliseconds: 100), maxPeriod: const Duration(milliseconds: 200)).listen(_onPosition));
    _subs.add(player.currentIndexStream.listen((i) {
      if (i == null || i >= state.tracks.length) return;
      final changed = i != state.trackIndex;
      state = state.copyWith(trackIndex: i, duration: state.tracks[i].duration);
      if (state.sleepEndOfTrack && state.playing && changed) {
        player.pause();
        state = state.copyWith(sleepEndOfTrack: false);
      }
    }));
    AudioSession.instance.then((s) {
      _subs.add(s.interruptionEventStream.listen((e) {
        if (!e.begin) {
          final prefs = ref.read(prefsProvider);
          if (prefs.rewindEnabled && prefs.rewindAfterInterruption > 0) {
            skip(-prefs.rewindAfterInterruption.toDouble());
          }
        }
      }));
    });
    ref.onDispose(() {
      for (final s in _subs) {
        s.cancel();
      }
      _sleepTimer?.cancel();
      _saveTimer?.cancel();
      _handler
        ..onPlay = null
        ..onSkipForward = null
        ..onSkipBack = null;
    });
    return const PlayerState();
  }

  // ---------------------------------------------------------------- loading
  Future<List<Duration>> _probe(List<String> paths, String cacheKey) async {
    final db = ref.read(dbProvider);
    final cached = await db.getKv(cacheKey);
    if (cached != null) {
      final l = (jsonDecode(cached) as List).cast<num>();
      if (l.length == paths.length) return l.map((e) => Duration(milliseconds: e.toInt())).toList();
    }
    // The app has a single shared AudioPlayer, so probe with it.
    final out = <Duration>[];
    for (var i = 0; i < paths.length; i++) {
      final d = await player.setAudioSource(AudioSource.file(paths[i],
          tag: MediaItem(id: 'probe:$cacheKey:$i', title: 'Loading…')));
      out.add(d ?? Duration.zero);
    }
    await player.stop();
    await db.setKv(cacheKey, jsonEncode(out.map((d) => d.inMilliseconds).toList()));
    return out;
  }

  bool isLoaded(Book b, BookFormat f) => state.book?.uuid == b.uuid && state.format == f && state.hasMedia;

  Future<void> _openChain = Future.value();

  /// Timestamp of the saved position the loaded audiobook is based on.
  int _knownTs = 0;

  /// Move a paused, already loaded audiobook to a newer position that was
  /// synced from another device.
  Future<void> adoptNewer() async {
    final b = state.book;
    if (b == null || state.format != BookFormat.audiobook || player.playing) return;
    final p = ref.read(libraryProvider).positions[b.uuid];
    if (p == null || p.timestamp <= _knownTs) return;
    _knownTs = p.timestamp;
    await seekToLocator(p.locator);
  }

  /// Load an audiobook (format audiobook) or the audio half of a readaloud.
  /// Calls are queued so a startup preload can never interleave with a
  /// screen opening the same single player.
  Future<void> open(Book book, BookFormat format, {BookLocator? start, bool autoplay = false}) {
    final run = _openChain.then((_) => _open(book, format, start: start, autoplay: autoplay));
    _openChain = run.catchError((_) {});
    return run;
  }

  Future<void> _open(Book book, BookFormat format, {BookLocator? start, bool autoplay = false}) async {
    if (isLoaded(book, format)) {
      if (autoplay) player.play();
      return;
    }
    state = PlayerState(book: book, format: format, loading: true, speed: _speedFor(format));
    _knownTs = ref.read(libraryProvider).positions[book.uuid]?.timestamp ?? 0;
    await player.pause();
    final root = await DownloadService.pathFor(book.uuid, format);

    List<String> hrefs;
    _clipsByAudio = {};
    _package = null;
    if (format == BookFormat.readaloud) {
      final pkg = await EpubPackage.load(root);
      _package = pkg;
      hrefs = [];
      for (final c in pkg.clips) {
        if (!hrefs.contains(c.audioHref)) hrefs.add(c.audioHref);
        (_clipsByAudio[c.audioHref] ??= []).add(c);
      }
      for (final l in _clipsByAudio.values) {
        l.sort((a, b) => a.start.compareTo(b.start));
      }
    } else {
      hrefs = listAudioFiles(root);
    }
    if (hrefs.isEmpty) {
      state = const PlayerState();
      throw Exception('No audio files found in download');
    }

    final paths = hrefs.map((h) => p.join(root, h)).toList();
    final durations = await _probe(paths, 'durations:${book.uuid}:${format.apiName}');
    final tracks = [
      for (var i = 0; i < hrefs.length; i++)
        Track(hrefs[i], paths[i], _prettyTitle(hrefs[i], i), durations[i])
    ];
    _offsets = [];
    var acc = Duration.zero;
    for (final t in tracks) {
      _offsets.add(acc);
      acc += t.duration;
    }

    final api = await ref.read(serversProvider.notifier).api(book.serverUuid);
    final server = ref.read(serversProvider).firstWhere((s) => s.uuid == book.serverUuid);
    final cover = coverUrlFor(api, server.baseUrl, book, audio: format == BookFormat.audiobook);

    final sources = [
      for (final t in tracks)
        AudioSource.file(t.path,
            tag: MediaItem(
              id: '${book.uuid}:${t.href}',
              title: t.title,
              album: book.title,
              artist: book.authorLabel,
              artUri: Uri.tryParse(cover),
              artHeaders: api.authHeaders,
              duration: t.duration,
            ))
    ];

    var idx = 0;
    var pos = Duration.zero;
    if (start != null) {
      // Coming from the reader: map the sentence on screen to the audiobook.
      final fromText = format == BookFormat.audiobook && !start.type.startsWith('audio') ? await _locateFromText(book, start, tracks) : null;
      final loc = fromText ?? _locateAudio(start, tracks);
      idx = loc.$1;
      pos = loc.$2;
    }
    state = state.copyWith(
      tracks: tracks,
      chapters: format == BookFormat.audiobook ? _trackChapters(tracks) : const [],
      trackIndex: idx,
      duration: tracks[idx].duration,
      position: pos,
    );
    await player.setAudioSource(ConcatenatingAudioSource(children: sources), initialIndex: idx, initialPosition: pos);
    await player.setSpeed(state.speed);
    state = state.copyWith(loading: false);
    if (format == BookFormat.audiobook) {
      ref.read(lastBookProvider).recordPlayed(book.uuid, format);
      // Upgrade the track-only chapter list with the ebook's chapters in the
      // background; playback never waits for it.
      unawaited(_deriveChapters(book, tracks));
    }
    if (autoplay) player.play();
  }

  // --------------------------------------------------------------- chapters
  List<Chapter> _trackChapters(List<Track> tracks) => [
        for (var i = 0; i < tracks.length; i++) Chapter(tracks[i].title, _offsets[i], ChapterSource.track),
      ];

  /// Where a readaloud sentence falls on the audiobook's overall timeline:
  /// same-named audio file + offset when the readaloud kept the audiobook's
  /// files, otherwise the same fraction of the total audio.
  Duration _overallFor(MediaClip clip, EpubPackage pkg, List<Track> tracks) {
    final key = EpubPackage.audioKey(clip.audioHref);
    final i = tracks.indexWhere((t) => EpubPackage.audioKey(t.href) == key);
    if (i >= 0) return _offsets[i] + Duration(milliseconds: (clip.start * 1000).round());
    final total = tracks.fold<Duration>(Duration.zero, (a, t) => a + t.duration);
    return Duration(milliseconds: (total.inMilliseconds * pkg.audioFraction(clip)).round());
  }

  /// Chapters from the readaloud ebook (TOC entries, plus spine documents the
  /// TOC does not cover when the book has no TOC at all) merged with the
  /// audiobook's own tracks. Needs the readaloud downloaded, otherwise the
  /// track list stays as it is.
  Future<void> _deriveChapters(Book book, List<Track> tracks) async {
    try {
      final dl = ref.read(downloadsProvider)['${book.uuid}|${BookFormat.readaloud.apiName}'];
      if (dl == null || !dl.done) return;
      final pkg = await EpubPackage.load(await DownloadService.pathFor(book.uuid, BookFormat.readaloud));
      if (state.book?.uuid != book.uuid || state.format != BookFormat.audiobook) return;

      final ebook = <Chapter>[];
      final tocPaths = <String>{};
      for (final t in pkg.toc) {
        tocPaths.add(t.path);
        final frag = t.fragment;
        final clip = (frag == null ? null : pkg.clipFor(t.path, frag)) ?? pkg.clipsFor(t.path).firstOrNull;
        if (clip == null) continue; // front/back matter with no narration
        ebook.add(Chapter(t.title.isEmpty ? 'Chapter' : t.title, _overallFor(clip, pkg, tracks), ChapterSource.ebook));
      }
      if (pkg.toc.isEmpty) {
        var n = 0;
        for (final s in pkg.spine) {
          final clip = pkg.clipsFor(s.href).firstOrNull;
          if (clip == null) continue;
          n++;
          ebook.add(Chapter('Section $n', _overallFor(clip, pkg, tracks), ChapterSource.ebook));
        }
      }
      if (ebook.isEmpty) return;
      state = state.copyWith(chapters: mergeChapters([..._trackChapters(tracks), ...ebook]));
    } catch (e) {
      log.w('deriving chapters from the ebook failed: $e');
    }
  }

  /// Index of the chapter containing [pos] (overall time); -1 when there are none.
  int chapterIndexAt(Duration pos) {
    final cs = state.chapters;
    var lo = 0, hi = cs.length - 1, best = cs.isEmpty ? -1 : 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (cs[mid].start <= pos) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return best;
  }

  Chapter? get currentChapter {
    final i = chapterIndexAt(overallPosition);
    return i < 0 ? null : state.chapters[i];
  }

  Future<void> nextChapter() async {
    final cs = state.chapters;
    final i = chapterIndexAt(overallPosition);
    if (i >= 0 && i + 1 < cs.length) await seekOverall(cs[i + 1].start);
  }

  /// Like a CD player: past the first few seconds it restarts the chapter,
  /// otherwise it goes to the previous one.
  Future<void> previousChapter() async {
    final cs = state.chapters;
    final i = chapterIndexAt(overallPosition);
    if (i < 0) return;
    if (i == 0 || overallPosition - cs[i].start > const Duration(seconds: 3)) {
      await seekOverall(cs[i].start);
    } else {
      await seekOverall(cs[i - 1].start);
    }
  }

  // -------------------------------------------------------------- bookmarks
  /// Bookmark the current spot. Stored in the same `bookmark` table the reader
  /// uses, as an audio locator (`t=<seconds>` into the current track).
  Future<void> addBookmark() async {
    final b = state.book;
    if (b == null || state.format != BookFormat.audiobook || state.track == null) return;
    final ch = currentChapter;
    await ref.read(dbProvider).addBookmark(newUuid(), b.uuid, _audioLocator(title: ch?.title ?? state.track!.title));
  }

  /// Overall-timeline position of an audio bookmark; null for ebook bookmarks.
  Duration? overallTimeOf(BookLocator l) {
    final t = l.audioTime;
    if (t == null) return null;
    final i = state.tracks.indexWhere((x) => x.href == l.hrefPath.replaceFirst(RegExp(r'^/'), ''));
    if (i < 0 || i >= _offsets.length) return null;
    return _offsets[i] + Duration(milliseconds: (t * 1000).round());
  }

  /// Jump to a bookmark: audio bookmarks directly, ebook bookmarks through the
  /// readaloud's sentence timings (or the overall % when there is no readaloud).
  Future<void> seekToLocator(BookLocator l) async {
    final b = state.book;
    if (b == null || state.tracks.isEmpty) return;
    final fromText = !l.type.startsWith('audio') ? await _locateFromText(b, l, state.tracks) : null;
    final loc = fromText ?? _locateAudio(l, state.tracks);
    await player.seek(loc.$2, index: loc.$1);
  }

  double _speedFor(BookFormat f) {
    final prefs = ref.read(prefsProvider);
    return f == BookFormat.readaloud ? prefs.readaloudSpeed : prefs.audioSpeed;
  }

  String _prettyTitle(String href, int i) {
    var n = p.basenameWithoutExtension(href).replaceAll(RegExp(r'[_]+'), ' ').trim();
    return n.isEmpty ? 'Track ${i + 1}' : n;
  }

  /// Resolve a stored locator (audio or epub flavoured) to (track index, offset).
  (int, Duration) _locateAudio(BookLocator l, List<Track> tracks) {
    final t = l.audioTime;
    final idx = tracks.indexWhere((x) => x.href == l.hrefPath.replaceFirst(RegExp(r'^/'), ''));
    if (idx >= 0 && t != null) return (idx, Duration(milliseconds: (t * 1000).round()));
    // epub locator -> find the clip for that fragment
    if (_package != null && l.fragments.isNotEmpty) {
      final clip = _package!.clipFor(l.hrefPath, l.fragments.first);
      if (clip != null) {
        final i = tracks.indexWhere((x) => x.href == clip.audioHref);
        if (i >= 0) return (i, Duration(milliseconds: (clip.start * 1000).round()));
      }
    }
    final tp = l.totalProgression;
    return tp == null ? (0, Duration.zero) : _locateFraction(tp, tracks);
  }

  (int, Duration) _locateFraction(double f, List<Track> tracks) {
    final total = tracks.fold<Duration>(Duration.zero, (a, b) => a + b.duration);
    final target = Duration(milliseconds: (total.inMilliseconds * f.clamp(0.0, 1.0)).round());
    for (var i = 0; i < tracks.length; i++) {
      if (_offsets[i] + tracks[i].duration >= target) return (i, target - _offsets[i]);
    }
    return (0, Duration.zero);
  }

  /// A position in the ebook / readaloud text -> the matching spot in the
  /// audiobook, using the readaloud's sentence timings. Null when there is no
  /// readaloud on the device (the caller then falls back to the overall %).
  Future<(int, Duration)?> _locateFromText(Book book, BookLocator l, List<Track> tracks) async {
    try {
      final dl = ref.read(downloadsProvider)['${book.uuid}|${BookFormat.readaloud.apiName}'];
      if (dl == null || !dl.done) return null;
      final pkg = await EpubPackage.load(await DownloadService.pathFor(book.uuid, BookFormat.readaloud));
      final frag = l.fragments.where((f) => !f.startsWith('t=')).firstOrNull;
      final clip = (frag == null ? null : pkg.clipFor(l.hrefPath, frag)) ?? pkg.clipAtProgress(l.hrefPath, l.progression ?? 0);
      if (clip == null) return null;
      final key = EpubPackage.audioKey(clip.audioHref);
      final i = tracks.indexWhere((t) => EpubPackage.audioKey(t.href) == key);
      if (i >= 0) return (i, Duration(milliseconds: (clip.start * 1000).round()));
      return _locateFraction(pkg.audioFraction(clip), tracks);
    } catch (e) {
      log.w('text -> audiobook position failed: $e');
      return null;
    }
  }

  // --------------------------------------------------------------- controls
  Future<void> play() async {
    final prefs = ref.read(prefsProvider);
    if (prefs.rewindEnabled && _pausedAt != null && prefs.rewindAfterBreak > 0) {
      if (DateTime.now().difference(_pausedAt!) > const Duration(minutes: 5)) {
        await skip(-prefs.rewindAfterBreak.toDouble());
      }
    }
    _pausedAt = null;
    player.play();
  }

  Future<void> pause() => player.pause();

  /// Pause only if the player is currently running [uuid]'s readaloud (so a
  /// closing reader can't stop an audiobook that just took over the player).
  void pauseReadaloudOf(String uuid) {
    if (state.book?.uuid == uuid && state.format == BookFormat.readaloud) player.pause();
  }
  Future<void> toggle() => player.playing ? pause() : play();

  Future<void> skip(double seconds) async {
    final target = player.position + Duration(milliseconds: (seconds * 1000).round());
    if (target < Duration.zero) {
      final i = player.currentIndex ?? 0;
      if (i > 0) {
        final prev = state.tracks[i - 1].duration;
        await player.seek(prev + target < Duration.zero ? Duration.zero : prev + target, index: i - 1);
      } else {
        await player.seek(Duration.zero);
      }
    } else if (state.tracks.isNotEmpty && target > state.track!.duration && (player.currentIndex ?? 0) < state.tracks.length - 1) {
      await player.seek(target - state.track!.duration, index: (player.currentIndex ?? 0) + 1);
    } else {
      await player.seek(target);
    }
  }

  /// Skip buttons: the lengths come from Settings > Playback.
  Future<void> skipBack() => skip(-ref.read(prefsProvider).skipBackSeconds.toDouble());
  Future<void> skipForward() => skip(ref.read(prefsProvider).skipForwardSeconds.toDouble());

  Future<void> seekToTrack(int i, [Duration pos = Duration.zero]) => player.seek(pos, index: i);

  Future<void> seekOverall(Duration d) async {
    for (var i = state.tracks.length - 1; i >= 0; i--) {
      if (d >= _offsets[i]) {
        await player.seek(d - _offsets[i], index: i);
        return;
      }
    }
  }

  Future<void> seekToClip(MediaClip c) async {
    final i = state.tracks.indexWhere((t) => t.href == c.audioHref);
    if (i >= 0) await player.seek(Duration(milliseconds: (c.start * 1000).round() + 1), index: i);
  }

  Duration get overallPosition => (_offsets.isEmpty ? Duration.zero : _offsets[state.trackIndex.clamp(0, _offsets.length - 1)]) + player.position;
  Duration get overallDuration => state.tracks.fold(Duration.zero, (a, t) => a + t.duration);

  Future<void> setSpeed(double s) async {
    s = (s.clamp(0.5, 3.0).toDouble() * 100).round() / 100; // 0.01 steps
    await player.setSpeed(s);
    // Time-stretching keeps pitch; pin it explicitly where the platform allows.
    try { await player.setPitch(1.0); } catch (_) {}
    state = state.copyWith(speed: s);
    ref.read(prefsProvider.notifier).update((p) => state.format == BookFormat.readaloud ? p.copyWith(readaloudSpeed: s) : p.copyWith(audioSpeed: s));
  }

  void setSleepTimer(Duration? d, {bool endOfTrack = false}) {
    _sleepTimer?.cancel();
    state = state.copyWith(sleepLeft: d, sleepEndOfTrack: endOfTrack);
    if (d == null) return;
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (state.sleepLeft ?? Duration.zero) - const Duration(seconds: 1);
      if (left <= Duration.zero) {
        t.cancel();
        player.pause();
        state = state.copyWith(sleepLeft: null);
      } else {
        state = state.copyWith(sleepLeft: left);
      }
    });
  }

  Future<void> stop() async {
    await player.stop();
    state = const PlayerState();
  }

  // --------------------------------------------------------------- tracking
  void _onPosition(Duration pos) {
    if (state.tracks.isEmpty) return;
    var next = state.copyWith(position: pos);
    if (state.format == BookFormat.readaloud) {
      final t = state.track;
      final list = t == null ? null : _clipsByAudio[t.href];
      MediaClip? found;
      if (list != null) {
        final s = pos.inMilliseconds / 1000.0;
        var lo = 0, hi = list.length - 1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          if (list[mid].start <= s) {
            found = list[mid];
            lo = mid + 1;
          } else {
            hi = mid - 1;
          }
        }
      }
      if (found != state.clip) next = next.copyWith(clip: found);
    }
    state = next;
    if (state.playing && state.format == BookFormat.audiobook) {
      _saveTimer ??= Timer(const Duration(seconds: 5), () {
        _saveTimer = null;
        _savePosition();
      });
    }
  }

  /// Persist the audiobook position right now (used before switching to the
  /// ebook so the reader opens at the matching place).
  Future<void> savePositionNow() => _savePosition();

  Future<void> _savePosition() async {
    final b = state.book;
    final t = state.track;
    if (b == null || t == null || state.format != BookFormat.audiobook) return;
    _knownTs = DateTime.now().millisecondsSinceEpoch;
    await ref.read(positionServiceProvider).save(b, _audioLocator());
  }

  BookLocator _audioLocator({String? title}) {
    final t = state.track!;
    final total = overallDuration.inMilliseconds;
    return BookLocator.create(
      href: t.href,
      type: 'audio/mpeg',
      title: title ?? t.title,
      fragments: ['t=${player.position.inMilliseconds / 1000.0}'],
      progression: t.duration.inMilliseconds == 0 ? 0 : player.position.inMilliseconds / t.duration.inMilliseconds,
      totalProgression: total == 0 ? 0 : overallPosition.inMilliseconds / total,
    );
  }
}

final playerProvider = NotifierProvider<PlayerController, PlayerState>(PlayerController.new);
