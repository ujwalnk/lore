import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../audio/player_controller.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';

/// Route that opens [f] of [book]: the audiobook player, or the (single) reader
/// for ebook and readaloud. [play] asks the destination to start playing.
String routeFor(Book book, BookFormat f, {bool play = false}) {
  final base = f == BookFormat.audiobook ? '/listen/${book.uuid}' : '/read/${book.uuid}?format=${f.apiName}';
  if (!play) return base;
  return base.contains('?') ? '$base&play=1' : '$base?play=1';
}

/// There are two modes: ebook (the reader, with read-aloud as a toggle inside
/// it) and audiobook. Where the top-right switch button leads from [from]:
///   reader -> audiobook,   audiobook -> reader (on the readaloud copy when
///   there is one, so read-aloud is on straight away).
/// Null when the book has no other mode to switch to.
BookFormat? switchTarget(Book book, BookFormat from, Map<String, DownloadInfo> dl) {
  if (from != BookFormat.audiobook) return book.hasAudiobook ? BookFormat.audiobook : null;
  bool onDevice(BookFormat f) => book.has(f) && (dl['${book.uuid}|${f.apiName}']?.done ?? false);
  if (onDevice(BookFormat.readaloud)) return BookFormat.readaloud;
  if (onDevice(BookFormat.ebook)) return BookFormat.ebook;
  if (book.hasReadaloud) return BookFormat.readaloud;
  if (book.hasEbook) return BookFormat.ebook;
  return null;
}

/// Top-right button on the reader and the audiobook player that jumps to the
/// other format at the same place in the book. If that format isn't on the
/// device yet it starts (or resumes) the download instead.
class FormatSwitchButton extends ConsumerWidget {
  final Book book;
  final BookFormat from;

  /// Foreground colour when the host has its own palette (the reader's theme).
  /// Null = use the app's Material colours.
  final Color? color;
  const FormatSwitchButton({super.key, required this.book, required this.from, this.color});

  Future<void> _switch(BuildContext context, WidgetRef ref, BookFormat target) async {
    final info = ref.read(downloadsProvider)['${book.uuid}|${target.apiName}'];
    if (info == null || !info.done) {
      if (info == null || !info.active) ref.read(downloadsProvider.notifier).start(book, target);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('The ${target.label.toLowerCase()} isn\u2019t on this device yet \u2013 downloading it now.'),
      ));
      return;
    }
    // Keep playing across the switch if audio was playing.
    final wasPlaying = ref.read(playerProvider).playing;
    if (from == BookFormat.audiobook) {
      // Store where we were so the reader opens at the same sentence.
      final ctl = ref.read(playerProvider.notifier);
      await ctl.pause();
      await ctl.savePositionNow();
    }
    if (!context.mounted) return;
    // Replace rather than push, so Back still returns to the book page.
    context.pushReplacement(routeFor(book, target, play: wasPlaying));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = switchTarget(book, from, ref.watch(downloadsProvider));
    if (target == null) return const SizedBox.shrink();
    final toAudio = target == BookFormat.audiobook;
    final icon = toAudio ? Icons.headphones_rounded : Icons.menu_book_rounded;
    final tooltip = toAudio ? 'Switch to audiobook' : 'Switch to ebook';
    final c = color;
    if (c == null) {
      return IconButton.filledTonal(icon: Icon(icon), tooltip: tooltip, onPressed: () => _switch(context, ref, target));
    }
    return IconButton(
      icon: Icon(icon, color: c),
      tooltip: tooltip,
      style: IconButton.styleFrom(backgroundColor: c.withValues(alpha: .12)),
      onPressed: () => _switch(context, ref, target),
    );
  }
}
