/// Readium-compatible locator. We keep the raw JSON so that anything we don't
/// understand round-trips to the Storyteller server untouched.
class BookLocator {
  final Map<String, dynamic> json;
  BookLocator(this.json);

  factory BookLocator.create({
    required String href,
    required String type,
    String? title,
    double? progression,
    double? totalProgression,
    int? position,
    List<String>? fragments,
    String? cssSelector,
    Map<String, dynamic>? domRange,
    Map<String, dynamic>? text,
  }) {
    final locations = <String, dynamic>{
      if (progression != null) 'progression': progression,
      if (totalProgression != null) 'totalProgression': totalProgression,
      if (position != null) 'position': position,
      if (fragments != null && fragments.isNotEmpty) 'fragments': fragments,
      if (cssSelector != null) 'cssSelector': cssSelector,
      if (domRange != null) 'domRange': domRange,
    };
    return BookLocator({
      'href': href,
      'type': type,
      if (title != null) 'title': title,
      'locations': locations,
      if (text != null) 'text': text,
    });
  }

  String get href => json['href'] as String? ?? '';
  String get type => json['type'] as String? ?? '';
  String? get title => json['title'] as String?;
  Map<String, dynamic> get locations =>
      (json['locations'] as Map?)?.cast<String, dynamic>() ?? const {};
  double? get progression => (locations['progression'] as num?)?.toDouble();
  double? get totalProgression =>
      (locations['totalProgression'] as num?)?.toDouble();
  int? get position => (locations['position'] as num?)?.toInt();
  List<String> get fragments =>
      ((locations['fragments'] as List?) ?? const []).cast<String>();
  String? get highlightText =>
      (json['text'] as Map?)?['highlight'] as String?;

  /// Seconds into the audio resource if this is an audio locator ("t=12.5").
  double? get audioTime {
    for (final f in fragments) {
      if (f.startsWith('t=')) return double.tryParse(f.substring(2));
    }
    return null;
  }

  String get hrefPath => href.split('#').first;

  Map<String, dynamic> toJson() => json;
  factory BookLocator.fromJson(Map<String, dynamic> j) => BookLocator(j);
}

class TimestampedLocator {
  final BookLocator locator;
  final int timestamp; // ms since epoch
  TimestampedLocator(this.locator, this.timestamp);
}
