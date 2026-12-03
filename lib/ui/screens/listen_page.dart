import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';
import '../widgets/book_cover.dart';
import '../widgets/mini_player.dart';

class ListenPage extends ConsumerStatefulWidget {
  final String uuid;
  const ListenPage({super.key, required this.uuid});
  @override
  ConsumerState<ListenPage> createState() => _ListenPageState();
}

class _ListenPageState extends ConsumerState<ListenPage> {
  String? _error;
  double? _drag;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  Future<void> _open() async {
    final lib = ref.read(libraryProvider);
    final book = lib.byUuid(widget.uuid);
    if (book == null) return;
    try {
      final start = lib.positions[book.uuid]?.locator;
      await ref.read(playerProvider.notifier).open(book, BookFormat.audiobook, start: start);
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
    if (book == null) return const Scaffold(body: Center(child: Text('Book not found')));
    final ready = st.hasMedia && st.book?.uuid == book.uuid;
    final total = ready ? ctl.overallDuration : Duration.zero;
    final pos = ready ? ctl.overallPosition : Duration.zero;
    final value = _drag ?? (total.inMilliseconds == 0 ? 0.0 : pos.inMilliseconds / total.inMilliseconds);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.keyboard_arrow_down), onPressed: () => context.pop()),
        title: Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis),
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
                IconButton(iconSize: 32, icon: const Icon(Icons.skip_previous), onPressed: ready ? () => ctl.seekToTrack((st.trackIndex - 1).clamp(0, st.tracks.length - 1)) : null),
                IconButton(iconSize: 36, icon: const Icon(Icons.replay_10), onPressed: ready ? () => ctl.skip(-15) : null),
                st.loading
                    ? const SizedBox(width: 64, height: 64, child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
                    : IconButton(iconSize: 64, icon: Icon(st.playing ? Icons.pause_circle_filled : Icons.play_circle_filled), onPressed: ready ? ctl.toggle : null),
                IconButton(iconSize: 36, icon: const Icon(Icons.forward_10), onPressed: ready ? () => ctl.skip(15) : null),
                IconButton(iconSize: 32, icon: const Icon(Icons.skip_next), onPressed: ready ? () => ctl.seekToTrack((st.trackIndex + 1).clamp(0, st.tracks.length - 1)) : null),
              ]),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                TextButton.icon(icon: const Icon(Icons.speed), label: Text('${st.speed}x'), onPressed: () => _speedSheet(context)),
                TextButton.icon(
                  icon: const Icon(Icons.bedtime_outlined),
                  label: Text(st.sleepLeft != null ? fmtDuration(st.sleepLeft!) : st.sleepEndOfTrack ? 'End of track' : 'Sleep'),
                  onPressed: () => _sleepSheet(context),
                ),
                TextButton.icon(icon: const Icon(Icons.list), label: const Text('Tracks'), onPressed: () => _tracksSheet(context)),
              ]),
            ]),
    );
  }

  void _speedSheet(BuildContext context) {
    final ctl = ref.read(playerProvider.notifier);
    showModalBottomSheet(
      context: context,
      builder: (_) => SafeArea(
        child: Wrap(children: [
          for (final s in [0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0])
            ListTile(title: Text('${s}x'), selected: ref.read(playerProvider).speed == s, onTap: () {
              ctl.setSpeed(s);
              Navigator.pop(context);
            }),
        ]),
      ),
    );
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
