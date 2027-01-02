import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../audio/player_controller.dart';
import '../core/theme.dart';
import '../data/download_service.dart';
import '../data/epub_package.dart';
import '../data/local_server.dart';
import '../models/book.dart';
import '../models/locator.dart';
import '../models/prefs.dart';
import '../providers/providers.dart';
import '../ui/widgets/format_switch.dart';
import '../ui/widgets/mini_player.dart';
import '../ui/widgets/skip_button.dart';
import '../providers/last_opened.dart';
import '../ui/widgets/speed_control.dart';
import 'navigation_sheet.dart';
import 'reader_js.dart';
import 'reading_settings.dart';

Future<String> ensureFontsDir() async {
  final base = await getApplicationSupportDirectory();
  final dir = Directory(p.join(base.path, 'fonts'));
  await dir.create(recursive: true);
  for (final f in bundledFontFiles) {
    final out = File(p.join(dir.path, f.file));
    if (!await out.exists()) {
      final data = await rootBundle.load('assets/fonts/${f.file}');
      await out.writeAsBytes(data.buffer.asUint8List(), flush: true);
    }
  }
  return dir.path;
}

class ReaderPage extends ConsumerStatefulWidget {
  final String uuid;
  final BookFormat format; // ebook | readaloud (= open with read-aloud on)
  final bool autoplay; // start the read-aloud right away
  const ReaderPage({super.key, required this.uuid, required this.format, this.autoplay = false});
  @override
  ConsumerState<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<ReaderPage> with WidgetsBindingObserver {
  Book? _book;
  EpubPackage? _pkg;
  LocalServer? _server;
  InAppWebViewController? _web;
  int _spine = 0;
  bool _showUi = false, _ready = false;
  String? _error;
  double _progression = 0;
  Map<String, dynamic>? _target;
  Map<String, dynamic>? _selection;
  bool _follow = true;
  List<Map<String, Object?>> _highlights = [];
  List<Map<String, Object?>> _bookmarks = [];
  double? _drag;
  int _page = 0, _pages = 1; // pages of the current chapter (paginated mode)

  // Read-aloud is a toggle inside the reader, not a separate mode.
  late bool _ra = widget.format == BookFormat.readaloud;
  BookFormat _pkgFormat = BookFormat.ebook; // which download the text comes from
  String? _fragment; // first visible / active sentence
  Future<void>? _audioOpen;

  /// The loaded EPUB carries sentence timings, so read-aloud can be switched on.
  bool get _hasRaPkg => _pkgFormat == BookFormat.readaloud;

  // `ref` throws "Cannot use ref after the widget was disposed" inside
  // dispose(), so grab what dispose() needs up front.
  late final PlayerController _player;
  late final PositionService _positions;

  /// The first progress report only echoes the restored page; saving it would
  /// stamp an old position as new and overwrite another device's.
  bool _skipSave = true;
  Timer? _styleTimer;

  @override
  void initState() {
    super.initState();
    _player = ref.read(playerProvider.notifier);
    _positions = ref.read(positionServiceProvider);
    ref.read(lastBookProvider).recordOpened(widget.uuid, widget.format);
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    WakelockPlus.enable();
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    WakelockPlus.disable();
    _styleTimer?.cancel();
    _server?.close();
    if (_ra) _player.pauseReadaloudOf(widget.uuid);
    _positions.flush();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // Orientation / size change -> let the JS relayout (it listens to resize).
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _positions.flush();
    if (state == AppLifecycleState.resumed) _pullAndJump();
  }

  Future<void> _pullAndJump() async {
    final book = _book;
    if (book == null || _pkg == null || ref.read(playerProvider).playing) return;
    final remote = await _positions.pull(book);
    if (!mounted || remote == null) return;
    _skipSave = true;
    _goto(remote.locator);
  }

  Future<void> _init() async {
    try {
      final book = ref.read(libraryProvider).byUuid(widget.uuid);
      if (book == null) throw Exception('Book not found');
      // Prefer the readaloud copy whenever it is on the device: it is the same
      // text plus sentence timings, so read-aloud can be toggled without reloading.
      final dl = ref.read(downloadsProvider);
      bool onDevice(BookFormat f) => book.has(f) && (dl['${book.uuid}|${f.apiName}']?.done ?? false);
      _pkgFormat = (widget.format == BookFormat.readaloud || onDevice(BookFormat.readaloud)) ? BookFormat.readaloud : BookFormat.ebook;
      final root = await DownloadService.pathFor(book.uuid, _pkgFormat);
      final pkg = await EpubPackage.load(root);
      if (pkg.spine.isEmpty) throw Exception('This EPUB has no readable content');
      final fonts = await ensureFontsDir();
      final server = await LocalServer.start(root, fonts);
      final db = ref.read(dbProvider);
      _highlights = await db.highlights(book.uuid);
      _bookmarks = await db.bookmarks(book.uuid);

      await _positions.pull(book);
      if (!mounted) return;

      var idx = 0;
      Map<String, dynamic>? target;
      final pos = ref.read(libraryProvider).positions[book.uuid]?.locator;
      BookLocator? audioStart = pos;
      if (pos != null && pos.type.startsWith('audio')) {
        // Came over from the audiobook: find the sentence being narrated.
        final clip = pkg.clipForAudioLocator(pos);
        if (clip != null && pkg.spineIndexOf(clip.textHref) >= 0) {
          idx = pkg.spineIndexOf(clip.textHref);
          target = {'fragment': clip.fragment};
          audioStart = BookLocator.create(href: clip.textHref, type: 'application/xhtml+xml', fragments: [clip.fragment]);
        } else if (pos.totalProgression != null) {
          // No sentence timings: only the overall progress carries across.
          final r = pkg.locateTotal(pos.totalProgression!);
          idx = r.$1;
          target = {'progression': r.$2};
        }
      } else if (pos != null) {
        idx = pkg.spineIndexOf(pos.hrefPath);
        if (idx < 0 && pos.totalProgression != null) {
          final r = pkg.locateTotal(pos.totalProgression!);
          idx = r.$1;
          target = {'progression': r.$2};
        } else {
          if (idx < 0) idx = 0;
          final frag = pos.fragments.where((f) => !f.startsWith('t=')).firstOrNull;
          target = {if (pos.progression != null) 'progression': pos.progression, if (frag != null) 'fragment': frag};
        }
      }
      setState(() {
        _book = book;
        _pkg = pkg;
        _server = server;
        _spine = idx;
        _target = target;
        _progression = (target?['progression'] as num?)?.toDouble() ?? 0;
      });
      if (_ra && _hasRaPkg) {
        // Prepare audio in the background; the reader works without it.
        _startReadaloud(at: audioStart, play: widget.autoplay);
      } else if (_ra) {
        setState(() => _ra = false);
      }
    } catch (e, st) {
      log.e('reader init failed: $e\n$st');
      if (mounted) setState(() => _error = '$e');
    }
  }

  // ------------------------------------------------------------ navigation
  WebUri _urlFor(int i) => WebUri(_server!.url(_pkg!.spine[i].href));

  void _loadChapter(int i, {Map<String, dynamic>? target}) {
    if (i < 0 || i >= _pkg!.spine.length) return;
    setState(() {
      _spine = i;
      _target = target;
      _fragment = null;
      _ready = false;
      _progression = (target?['progression'] as num?)?.toDouble() ?? 0;
    });
    _web?.loadUrl(urlRequest: URLRequest(url: _urlFor(i)));
  }

  void _goto(BookLocator l) {
    _follow = false;
    final i = _pkg!.spineIndexOf(l.hrefPath);
    final frag = l.fragments.where((f) => !f.startsWith('t=')).firstOrNull ?? (l.href.contains('#') ? l.href.split('#').last : null);
    final t = <String, dynamic>{
      if (frag != null) 'fragment': frag,
      if (l.locations['domRange'] != null) 'domRange': l.locations['domRange'],
      if (l.progression != null) 'progression': l.progression,
    };
    if (i < 0) {
      if (l.totalProgression != null) {
        final r = _pkg!.locateTotal(l.totalProgression!);
        _gotoSpine(r.$1, {'progression': r.$2});
      }
      return;
    }
    _gotoSpine(i, t);
  }

  void _gotoSpine(int i, Map<String, dynamic> t) {
    if (i == _spine && _ready) {
      _web?.evaluateJavascript(source: 'ST.goTo(${jsonEncode(t)})');
    } else {
      _loadChapter(i, target: t);
    }
  }

  // ------------------------------------------------------------- web <-> app
  Map<String, dynamic> _initPayload() {
    final prefs = ref.read(prefsProvider);
    final theme = prefs.activeTheme(MediaQuery.platformBrightnessOf(context));
    final href = _pkg!.spine[_spine].href;
    final clip = ref.read(playerProvider).clip;
    final activeFragment = (_ra && clip != null && clip.textHref == href && _follow) ? clip.fragment : null;
    return {
      'css': buildReaderCss(prefs, theme, fontBase: _server!.fontBase),
      'cfg': _cfg(prefs, theme),
      'target': _target,
      'fragments': _hasRaPkg ? _pkg!.clipsFor(href).map((c) => c.fragment).toList() : <String>[],
      'readaloud': _ra,
      'highlights': _chapterHighlights(href),
      'activeFragment': activeFragment,
    };
  }

  /// Layout / behaviour settings the injected script needs (the stylesheet
  /// carries the rest).
  Map<String, dynamic> _cfg(Preferences p, ColorTheme theme) {
    const tints = {
      'yellow': '250,204,21',
      'green': '74,222,128',
      'blue': '96,165,250',
      'rose': '251,113,133',
    };
    final tint = tints[p.rulerColor];
    return {
      'scroll': p.scroll,
      // For the pull-past-the-end gesture in scroll mode.
      'hasNext': _pkg != null && _spine + 1 < _pkg!.spine.length,
      'hasPrev': _spine > 0,
      'nextTitle': _pkg != null && _spine + 1 < _pkg!.spine.length ? _tocTitle(_pkg!.spine[_spine + 1].href) : null,
      'prevTitle': _pkg != null && _spine > 0 ? _tocTitle(_pkg!.spine[_spine - 1].href) : null,
      'columns': p.columns,
      'maxCols': p.maxColumns,
      // The header / footer live in the margins, so keep room for them.
      'mt': (p.showHeader ? math.max(p.marginTop, p.hfFontSize + 12) : p.marginTop).round(),
      'mb': (p.showFooter ? math.max(p.marginBottom, p.hfFontSize + 12) : p.marginBottom).round(),
      'ml': p.marginLeft.round(),
      'mr': p.marginRight.round(),
      'gapPct': p.gapPercent,
      'maxInline': p.maxInlineSize.round(),
      'maxBlock': p.maxBlockSize.round(),
      'fixDark': theme.isDark && !p.overrideColor,
      'bg': theme.background,
      'ignorePub': p.ignorePublisherFonts,
      'dialogue': dialogueActive(p),
      'ruler': {
        'on': p.rulerEnabled,
        'style': p.rulerStyle,
        'lines': p.rulerLines,
        'pos': p.rulerPosition,
        'thick': p.rulerThickness,
        'lineColor': p.rulerLineColor,
        'tint': tint == null ? 'transparent' : 'rgba($tint,${p.rulerOpacity})',
        'dim': 'rgba(0,0,0,${(p.rulerOpacity * 0.6).toStringAsFixed(2)})',
      },
    };
  }

  List<Map<String, dynamic>> _chapterHighlights(String href) => [
        for (final h in _highlights)
          if (BookLocator(jsonDecode(h['locator'] as String)).hrefPath == href && BookLocator(jsonDecode(h['locator'] as String)).locations['domRange'] != null)
            {'id': h['uuid'], 'color': h['color'], 'range': BookLocator(jsonDecode(h['locator'] as String)).locations['domRange']}
      ];

  void _refreshHighlights() {
    final href = _pkg!.spine[_spine].href;
    _web?.evaluateJavascript(source: 'ST.setHighlights(${jsonEncode(_chapterHighlights(href))})');
  }

  int _nativeMinFont = -1;

  Future<void> _applyStyle() async {
    if (_web == null || _pkg == null || !_ready) return;
    final prefs = ref.read(prefsProvider);
    final theme = prefs.activeTheme(MediaQuery.platformBrightnessOf(context));
    // The WebView's own minimum font size (CSS has no such property).
    final minFont = prefs.minFontSize.round();
    if (minFont != _nativeMinFont) {
      _nativeMinFont = minFont;
      await _web!.setSettings(settings: InAppWebViewSettings(minimumFontSize: minFont));
    }
    await _web!.evaluateJavascript(source: 'ST.setStyle(${jsonEncode(buildReaderCss(prefs, theme, fontBase: _server!.fontBase))}, ${jsonEncode(_cfg(prefs, theme))})');
  }

  void _registerHandlers(InAppWebViewController c) {
    c.addJavaScriptHandler(handlerName: 'ready', callback: (_) {
      if (mounted) setState(() => _ready = true);
      // Audio may have been prepared before the page was ready.
      if (_ra) _onClip(ref.read(playerProvider).clip);
    });
    // Handler arguments come from the page: check their shape before use.
    c.addJavaScriptHandler(handlerName: 'progress', callback: (args) {
      final m = _mapArg(args);
      final progression = m?['progression'];
      if (m == null || progression is! num || !progression.isFinite) return;
      final fragment = m['fragment'] is String ? m['fragment'] as String : null;
      final page = m['page'], pages = m['pages'];
      _fragment = fragment;
      _page = page is num && page.isFinite && page > 0 ? page.toInt() : 0;
      _pages = pages is num && pages.isFinite && pages > 1 ? pages.toInt() : 1;
      _onProgress(progression.toDouble().clamp(0.0, 1.0), fragment);
    });
    c.addJavaScriptHandler(handlerName: 'edge', callback: (args) {
      if (args.isEmpty || (args.first != 'next' && args.first != 'prev')) return;
      if (args.first == 'next') {
        if (_spine + 1 < _pkg!.spine.length) {
          _follow = false;
          _loadChapter(_spine + 1, target: {'progression': 0.0});
        }
      } else if (_spine > 0) {
        _follow = false;
        _loadChapter(_spine - 1, target: {'progression': -1.0});
      }
    });
    // Felt resistance: a tick when the pull becomes long enough to commit, a lighter one on letting go early.
    c.addJavaScriptHandler(handlerName: 'haptic', callback: (args) {
      switch (args.isEmpty ? '' : args.first) {
        case 'armed':
          HapticFeedback.mediumImpact();
        case 'disarmed':
          HapticFeedback.selectionClick();
        case 'release':
          HapticFeedback.lightImpact();
      }
    });
    c.addJavaScriptHandler(handlerName: 'toggleUi', callback: (_) {
      if (mounted) setState(() => _showUi = !_showUi);
    });
    c.addJavaScriptHandler(handlerName: 'link', callback: (args) {
      final href = _mapArg(args)?['href'];
      final u = href is String ? Uri.tryParse(href) : null;
      if (u != null) _openLink(u);
    });
    c.addJavaScriptHandler(handlerName: 'selection', callback: (args) {
      if (!mounted) return;
      final m = _mapArg(args);
      final valid = m != null && m['text'] is String && m['domRange'] is Map;
      setState(() => _selection = valid ? m : null);
    });
    c.addJavaScriptHandler(handlerName: 'highlightTap', callback: (args) {
      final id = _mapArg(args)?['id'];
      if (id is String && _highlights.any((h) => h['uuid'] == id)) _editHighlight(id);
    });
    c.addJavaScriptHandler(handlerName: 'footnote', callback: (args) {
      final text = _mapArg(args)?['text'];
      if (text is! String || text.isEmpty || !mounted) return;
      showModalBottomSheet(context: context, builder: (_) => SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Text(text))));
    });
    // Long press on a sentence while reading aloud: move the narration there.
    c.addJavaScriptHandler(handlerName: 'seekFragment', callback: (args) async {
      if (!_ra || _book == null || ref.read(prefsProvider).lockSeek) return;
      final id = _mapArg(args)?['id'];
      if (id is! String) return;
      final clip = _pkg!.clipFor(_pkg!.spine[_spine].href, id);
      if (clip == null) return;
      HapticFeedback.selectionClick();
      _follow = true;
      _fragment = id;
      _web?.evaluateJavascript(source: 'ST.setClip(${jsonEncode(id)}, false)');
      await _startReadaloud(at: _locatorOfClip(clip), play: true);
    });
  }

  Map<String, dynamic>? _mapArg(List<dynamic> args) {
    final a = args.isEmpty ? null : args.first;
    return a is Map && a.keys.every((k) => k is String) ? a.cast<String, dynamic>() : null;
  }

  bool _confirmingLink = false;

  /// A link the person tapped: a chapter of this book, or (after asking) an
  /// outside address. Anything else is ignored.
  Future<void> _openLink(Uri u) async {
    final path = _server!.relativePath(u);
    if (path != null) {
      final i = _pkg!.spineIndexOf(path);
      if (i >= 0) {
        _follow = false;
        _gotoSpine(i, {if (u.fragment.isNotEmpty) 'fragment': u.fragment, if (u.fragment.isEmpty) 'progression': 0.0});
      }
      return;
    }
    if (!const {'http', 'https', 'mailto'}.contains(u.scheme) || u.host == '127.0.0.1') return;
    if (!mounted || _confirmingLink) return;
    _confirmingLink = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Open this link?'),
        content: SingleChildScrollView(child: Text(u.toString())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open')),
        ],
      ),
    );
    _confirmingLink = false;
    if (ok != true) return;
    try {
      await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (e) {
      log.w('could not open link: $e');
    }
  }

  String? _tocTitle(String href) {
    String? best;
    for (final t in _pkg!.toc) {
      if (t.path == href) best ??= t.title;
    }
    return best;
  }

  void _onProgress(double progression, String? fragment) {
    final pkg = _pkg, book = _book;
    if (pkg == null || book == null) return;
    _progression = progression;
    final item = pkg.spine[_spine];
    final loc = BookLocator.create(
      href: item.href,
      type: 'application/xhtml+xml',
      title: _tocTitle(item.href),
      progression: progression,
      totalProgression: pkg.totalProgression(_spine, progression),
      fragments: fragment == null ? null : [fragment],
    );
    if (_skipSave) {
      _skipSave = false;
    } else {
      ref.read(positionServiceProvider).save(book, loc);
    }
    if (mounted && _drag == null) setState(() {});
  }

  // -------------------------------------------------------------- read aloud
  void _onClip(MediaClip? clip) {
    final pkg = _pkg;
    if (clip == null || pkg == null || !_ra || _web == null) return;
    final st = ref.read(playerProvider);
    if (st.book?.uuid != widget.uuid || st.format != BookFormat.readaloud) return;
    final idx = pkg.spineIndexOf(clip.textHref);
    if (idx < 0) return;
    if (idx != _spine) {
      if (_follow) _loadChapter(idx, target: {'fragment': clip.fragment});
      return;
    }
    if (!_ready) return;
    _web!.evaluateJavascript(source: 'window.ST&&ST.setClip(${jsonEncode(clip.fragment)}, $_follow)');
  }

  BookLocator _locatorOfClip(MediaClip c) =>
      BookLocator.create(href: c.textHref, type: 'application/xhtml+xml', fragments: [c.fragment]);

  /// Locator of the sentence at the top of the page (or null if unknown).
  BookLocator? _visibleLocator() {
    final f = _fragment;
    if (f == null || _pkg == null) return null;
    return BookLocator.create(href: _pkg!.spine[_spine].href, type: 'application/xhtml+xml', fragments: [f]);
  }

  /// Load the readaloud audio (if needed), put it on [at] (default: what is on
  /// the page) and optionally play.
  Future<void> _startReadaloud({BookLocator? at, bool play = true}) async {
    final book = _book;
    if (book == null || _pkg == null) return;
    final ctl = ref.read(playerProvider.notifier);
    try {
      final start = at ?? _visibleLocator() ?? ref.read(libraryProvider).positions[book.uuid]?.locator;
      final wasLoaded = ctl.isLoaded(book, BookFormat.readaloud);
      await (_audioOpen ??= ctl.open(book, BookFormat.readaloud, start: start).whenComplete(() => _audioOpen = null));
      if (!mounted || !_ra) return;
      if (wasLoaded && start != null) {
        // Already loaded from earlier: move it to where the reader is now.
        final frag = start.fragments.where((f) => !f.startsWith('t=')).firstOrNull;
        final clip = frag == null ? null : _pkg!.clipFor(start.hrefPath, frag);
        if (clip != null) await ctl.seekToClip(clip);
      }
      _follow = true;
      final clip = ref.read(playerProvider).clip;
      if (clip != null) _onClip(clip);
      if (play) await ctl.play();
    } catch (e) {
      log.e('readaloud audio failed: $e');
    }
  }

  /// Top-bar read-aloud button.
  Future<void> _toggleReadaloud() async {
    final book = _book!;
    if (_ra) {
      setState(() => _ra = false);
      _web?.evaluateJavascript(source: 'ST.setReadaloud(false)');
      await _player.pause();
      return;
    }
    final info = ref.read(downloadsProvider)['${book.uuid}|${BookFormat.readaloud.apiName}'];
    if (info == null || !info.done) {
      if (info == null || !info.active) ref.read(downloadsProvider.notifier).start(book, BookFormat.readaloud);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('The readaloud isn\u2019t on this device yet \u2013 downloading it now.')));
      return;
    }
    if (!_hasRaPkg) {
      // Opened on the plain ebook before the readaloud arrived: reopen on it.
      context.pushReplacement(routeFor(book, BookFormat.readaloud, play: true));
      return;
    }
    setState(() => _ra = true);
    _web?.evaluateJavascript(source: 'ST.setReadaloud(true)');
    await _startReadaloud(play: true);
  }

  /// Selection bar (ebook mode): turn read-aloud on at the selected sentence.
  Future<void> _readFromSelection() async {
    final sel = _selection;
    final book = _book;
    if (sel == null || book == null) return;
    final frag = sel['fragment'] as String?;
    _web?.evaluateJavascript(source: 'ST.clearSelection()');
    setState(() => _selection = null);
    final done = ref.read(downloadsProvider)['${book.uuid}|${BookFormat.readaloud.apiName}']?.done ?? false;
    // No sentence timings loaded yet: same as the top-bar button (download, or reopen).
    if (!done || !_hasRaPkg) return _toggleReadaloud();
    final clip = frag == null ? null : _pkg!.clipFor(_pkg!.spine[_spine].href, frag);
    if (clip == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('There is no narration for this sentence.')));
      return;
    }
    setState(() => _ra = true);
    _follow = true;
    _fragment = frag;
    _web?.evaluateJavascript(source: 'ST.setReadaloud(true); ST.setClip(${jsonEncode(frag)}, false)');
    await _startReadaloud(at: _locatorOfClip(clip), play: true);
  }

  Future<void> _togglePlay() async {
    final ctl = ref.read(playerProvider.notifier);
    final st = ref.read(playerProvider);
    if (!ctl.isLoaded(_book!, BookFormat.readaloud)) {
      final pos = ref.read(libraryProvider).positions[_book!.uuid]?.locator;
      await ctl.open(_book!, BookFormat.readaloud, start: pos);
    }
    if (st.playing) {
      await ctl.pause();
    } else {
      _follow = true;
      final clip = ref.read(playerProvider).clip;
      if (clip != null) _onClip(clip);
      await ctl.play();
    }
  }

  // ------------------------------------------------------------- annotations
  Future<void> _highlightSelection(String color) async {
    final sel = _selection;
    if (sel == null || _book == null) return;
    final item = _pkg!.spine[_spine];
    final loc = BookLocator.create(
      href: item.href,
      type: 'application/xhtml+xml',
      title: _tocTitle(item.href),
      progression: _progression,
      totalProgression: _pkg!.totalProgression(_spine, _progression),
      domRange: (sel['domRange'] as Map).cast<String, dynamic>(),
      text: {'highlight': sel['text']},
    );
    await ref.read(dbProvider).addHighlight(newUuid(), _book!.uuid, color, loc);
    _highlights = await ref.read(dbProvider).highlights(_book!.uuid);
    _web?.evaluateJavascript(source: 'ST.clearSelection()');
    setState(() => _selection = null);
    _refreshHighlights();
  }

  Future<void> _editHighlight(String id) async {
    if (!mounted) return;
    final db = ref.read(dbProvider);
    await showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Wrap(children: [
          ListTile(title: const Text('Highlight color'), subtitle: Wrap(spacing: 10, children: [
            for (final e in highlightColors.entries)
              GestureDetector(
                onTap: () async {
                  await db.updateHighlightColor(id, e.key);
                  Navigator.pop(context);
                },
                child: CircleAvatar(radius: 14, backgroundColor: e.value),
              ),
          ])),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded),
            title: const Text('Remove highlight'),
            onTap: () async {
              await db.deleteHighlight(id);
              Navigator.pop(context);
            },
          ),
        ]),
      ),
    );
    _highlights = await db.highlights(_book!.uuid);
    _refreshHighlights();
  }

  Future<void> _addBookmark() async {
    final item = _pkg!.spine[_spine];
    final loc = BookLocator.create(
      href: item.href,
      type: 'application/xhtml+xml',
      title: _tocTitle(item.href),
      progression: _progression,
      totalProgression: _pkg!.totalProgression(_spine, _progression),
    );
    await ref.read(dbProvider).addBookmark(newUuid(), _book!.uuid, loc);
    _bookmarks = await ref.read(dbProvider).bookmarks(_book!.uuid);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bookmark added'), duration: Duration(seconds: 1)));
  }

  // ------------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(prefsProvider);
    final theme = prefs.activeTheme(MediaQuery.platformBrightnessOf(context));
    final bg = parseHex(theme.background, fallback: Colors.white);
    final fg = parseHex(theme.foreground);

    // React to preference changes and read-aloud clip changes.
    ref.listen<Preferences>(prefsProvider, (a, b) {
      _styleTimer?.cancel();
      _styleTimer = Timer(const Duration(milliseconds: 120), _applyStyle);
    });
    ref.listen<MediaClip?>(playerProvider.select((s) => s.clip), (a, b) => _onClip(b));

    if (_error != null) {
      return Scaffold(appBar: AppBar(), body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!))));
    }
    if (_pkg == null || _server == null) {
      return Scaffold(backgroundColor: bg, body: Center(child: CircularProgressIndicator(color: fg)));
    }

    final total = _pkg!.totalProgression(_spine, _progression);
    final player = ref.watch(playerProvider);

    // The page margin may sit inside the camera cutout inset, so the two are
    // not added together. Scroll mode and the header / footer need the full inset.
    final view = MediaQuery.viewPaddingOf(context);
    double inset(double cutout, double margin, bool full) => full ? cutout : math.max(0.0, cutout - margin);

    return Scaffold(
        backgroundColor: bg,
        body: Stack(children: [
          if (prefs.bgImage.isNotEmpty) _backgroundImage(prefs),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                view.left,
                inset(view.top, prefs.marginTop, prefs.scroll || prefs.showHeader),
                view.right,
                inset(view.bottom, prefs.marginBottom, prefs.scroll || prefs.showFooter),
              ),
              child: InAppWebView(
                initialUrlRequest: URLRequest(url: _urlFor(_spine)),
                initialUserScripts: UnmodifiableListView([
                  UserScript(source: readerScript, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END),
                ]),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  transparentBackground: true,
                  supportZoom: false,
                  useWideViewPort: false,
                  verticalScrollBarEnabled: false,
                  horizontalScrollBarEnabled: false,
                  allowsInlineMediaPlayback: true,
                  isInspectable: kDebugMode,
                  // Our own rubber-band replaces the stock edge glow.
                  overScrollMode: OverScrollMode.NEVER,
                  useShouldOverrideUrlLoading: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                  allowFileAccess: false,
                  allowContentAccess: false,
                  geolocationEnabled: false,
                  javaScriptCanOpenWindowsAutomatically: false,
                  minimumFontSize: prefs.minFontSize.round(),
                ),
                onWebViewCreated: (c) {
                  _web = c;
                  _registerHandlers(c);
                },
                // The page never navigates by itself (meta refresh, SVG links,
                // redirects): chapters are loaded by the app.
                shouldOverrideUrlLoading: (c, action) async {
                  final u = Uri.tryParse('${action.request.url}');
                  if (u == null || !action.isForMainFrame) return NavigationActionPolicy.CANCEL;
                  if (action.hasGesture == true) {
                    _openLink(u);
                  } else if (defaultTargetPlatform != TargetPlatform.android && _server!.relativePath(u) != null) {
                    return NavigationActionPolicy.ALLOW; // iOS also asks about the app's own loads
                  }
                  return NavigationActionPolicy.CANCEL;
                },
                onLoadStop: (c, url) async {
                  if (url == null || _server!.relativePath(Uri.parse('$url')) == null) return;
                  await c.evaluateJavascript(source: 'ST.init(${jsonEncode(_initPayload())})');
                },
                onReceivedError: (c, req, err) => log.e('webview error ${req.url}: ${err.description}'),
              ),
            ),
          ),
          if (prefs.showHeader || prefs.showFooter) _headerFooter(prefs, fg, total),
          if (!_ready) Positioned.fill(child: IgnorePointer(child: Container(color: bg, child: Center(child: CircularProgressIndicator(color: fg))))),
          if (_showUi) _topBar(context, fg, bg),
          if (_showUi) _bottomBar(context, fg, bg, total, player),
          // Reading along: only a small pause button, so the text stays visible.
          if (!_showUi && _ra && player.playing && _selection == null)
            Positioned(
              right: view.right + 8,
              bottom: view.bottom + 8,
              child: IconButton(
                tooltip: 'Pause',
                icon: Icon(Icons.pause_rounded, color: fg),
                style: IconButton.styleFrom(backgroundColor: bg.withValues(alpha: .85), side: BorderSide(color: fg.withValues(alpha: .2))),
                onPressed: _togglePlay,
              ),
            ),
          if (_selection != null) _selectionBar(context),
        ]),
    );
  }

  Widget _backgroundImage(Preferences p) {
    final fit = switch (p.bgSize) { 'contain' => BoxFit.contain, 'repeat' => BoxFit.none, _ => BoxFit.cover };
    return Positioned.fill(
      child: IgnorePointer(
        child: Opacity(
          opacity: p.bgOpacity.clamp(0.0, 1.0),
          child: Image.file(
            File(p.bgImage),
            fit: fit,
            alignment: Alignment.topLeft,
            repeat: p.bgSize == 'repeat' ? ImageRepeat.repeat : ImageRepeat.noRepeat,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  /// Chapter title above and progress below the text, in the page margins.
  /// Drawn by the app, so it never moves the text or affects pagination.
  Widget _headerFooter(Preferences p, Color fg, double total) {
    final color = p.hfColor.isNotEmpty ? parseHex(p.hfColor, fallback: fg) : fg.withValues(alpha: .6);
    final style = TextStyle(color: color, fontSize: p.hfFontSize);
    final title = _pkg == null ? '' : (_tocTitle(_pkg!.spine[_spine].href) ?? '');
    var progress = '${(total * 100).round()}%';
    if (!p.scroll) {
      if (p.progressStyle == 'fraction') progress = '${_page + 1} / $_pages';
      if (p.showRemainingPages) progress += '  ·  ${(_pages - _page - 1).clamp(0, _pages)} left';
    }
    return Positioned.fill(
      child: IgnorePointer(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (p.showHeader) Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: style) else const SizedBox.shrink(),
                if (p.showFooter) Text(progress, maxLines: 1, style: style) else const SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context, Color fg, Color bg) {
    final chapter = _tocTitle(_pkg!.spine[_spine].href);
    return Positioned(
      top: 0, left: 0, right: 0,
      child: Material(
        color: bg.withValues(alpha: .97),
        elevation: 2,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(children: [
              IconButton(icon: Icon(Icons.arrow_back_rounded, color: fg), tooltip: 'Back', onPressed: () => context.pop()),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(_book!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                  if (chapter != null)
                    Text(chapter, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg.withValues(alpha: .65), fontSize: 12)),
                ]),
              ),
              if (_book!.hasReadaloud)
                IconButton(
                  icon: Icon(Icons.record_voice_over_rounded, color: fg),
                  tooltip: _ra ? 'Turn off read aloud' : 'Read aloud',
                  isSelected: _ra,
                  style: IconButton.styleFrom(backgroundColor: _ra ? fg.withValues(alpha: .12) : null),
                  onPressed: _toggleReadaloud,
                ),
              FormatSwitchButton(book: _book!, from: BookFormat.ebook, color: fg),
            ]),
          ),
        ),
      ),
    );
  }

  /// One labelled button in the bottom bar.
  Widget _action(IconData icon, String label, Color fg, VoidCallback onTap) => Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Ink(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: fg),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 11)),
            ]),
          ),
        ),
      );

  Widget _bottomBar(BuildContext context, Color fg, Color bg, double total, PlayerState player) {
    final ctl = ref.read(playerProvider.notifier);
    final prefs = ref.watch(prefsProvider);
    final mine = player.book?.uuid == widget.uuid && player.format == BookFormat.readaloud;
    var where = '${((_drag ?? total) * 100).round()}%';
    if (!prefs.scroll && _drag == null) where += '  ·  page ${_page + 1} of $_pages in chapter';
    return Positioned(
      bottom: 0, left: 0, right: 0,
      child: Material(
        color: bg.withValues(alpha: .97),
        elevation: 8,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(where, style: TextStyle(color: fg.withValues(alpha: .75), fontSize: 12)),
              Slider(
                value: (_drag ?? total).clamp(0.0, 1.0),
                activeColor: fg,
                inactiveColor: fg.withValues(alpha: .2),
                onChanged: prefs.lockSeek ? null : (v) => setState(() => _drag = v),
                onChangeEnd: (v) {
                  final r = _pkg!.locateTotal(v);
                  _drag = null;
                  _follow = false;
                  _gotoSpine(r.$1, {'progression': r.$2});
                },
              ),
              if (_ra)
                Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  if (mine)
                    TextButton(
                      onPressed: () => showModalBottomSheet(context: context, builder: (_) => const SpeedSheet()),
                      child: Text('${player.speed.toStringAsFixed(2)}\u00d7', style: TextStyle(color: fg)),
                    ),
                  SkipButton(forward: false, seconds: prefs.skipBackSeconds, color: fg, onPressed: mine ? ctl.skipBack : null),
                  IconButton(
                    iconSize: 44,
                    icon: Icon(mine && player.playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded, color: fg),
                    onPressed: _togglePlay,
                  ),
                  SkipButton(forward: true, seconds: prefs.skipForwardSeconds, color: fg, onPressed: mine ? ctl.skipForward : null),
                  if (mine)
                    PopupMenuButton<int>(
                      icon: Icon(Icons.bedtime_rounded, color: fg),
                      tooltip: player.sleepLeft != null ? fmtDuration(player.sleepLeft!) : 'Sleep timer',
                      onSelected: (m) => ctl.setSleepTimer(m == 0 ? null : Duration(minutes: m)),
                      itemBuilder: (_) => [const PopupMenuItem(value: 0, child: Text('Off')), for (final m in [5, 10, 15, 30, 45, 60]) PopupMenuItem(value: m, child: Text('$m min'))],
                    ),
                ]),
              Row(children: [
                _action(Icons.format_list_bulleted_rounded, 'Contents', fg, _openNavigation),
                _action(Icons.bookmark_add_rounded, 'Bookmark', fg, _addBookmark),
                _action(Icons.settings_rounded, 'Display', fg, _openSettings),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _selectionBar(BuildContext context) {
    return Positioned(
      left: 16, right: 16, bottom: 24,
      child: SafeArea(
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(28),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              for (final e in highlightColors.entries)
                GestureDetector(onTap: () => _highlightSelection(e.key), child: CircleAvatar(radius: 14, backgroundColor: e.value)),
              if (_book!.hasReadaloud)
                IconButton(
                  icon: const Icon(Icons.record_voice_over_rounded),
                  tooltip: 'Read aloud from here',
                  onPressed: _readFromSelection,
                ),
              IconButton(
                icon: const Icon(Icons.copy_rounded),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _selection!['text'] as String));
                  _web?.evaluateJavascript(source: 'ST.clearSelection()');
                  setState(() => _selection = null);
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }

  void _openSettings() {
    showDialog<void>(context: context, barrierColor: Colors.black26, builder: (_) => ReadingSettingsSheet(hasReadaloud: _hasRaPkg));
  }

  /// Index of the TOC entry being read. Several entries can share one file, so
  /// the page is asked which of their anchors it has passed.
  Future<int> _currentTocIndex() async {
    final toc = _pkg!.toc;
    var best = -1, bestSpine = -1;
    final here = <int>[];
    for (var i = 0; i < toc.length; i++) {
      final s = _pkg!.spineIndexOf(toc[i].path);
      if (s < 0 || s > _spine) continue;
      if (s == _spine) here.add(i);
      if (s > bestSpine) {
        best = i;
        bestSpine = s;
      } else if (s == bestSpine && s < _spine) {
        best = i;
      }
    }
    if (here.length < 2) return best;
    final ids = [for (final i in here) toc[i].fragment ?? ''];
    final n = await _web?.evaluateJavascript(source: 'ST.lastAnchor(${jsonEncode(ids)})');
    final k = n is num ? n.toInt() : 0;
    return here[k.clamp(0, here.length - 1)];
  }

  Future<void> _openNavigation() async {
    final current = await _currentTocIndex();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => NavigationSheet(
        bookUuid: _book!.uuid,
        toc: _pkg!.toc,
        current: current,
        onGoToHref: (href) {
          final path = href.split('#').first;
          final i = _pkg!.spineIndexOf(path);
          if (i < 0) return;
          _follow = false;
          _gotoSpine(i, {if (href.contains('#')) 'fragment': href.split('#').last else 'progression': 0.0});
        },
        onGoToLocator: _goto,
      ),
    ).then((_) async {
      _bookmarks = await ref.read(dbProvider).bookmarks(_book!.uuid);
      _highlights = await ref.read(dbProvider).highlights(_book!.uuid);
      _refreshHighlights();
    });
  }
}

