import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/book.dart';
import '../../providers/providers.dart';
import 'format_switch.dart';

/// Opens [book] straight away as audiobook or ebook, downloading it first if needed.
void openBook(BuildContext context, WidgetRef ref, Book book, {required bool audio}) {
  void say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  final dl = ref.read(downloadsProvider);
  bool onDevice(BookFormat f) => book.has(f) && (dl['${book.uuid}|${f.apiName}']?.done ?? false);

  // Same choice as the reader's switch button: the readaloud copy first.
  final target = audio
      ? (book.hasAudiobook ? BookFormat.audiobook : null)
      : switchTarget(book, BookFormat.audiobook, dl);
  if (target == null) {
    say('This book has no ${audio ? 'audiobook' : 'ebook'}');
    return;
  }
  if (!onDevice(target)) {
    final info = dl['${book.uuid}|${target.apiName}'];
    if (info == null || !info.active) ref.read(downloadsProvider.notifier).start(book, target);
    say('Downloading the ${target.label.toLowerCase()} first\u2026');
    return;
  }
  // A readaloud copy opened "as ebook" starts silent: read-aloud stays a toggle.
  context.push(routeFor(book, audio ? BookFormat.audiobook : BookFormat.ebook));
}
