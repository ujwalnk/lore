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

/// Floating "now playing" card for the audiobook, shown at the bottom of the
/// home screen. It has a margin from the screen edge on every side (the bottom
/// one also clears the system navigation bar) and rounded corners, so the
/// library scrolls visibly behind it.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  static const double margin = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(playerProvider);
    final ctl = ref.read(playerProvider.notifier);
    if (!st.hasMedia || st.format != BookFormat.audiobook) return const SizedBox.shrink();
    final total = st.duration.inMilliseconds;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final skipBack = ref.watch(prefsProvider.select((p) => p.skipBackSeconds));
    final skipForward = ref.watch(prefsProvider.select((p) => p.skipForwardSeconds));
    final progress = total == 0 ? 0.0 : (st.position.inMilliseconds / total).clamp(0.0, 1.0);

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.all(margin), // 12 on every side, more where the system bars need it
      child: Material(
        color: scheme.primaryContainer,
        elevation: 6,
        shadowColor: scheme.shadow,
        surfaceTintColor: scheme.surfaceTint,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/listen/${st.book!.uuid}'),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 6, 6),
              child: Row(children: [
                BookCover(book: st.book!, audio: true, width: 52, radius: BorderRadius.circular(12)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      st.book!.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall?.copyWith(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
                    ),
                    Text(
                      ctl.currentChapter?.title ?? st.track?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer.withValues(alpha: .75)),
                    ),
                  ]),
                ),
                SkipButton(forward: false, seconds: skipBack, size: 26, color: scheme.onPrimaryContainer, onPressed: ctl.skipBack),
                st.loading
                    ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton.filled(
                        iconSize: 28,
                        tooltip: st.playing ? 'Pause' : 'Play',
                        icon: Icon(st.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        onPressed: ctl.toggle,
                      ),
                SkipButton(forward: true, seconds: skipForward, size: 26, color: scheme.onPrimaryContainer, onPressed: ctl.skipForward),
              ]),
            ),
            // Thin progress line along the bottom edge of the card.
            LinearProgressIndicator(
              value: progress,
              minHeight: 3,
              backgroundColor: scheme.onPrimaryContainer.withValues(alpha: .12),
              color: scheme.primary,
            ),
          ]),
        ),
      ),
    );
  }
}
