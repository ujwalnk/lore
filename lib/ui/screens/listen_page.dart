import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/audio_navigation_sheet.dart';
import '../widgets/book_cover.dart';
import '../widgets/format_switch.dart';
import '../widgets/speed_control.dart';
import '../widgets/mini_player.dart';
import '../widgets/skip_button.dart';
import '../../providers/last_opened.dart';

class ListenPage extends ConsumerStatefulWidget {
  final String uuid;
  final bool autoplay;
  const ListenPage({super.key, required this.uuid, this.autoplay = false});
  @override
  ConsumerState<ListenPage> createState() => _ListenPageState();
}

class _ListenPageState extends ConsumerState<ListenPage> with WidgetsBindingObserver {
  String? _error;
  double? _drag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.read(lastBookProvider).recordOpened(widget.uuid, BookFormat.audiobook);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
    if (state == AppLifecycleState.paused) ref.read(positionServiceProvider).flush();
  }

  Future<void> _sync() async {
    final book = ref.read(libraryProvider).byUuid(widget.uuid);
    if (book == null) return;
    await ref.read(positionServiceProvider).pull(book);
    if (!mounted) return;
    final ctl = ref.read(playerProvider.notifier);
    if (ctl.isLoaded(book, BookFormat.audiobook)) await ctl.adoptNewer();
  }

  Future<void> _open() async {
    final book = ref.read(libraryProvider).byUuid(widget.uuid);
    if (book == null) return;
    try {
      await ref.read(positionServiceProvider).pull(book);
      if (!mounted) return;
      final ctl = ref.read(playerProvider.notifier);
      if (ctl.isLoaded(book, BookFormat.audiobook)) await ctl.adoptNewer();
      final start = ref.read(libraryProvider).positions[book.uuid]?.locator;
      await ref.read(playerProvider.notifier).open(book, BookFormat.audiobook, start: start, autoplay: widget.autoplay);
    } catch (e) {
      setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final book = ref.watch(libraryProvider).byUuid(widget.uuid);
    final st = ref.watch(playerProvider);
    final ctl = ref.read(playerProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final skipBack = ref.watch(prefsProvider.select((p) => p.skipBackSeconds));
    final skipForward = ref.watch(prefsProvider.select((p) => p.skipForwardSeconds));
    if (book == null) return const Scaffold(body: Center(child: Text('Book not found')));
    final ready = st.hasMedia && st.book?.uuid == book.uuid;
    final total = ready ? ctl.overallDuration : Duration.zero;
    final pos = ready ? ctl.overallPosition : Duration.zero;
    final value = (_drag ?? (total.inMilliseconds == 0 ? 0.0 : pos.inMilliseconds / total.inMilliseconds)).clamp(0.0, 1.0);
    final shownPos = _drag == null ? pos : Duration(milliseconds: (total.inMilliseconds * _drag!).round());
    final chapter = ctl.currentChapter?.title ?? st.track?.title ?? '';
    final width = MediaQuery.of(context).size.width;
    final coverWidth = (width * .66).clamp(180.0, 340.0);
    final lockSeek = ref.watch(prefsProvider.select((p) => p.lockSeek));
    final atSpeed = ref.watch(prefsProvider.select((p) => p.timeAtSpeed));
    String time(Duration d) => fmtDuration(atSpeed ? d * (1 / st.speed) : d);
    final sleepActive = st.sleepLeft != null || st.sleepEndOfTrack;

    return Scaffold(
      body: DecoratedBox(
        // Soft wash of the theme's own (dynamic) colour behind the card, like the reference.
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.alphaBlend(scheme.primary.withValues(alpha: .16), scheme.surface),
              Color.alphaBlend(scheme.tertiary.withValues(alpha: .10), scheme.surface),
            ],
          ),
        ),
        child: SafeArea(
          child: _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(children: [
                    // ---- top bar: back on the left, format switch on the right
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(children: [
                        IconButton(
                          tooltip: 'Back',
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: () => context.pop(),
                        ),
                        const Spacer(),
                        FormatSwitchButton(book: book, from: BookFormat.audiobook),
                      ]),
                    ),
                    // ---- cover + titles
                    Expanded(
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Flexible(
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: [
                                  BoxShadow(color: scheme.shadow.withValues(alpha: .22), blurRadius: 32, offset: const Offset(0, 14)),
                                ],
                              ),
                              child: BookCover(book: book, audio: true, width: coverWidth, radius: BorderRadius.circular(20)),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          book.title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          book.authorLabel,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        if (chapter.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            chapter,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.primary),
                          ),
                        ],
                      ]),
                    ),
                    // ---- seek bar: elapsed left, total (tap for remaining) right
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        trackShape: const RoundedRectSliderTrackShape(),
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6, elevation: 0, pressedElevation: 0),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                        activeTrackColor: scheme.primary,
                        inactiveTrackColor: scheme.primary.withValues(alpha: .14),
                        thumbColor: scheme.primary,
                      ),
                      child: Slider(
                        value: value,
                        onChanged: ready && !lockSeek ? (v) => setState(() => _drag = v) : null,
                        onChangeEnd: (v) async {
                          await ctl.seekOverall(Duration(milliseconds: (total.inMilliseconds * v).round()));
                          if (mounted) setState(() => _drag = null);
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        for (final t in [time(shownPos), '-${time(total - shownPos)}', time(total)])
                          Text(t, style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    // ---- transport: chapter back, rewind, PLAY, forward, chapter next
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      IconButton(iconSize: 30, tooltip: 'Previous chapter', icon: const Icon(Icons.skip_previous_rounded), onPressed: ready ? ctl.previousChapter : null),
                      SkipButton(forward: false, seconds: skipBack, size: 34, onPressed: ready ? ctl.skipBack : null),
                      SizedBox(
                        width: 76,
                        height: 76,
                        child: st.loading
                            ? const Padding(padding: EdgeInsets.all(22), child: CircularProgressIndicator())
                            : IconButton.filled(
                                iconSize: 40,
                                tooltip: st.playing ? 'Pause' : 'Play',
                                icon: Icon(st.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                                onPressed: ready ? ctl.toggle : null,
                              ),
                      ),
                      SkipButton(forward: true, seconds: skipForward, size: 34, onPressed: ready ? ctl.skipForward : null),
                      IconButton(iconSize: 30, tooltip: 'Next chapter', icon: const Icon(Icons.skip_next_rounded), onPressed: ready ? ctl.nextChapter : null),
                    ]),
                    const SizedBox(height: 16),
                    // ---- bottom row: speed (left) ... bookmark (right)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(children: [
                        TextButton(
                          onPressed: () => _speedSheet(context),
                          style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
                          child: Text('${_fmtSpeed(st.speed)}x', style: theme.textTheme.titleSmall),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: st.sleepLeft != null ? 'Sleep in ${fmtDuration(st.sleepLeft!)}' : st.sleepEndOfTrack ? 'Sleep at end of track' : 'Sleep timer',
                          icon: Icon(sleepActive ? Icons.bedtime_rounded : Icons.bedtime_outlined),
                          color: sleepActive ? scheme.primary : scheme.onSurfaceVariant,
                          onPressed: () => _sleepSheet(context),
                        ),
                        IconButton(
                          tooltip: 'Chapters & bookmarks',
                          icon: const Icon(Icons.list_rounded),
                          color: scheme.onSurfaceVariant,
                          onPressed: ready ? () => _navSheet(context, book) : null,
                        ),
                        IconButton(
                          tooltip: 'Add bookmark',
                          icon: const Icon(Icons.bookmark_rounded),
                          color: scheme.primary,
                          onPressed: ready ? () => _addBookmark(context) : null,
                        ),
                      ]),
                    ),
                  ]),
                ),
        ),
      ),
    );
  }

  /// 1.5 -> "1.5", 1.0 -> "1", 1.25 -> "1.25".
  String _fmtSpeed(double v) {
    final t = v.toStringAsFixed(2);
    return t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  void _speedSheet(BuildContext context) {
    showModalBottomSheet(context: context, builder: (_) => const SpeedSheet());
  }

  void _sleepSheet(BuildContext context) {
    final ctl = ref.read(playerProvider.notifier);
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Wrap(children: [
          ListTile(title: const Text('Off'), onTap: () { ctl.setSleepTimer(null); Navigator.pop(context); }),
          for (final m in [5, 10, 15, 30, 45, 60])
            ListTile(title: Text('$m minutes'), onTap: () { ctl.setSleepTimer(Duration(minutes: m)); Navigator.pop(context); }),
          ListTile(title: const Text('End of track'), onTap: () { ctl.setSleepTimer(null, endOfTrack: true); Navigator.pop(context); }),
        ]),
      ),
    );
  }

  Future<void> _addBookmark(BuildContext context) async {
    await ref.read(playerProvider.notifier).addBookmark();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bookmark added'), duration: Duration(seconds: 1)));
    }
  }

  void _navSheet(BuildContext context, Book book) {
    showModalBottomSheet(isScrollControlled: true, context: context, builder: (_) => AudioNavigationSheet(book: book));
  }
}
