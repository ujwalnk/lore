import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/api_client.dart';
import '../../models/book.dart';
import '../../providers/providers.dart';

String coverUrlFor(ApiClient api, String baseUrl, Book b, {bool audio = false, int size = 400}) {
  final sha = audio ? b.audioCoverSha : b.textCoverSha;
  if (sha != null) return api.imageUrl(sha, size);
  return api.legacyCoverUrl(b.uuid, audio: audio, h: size);
}

class ServerAuth {
  final ApiClient api;
  final String baseUrl;
  ServerAuth(this.api, this.baseUrl);
}

final serverAuthProvider = FutureProvider.family<ServerAuth, String>((ref, serverUuid) async {
  final servers = ref.watch(serversProvider);
  final s = servers.firstWhere((e) => e.uuid == serverUuid);
  return ServerAuth(await ref.read(serversProvider.notifier).api(serverUuid), s.baseUrl);
});

/// Ebook covers are portrait, audiobook covers are square (like the RN app).
class BookCover extends ConsumerWidget {
  final Book book;
  final bool audio;
  final double? width;
  final BorderRadius radius;
  const BookCover({super.key, required this.book, this.audio = false, this.width, this.radius = const BorderRadius.all(Radius.circular(6))});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(serverAuthProvider(book.serverUuid));
    final ratio = audio ? 1.0 : 232 / 352;
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.all(8),
      alignment: Alignment.center,
      child: Text(book.title, textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
    );
    return SizedBox(
      width: width,
      child: AspectRatio(
        aspectRatio: ratio,
        child: ClipRRect(
          borderRadius: radius,
          child: auth.when(
            data: (a) => CachedNetworkImage(
              imageUrl: coverUrlFor(a.api, a.baseUrl, book, audio: audio),
              httpHeaders: a.api.authHeaders,
              cacheKey: '${book.uuid}-${audio ? 'a' : 't'}-${book.updatedAt?.millisecondsSinceEpoch}',
              fit: BoxFit.cover,
              placeholder: (_, __) => placeholder,
              errorWidget: (_, __, ___) => placeholder,
            ),
            loading: () => placeholder,
            error: (_, __) => placeholder,
          ),
        ),
      ),
    );
  }
}
