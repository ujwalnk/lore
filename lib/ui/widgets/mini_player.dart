import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';
import 'book_cover.dart';
import 'skip_button.dart';

String fmtDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes.remainder(60), s = d.inSeconds.remainder(60);
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(playerProvider);
    final ctl = ref.read(playerProvider.notifier);
    if (!st.hasMedia || st.format != BookFormat.audiobook) return const SizedBox.shrink();
    final total = st.duration.inMilliseconds;
    final theme = Theme.of(context);
    final skipBack = ref.watch(prefsProvider.select((p) => p.skipBackSeconds));
    final skipForward = ref.watch(prefsProvider.select((p) => p.skipForwardSeconds));
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      child: InkWell(
        onTap: () => context.push('/listen/${st.book!.uuid}'),
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(value: total == 0 ? 0 : st.position.inMilliseconds / total, minHeight: 2),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                BookCover(book: st.book!, audio: true, width: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(st.book!.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(ctl.currentChapter?.title ?? st.track?.title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                  ]),
                ),
                SkipButton(forward: false, seconds: skipBack, size: 28, onPressed: ctl.skipBack),
                st.loading
                    ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton(iconSize: 32, icon: Icon(st.playing ? Icons.pause_circle_rounded : Icons.play_circle_rounded), onPressed: ctl.toggle),
                SkipButton(forward: true, seconds: skipForward, size: 28, onPressed: ctl.skipForward),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
