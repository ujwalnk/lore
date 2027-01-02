import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../core/safe_path.dart';
import '../models/locator.dart';

/// Normalises a path for *lookups* in the parsed package. Files are only ever
/// opened through [resolvePackagePath] and [containedFile].
String _norm(String path) {
  var s = path;
  try {
    s = Uri.decodeFull(path);
  } catch (_) {} // a literal '%' in a file name
  s = p.posix.normalize(s);
  while (s.startsWith('/')) {
    s = s.substring(1);
  }
  return s;
}

class SpineItem {
  final String id, href, mediaType;
  final String? overlayId;
  final int length; // text length, used for total progression
  SpineItem(this.id, this.href, this.mediaType, this.overlayId, this.length);
}

class TocItem {
  final String title, href;
  final int level;
  TocItem(this.title, this.href, this.level);
  String get path => href.split('#').first;
  String? get fragment => href.contains('#') ? href.split('#').last : null;
}

/// One synchronised text<->audio pair from a SMIL media overlay.
class MediaClip {
  final String textHref; // root relative, no fragment
  final String fragment;
  final String audioHref; // root relative
  final double start, end;
  MediaClip(this.textHref, this.fragment, this.audioHref, this.start, this.end);
}

class EpubPackage {
  final String rootDir;
  final String opfPath;
  final String title;
  final List<SpineItem> spine;
  final List<TocItem> toc;
  final List<MediaClip> clips;
  final double totalLength;

  EpubPackage(this.rootDir, this.opfPath, this.title, this.spine, this.toc,
      this.clips, this.totalLength);

  int spineIndexOf(String href) {
    final h = _norm(href.split('#').first);
    return spine.indexWhere((s) => s.href == h);
  }

  /// Fraction (0..1) of the whole book before the start of spine item [i].
  double startOfSpine(int i) {
    if (totalLength == 0) return i / (spine.isEmpty ? 1 : spine.length);
    var acc = 0;
    for (var k = 0; k < i; k++) {
      acc += spine[k].length;
    }
    return acc / totalLength;
  }

  double totalProgression(int spineIndex, double progression) {
    if (totalLength == 0) {
      return (spineIndex + progression) / (spine.isEmpty ? 1 : spine.length);
    }
    final start = startOfSpine(spineIndex);
    final span = spine[spineIndex].length / totalLength;
    return (start + span * progression).clamp(0.0, 1.0);
  }

  (int, double) locateTotal(double total) {
    if (spine.isEmpty) return (0, 0);
    for (var i = 0; i < spine.length; i++) {
      final s = startOfSpine(i);
      final e = i + 1 < spine.length ? startOfSpine(i + 1) : 1.0;
      if (total < e || i == spine.length - 1) {
        final span = e - s;
        return (i, span <= 0 ? 0.0 : ((total - s) / span).clamp(0.0, 1.0));
      }
    }
    return (0, 0);
  }

  List<MediaClip> clipsFor(String href) {
    final h = _norm(href);
    return clips.where((c) => c.textHref == h).toList();
  }


  // ---- audio <-> text mapping (readaloud clips)

  /// Name used to match an audiobook track with the readaloud's audio file:
  /// the file name without folder or extension, lower-cased.
  static String audioKey(String href) => p.posix.basenameWithoutExtension(href).toLowerCase();

  late final Map<String, List<MediaClip>> _byAudio = () {
    final m = <String, List<MediaClip>>{};
    for (final c in clips) {
      (m[c.audioHref] ??= []).add(c);
    }
    for (final l in m.values) {
      l.sort((a, b) => a.start.compareTo(b.start));
    }
    return m;
  }();

  /// Audio files in playing order with an estimated length (end of last clip).
  late final List<(String, double)> audioSpans = [
    for (final e in _byAudio.entries) (e.key, e.value.map((c) => c.end).fold<double>(0, (a, b) => b > a ? b : a)),
  ];

  /// The clip of sentence [fragment] in the chapter [href].
  MediaClip? clipFor(String href, String fragment) {
    final h = _norm(href);
    return clips.where((c) => c.textHref == h && c.fragment == fragment).firstOrNull ??
        clips.where((c) => c.fragment == fragment).firstOrNull;
  }

  /// Rough clip at [p] (0..1) through chapter [href]; for positions without a sentence.
  MediaClip? clipAtProgress(String href, double p) {
    final l = clipsFor(href);
    if (l.isEmpty) return null;
    return l[(p.clamp(0.0, 1.0) * (l.length - 1)).round()];
  }

