import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';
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

class _ListenPageState extends ConsumerState<ListenPage> {
  String? _error;
  double? _drag;

  @override
  void initState() {
    super.initState();
    ref.read(lastBookProvider).recordOpened(widget.uuid, BookFormat.audiobook);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    final lib = ref.read(libraryProvider);
    final book = lib.byUuid(widget.uuid);
    if (book == null) return;
    try {
      final start = lib.positions[book.uuid]?.locator;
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
    final skipBack = ref.watch(prefsProvider.select((p) => p.skipBackSeconds));
    final skipForward = ref.watch(prefsProvider.select((p) => p.skipForwardSeconds));
    if (book == null) return const Scaffold(body: Center(child: Text('Book not found')));
    final ready = st.hasMedia && st.book?.uuid == book.uuid;
    final total = ready ? ctl.overallDuration : Duration.zero;
    final pos = ready ? ctl.overallPosition : Duration.zero;
    final value = _drag ?? (total.inMilliseconds == 0 ? 0.0 : pos.inMilliseconds / total.inMilliseconds);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => context.pop()),
        title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          FormatSwitchButton(book: book, from: BookFormat.audiobook),
          const SizedBox(width: 8),
        ],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : ListView(padding: const EdgeInsets.all(24), children: [
              Center(child: BookCover(book: book, audio: true, width: MediaQuery.of(context).size.width * .7)),
              const SizedBox(height: 24),
              Text(st.track?.title ?? '', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              Text(book.authorLabel, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Slider(
                value: value.clamp(0.0, 1.0),
                onChanged: ready ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: (v) async {
                  await ctl.seekOverall(Duration(milliseconds: (total.inMilliseconds * v).round()));
                  setState(() => _drag = null);
                },
              ),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(fmtDuration(pos)), Text('-${fmtDuration(total - pos)}')]),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                IconButton(iconSize: 32, icon: const Icon(Icons.skip_previous_rounded), onPressed: ready ? () => ctl.seekToTrack((st.trackIndex - 1).clamp(0, st.tracks.length - 1)) : null),
                SkipButton(forward: false, seconds: skipBack, size: 36, onPressed: ready ? ctl.skipBack : null),
                st.loading
                    ? const SizedBox(width: 64, height: 64, child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
                    : IconButton(iconSize: 64, icon: Icon(st.playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded), onPressed: ready ? ctl.toggle : null),
                SkipButton(forward: true, seconds: skipForward, size: 36, onPressed: ready ? ctl.skipForward : null),
                IconButton(iconSize: 32, icon: const Icon(Icons.skip_next_rounded), onPressed: ready ? () => ctl.seekToTrack((st.trackIndex + 1).clamp(0, st.tracks.length - 1)) : null),
              ]),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                TextButton.icon(icon: const Icon(Icons.speed_rounded), label: Text('${st.speed}x'), onPressed: () => _speedSheet(context)),
                TextButton.icon(
                  icon: const Icon(Icons.bedtime_rounded),
                  label: Text(st.sleepLeft != null ? fmtDuration(st.sleepLeft!) : st.sleepEndOfTrack ? 'End of track' : 'Sleep'),
                  onPressed: () => _sleepSheet(context),
                ),
                TextButton.icon(icon: const Icon(Icons.list_rounded), label: const Text('Tracks'), onPressed: () => _tracksSheet(context)),
              ]),
            ]),
    );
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

  void _tracksSheet(BuildContext context) {
    final st = ref.read(playerProvider);
    final ctl = ref.read(playerProvider.notifier);
    showModalBottomSheet(
      isScrollControlled: true,
      context: context,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        builder: (_, sc) => ListView.builder(
          controller: sc,
          itemCount: st.tracks.length,
          itemBuilder: (_, i) => ListTile(
            selected: i == st.trackIndex,
            title: Text(st.tracks[i].title),
            trailing: Text(fmtDuration(st.tracks[i].duration)),
            onTap: () { ctl.seekToTrack(i); Navigator.pop(context); },
          ),
        ),
      ),
    );
  }
}
