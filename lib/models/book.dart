import '../core/safe_path.dart';
import 'locator.dart';

class Creator {
  final String uuid, name, fileAs;
  final String? role;
  Creator(this.uuid, this.name, this.fileAs, [this.role]);
  factory Creator.fromJson(Map<String, dynamic> j, [String? role]) => Creator(
        j['uuid'] as String? ?? j['name'] as String,
        j['name'] as String,
        j['fileAs'] as String? ?? j['name'] as String,
        role ?? j['role'] as String?,
      );
}

class SeriesRef {
  final String uuid, name;
  final bool featured;
  final double? position;
  SeriesRef(this.uuid, this.name, this.featured, this.position);
  factory SeriesRef.fromJson(Map<String, dynamic> j) => SeriesRef(
        j['uuid'] as String,
        j['name'] as String,
        j['featured'] == true,
        (j['position'] as num?)?.toDouble(),
      );
}

class CollectionRef {
  final String uuid, name;
  final String? description;
  CollectionRef(this.uuid, this.name, this.description);
  factory CollectionRef.fromJson(Map<String, dynamic> j) => CollectionRef(
      j['uuid'] as String, j['name'] as String, j['description'] as String?);
}

class TagRef {
  final String uuid, name;
  TagRef(this.uuid, this.name);
  factory TagRef.fromJson(Map<String, dynamic> j) =>
      TagRef(j['uuid'] as String, j['name'] as String);
}

class StatusRef {
  final String uuid, name;
  final bool isDefault;
  StatusRef(this.uuid, this.name, [this.isDefault = false]);
  factory StatusRef.fromJson(Map<String, dynamic> j) => StatusRef(
      j['uuid'] as String, j['name'] as String, j['isDefault'] == true);
}

enum BookFormat { readaloud, ebook, audiobook }

extension BookFormatX on BookFormat {
  String get apiName => name;
  String get label => switch (this) {
        BookFormat.readaloud => 'Readaloud',
        BookFormat.ebook => 'Ebook',
        BookFormat.audiobook => 'Audiobook',
      };
}

/// Mirrors `BookWithRelations` from the Storyteller server (`/api/v2/books`).
class Book {
  final Map<String, dynamic> raw;
  final String serverUuid;
  final String uuid, title;
  final int? id;
  final String? subtitle, description, publicationDate, language;
  final double? rating;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final StatusRef? status;
  final TimestampedLocator? position;
  final String? textCoverSha, audioCoverSha;
  final bool hasEbook, hasAudiobook, hasReadaloud;
  final String? readaloudStatus;
  final List<Creator> authors, narrators, creators;
  final List<SeriesRef> series;
  final List<CollectionRef> collections;
  final List<TagRef> tags;

  Book._({
    required this.raw,
    required this.serverUuid,
    required this.uuid,
    required this.title,
    required this.id,
    required this.subtitle,
    required this.description,
    required this.publicationDate,
    required this.language,
    required this.rating,
    required this.createdAt,
    required this.updatedAt,
    required this.status,
    required this.position,
    required this.textCoverSha,
    required this.audioCoverSha,
    required this.hasEbook,
    required this.hasAudiobook,
    required this.hasReadaloud,
    required this.readaloudStatus,
    required this.authors,
    required this.narrators,
    required this.creators,
    required this.series,
    required this.collections,
    required this.tags,
  });

  factory Book.fromJson(Map<String, dynamic> j, String serverUuid) {
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) =>
        ((j[k] as List?) ?? const [])
            .map((e) => f((e as Map).cast<String, dynamic>()))
            .toList();
    Map<String, dynamic>? m(String k) => (j[k] as Map?)?.cast<String, dynamic>();
    String? sha(Map<String, dynamic>? f) =>
        (f?['cover'] as Map?)?['sha256'] as String?;

    // The id becomes a folder name and part of API paths.
    final uuid = j['uuid'] as String;
    if (!isSafeId(uuid)) throw const FormatException('Book has an invalid id');

    final pos = m('position');
    final ebook = m('ebook'), audio = m('audiobook'), ra = m('readaloud');
    return Book._(
      raw: j,
      serverUuid: serverUuid,
      uuid: uuid,
      id: (j['id'] as num?)?.toInt(),
      title: j['title'] as String? ?? 'Untitled',
      subtitle: j['subtitle'] as String?,
      description: j['description'] as String?,
      publicationDate: j['publicationDate'] as String?,
      language: j['language'] as String?,
      rating: (j['rating'] as num?)?.toDouble(),
      createdAt: DateTime.tryParse(j['createdAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? ''),
      status: m('status') == null ? null : StatusRef.fromJson(m('status')!),
      position: pos == null || pos['locator'] == null
          ? null
          : TimestampedLocator(
              BookLocator((pos['locator'] as Map).cast<String, dynamic>()),
              (pos['timestamp'] as num?)?.toInt() ?? 0),
      textCoverSha: sha(ebook) ?? sha(ra),
      audioCoverSha: sha(audio),
      hasEbook: ebook != null,
      hasAudiobook: audio != null,
      hasReadaloud: ra != null && (ra['status'] == 'ALIGNED'),
      readaloudStatus: ra?['status'] as String?,
      authors: list('authors', (e) => Creator.fromJson(e, 'aut')),
      narrators: list('narrators', (e) => Creator.fromJson(e, 'nrt')),
      creators: list('creators', Creator.fromJson),
      series: list('series', SeriesRef.fromJson),
      collections: list('collections', CollectionRef.fromJson),
      tags: list('tags', TagRef.fromJson),
    );
  }

  bool has(BookFormat f) => switch (f) {
        BookFormat.readaloud => hasReadaloud,
        BookFormat.ebook => hasEbook,
        BookFormat.audiobook => hasAudiobook,
      };

  String get authorLabel => authors.map((a) => a.name).join(', ');
  String get narratorLabel => narrators.map((a) => a.name).join(', ');
  SeriesRef? get featuredSeries =>
      series.where((s) => s.featured).firstOrNull ?? series.firstOrNull;
  bool get hasAnyFormat => hasEbook || hasAudiobook || hasReadaloud;
}