  /// The clip playing at [seconds] into the audio file [audioHref].
  MediaClip? clipAtAudio(String audioHref, double seconds) {
    final l = _byAudio[audioHref];
    if (l == null || l.isEmpty) return null;
    var lo = 0, hi = l.length - 1, best = 0;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (l[mid].start <= seconds) {
        best = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return l[best];
  }

  /// The clip at [f] (0..1) of the book's total audio time.
  MediaClip? clipAtAudioFraction(double f) {
    final total = audioSpans.fold<double>(0, (a, s) => a + s.$2);
    if (total <= 0) return clips.isEmpty ? null : clips.first;
    var target = f.clamp(0.0, 1.0) * total;
    for (final (href, len) in audioSpans) {
      if (target <= len) return clipAtAudio(href, target);
      target -= len;
    }
    return clips.isEmpty ? null : clips.last;
  }

  /// Where [c] sits in the book's total audio time, 0..1.
  double audioFraction(MediaClip c) {
    var total = 0.0, before = 0.0;
    for (final (href, len) in audioSpans) {
      if (href == c.audioHref) before = total + c.start;
      total += len;
    }
    return total <= 0 ? 0 : (before / total).clamp(0.0, 1.0);
  }

  /// The sentence that matches an audiobook position: same-named audio file +
  /// time if the readaloud kept the audiobook's files, else the same fraction
  /// of the total audio.
  MediaClip? clipForAudioLocator(BookLocator l) {
    final t = l.audioTime;
    if (t != null) {
      final key = audioKey(l.hrefPath);
      for (final href in _byAudio.keys) {
        if (audioKey(href) == key) return clipAtAudio(href, t);
      }
    }
    final f = l.totalProgression;
    return f == null ? null : clipAtAudioFraction(f);
  }

  static Future<EpubPackage> load(String rootDir) async {
    Future<String> read(String path) async {
      final f = await containedFile(rootDir, path);
      if (f == null) throw FileSystemException('Missing or unsafe EPUB entry', path);
      return f.readAsString();
    }

    final container = XmlDocument.parse(await read('META-INF/container.xml'));
    final opfPath = resolvePackagePath('', container.findAllElements('rootfile').first
        .getAttribute('full-path')!);
    if (opfPath == null) throw const FormatException('Unsafe EPUB package path');
    final opfDir = p.posix.dirname(opfPath);
    final opf = XmlDocument.parse(await read(opfPath));

    /// [href] relative to the folder [base], fragment kept. Null = unsafe.
    String? resolve(String base, String href) {
      final hash = href.indexOf('#');
      final path = resolvePackagePath(base, hash < 0 ? href : href.substring(0, hash));
      if (path == null || hash < 0) return path;
      var fragment = href.substring(hash);
      try {
        fragment = Uri.decodeFull(fragment);
      } catch (_) {}
      return '$path$fragment';
    }

    final manifest = <String, XmlElement>{};
    for (final it in opf.findAllElements('item')) {
      manifest[it.getAttribute('id')!] = it;
    }

    final title = opf.findAllElements('title').firstOrNull?.innerText.trim() ?? '';

    final spine = <SpineItem>[];
    for (final ref in opf.findAllElements('itemref')) {
      final item = manifest[ref.getAttribute('idref')];
      if (item == null) continue;
      final href = resolve(opfDir, item.getAttribute('href')!);
      if (href == null) continue;
      var len = 0;
      try {
        len = _textLength(await read(href));
      } catch (_) {}
      spine.add(SpineItem(item.getAttribute('id')!, href,
          item.getAttribute('media-type') ?? '', item.getAttribute('media-overlay'), len));
    }

    // ---- TOC (EPUB3 nav, falling back to NCX)
    final toc = <TocItem>[];
    XmlElement? navItem = manifest.values
        .where((e) => (e.getAttribute('properties') ?? '').split(' ').contains('nav'))
        .firstOrNull;
    try {
      if (navItem != null) {
        final navPath = resolve(opfDir, navItem.getAttribute('href')!);
        final navDoc = XmlDocument.parse(await read(navPath!));
        final navEl = navDoc.findAllElements('nav').firstWhere(
            (n) => (n.getAttribute('epub:type') ?? n.getAttribute('type') ?? '') == 'toc',
            orElse: () => navDoc.findAllElements('nav').first);
        void walk(XmlElement ol, int level) {
          for (final li in ol.findElements('li')) {
            final a = li.findElements('a').firstOrNull ?? li.findElements('span').firstOrNull;
            final href = a?.getAttribute('href');
            final target = href == null ? null : resolve(p.posix.dirname(navPath), href);
            if (a != null && target != null) {
              toc.add(TocItem(a.innerText.trim(), target, level));
            }
            final sub = li.findElements('ol').firstOrNull;
            if (sub != null) walk(sub, level + 1);
          }
        }
        final ol = navEl.findElements('ol').firstOrNull;
        if (ol != null) walk(ol, 0);
      } else {
        final tocId = opf.findAllElements('spine').first.getAttribute('toc');
        final ncx = tocId == null ? null : manifest[tocId];
        if (ncx != null) {
          final ncxPath = resolve(opfDir, ncx.getAttribute('href')!);
          final doc = XmlDocument.parse(await read(ncxPath!));
          void walk(XmlElement parent, int level) {
            for (final np in parent.findElements('navPoint')) {
              final label = np.findElements('navLabel').first.innerText.trim();
              final src = np.findElements('content').first.getAttribute('src')!;
              final target = resolve(p.posix.dirname(ncxPath), src);
              if (target != null) toc.add(TocItem(label, target, level));
              walk(np, level + 1);
            }
          }
          walk(doc.findAllElements('navMap').first, 0);
        }
      }
    } catch (_) {}

    // ---- media overlays
    final clips = <MediaClip>[];
    // The player opens these by path, so a link leading out of the book is out.
    final audioOk = <String, bool>{};
    for (final s in spine) {
      if (s.overlayId == null) continue;
      final smilItem = manifest[s.overlayId];
      if (smilItem == null) continue;
      final smilPath = resolve(opfDir, smilItem.getAttribute('href')!);
      if (smilPath == null) continue;
      final smilDir = p.posix.dirname(smilPath);
      try {
        final doc = XmlDocument.parse(await read(smilPath));
        for (final par in doc.findAllElements('par')) {
          final text = par.findElements('text').firstOrNull;
          final audio = par.findElements('audio').firstOrNull;
          if (text == null || audio == null) continue;
          final src = text.getAttribute('src')!;
          final hashAt = src.indexOf('#');
          if (hashAt < 0) continue;
          final textHref = resolvePackagePath(smilDir, src.substring(0, hashAt));
          final audioHref = resolvePackagePath(smilDir, audio.getAttribute('src')!);
          if (textHref == null || audioHref == null) continue;
          final ok = audioOk[audioHref] ??= !await File(p.join(rootDir, audioHref)).exists() ||
              await containedFile(rootDir, audioHref) != null;
          if (!ok) continue;
          clips.add(MediaClip(
            textHref,
            src.substring(hashAt + 1),
            audioHref,
            _clock(audio.getAttribute('clipBegin')),
            _clock(audio.getAttribute('clipEnd')),
          ));
        }
      } catch (_) {}
    }

    final total = spine.fold<int>(0, (a, s) => a + s.length).toDouble();
    return EpubPackage(rootDir, opfPath, title, spine, toc, clips, total);
  }

  static int _textLength(String xhtml) {
    final body = RegExp(r'<body[\s\S]*</body>', caseSensitive: false).firstMatch(xhtml)?.group(0) ?? xhtml;
    return body.replaceAll(RegExp(r'<[^>]*>'), '').replaceAll(RegExp(r'\s+'), ' ').length;
  }

  static double _clock(String? s) {
    if (s == null || s.trim().isEmpty) return 0;
    s = s.trim();
    if (s.endsWith('ms')) return double.parse(s.substring(0, s.length - 2)) / 1000;
    if (s.endsWith('min')) return double.parse(s.substring(0, s.length - 3)) * 60;
    if (s.endsWith('h')) return double.parse(s.substring(0, s.length - 1)) * 3600;
    if (s.endsWith('s')) return double.parse(s.substring(0, s.length - 1));
    if (s.contains(':')) {
      final parts = s.split(':').map(double.parse).toList();
      var t = 0.0;
      for (final x in parts) {
        t = t * 60 + x;
      }
      return t;
    }
    return double.tryParse(s) ?? 0;
  }
}

const audioExtensions = {'.mp3', '.m4a', '.m4b', '.aac', '.ogg', '.opus', '.flac', '.wav'};

/// Natural-sorted list of audio files (root-relative) in an extracted audiobook.
List<String> listAudioFiles(String rootDir) {
  final files = Directory(rootDir)
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((f) => audioExtensions.contains(p.extension(f.path).toLowerCase()))
      .map((f) => p.posix.joinAll(p.split(p.relative(f.path, from: rootDir))))
      .toList();
  files.sort(naturalCompare);
  return files;
}

int naturalCompare(String a, String b) {
  final re = RegExp(r'(\d+|\D+)');
  final x = re.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final y = re.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final nx = int.tryParse(x[i]), ny = int.tryParse(y[i]);
    final c = (nx != null && ny != null) ? nx.compareTo(ny) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}
