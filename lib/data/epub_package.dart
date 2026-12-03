import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

String _norm(String path) {
  var s = Uri.decodeFull(path);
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

  static Future<EpubPackage> load(String rootDir) async {
    final container = XmlDocument.parse(
        await File(p.join(rootDir, 'META-INF', 'container.xml')).readAsString());
    final opfPath = _norm(container.findAllElements('rootfile').first
        .getAttribute('full-path')!);
    final opfDir = p.posix.dirname(opfPath);
    final opf = XmlDocument.parse(await File(p.join(rootDir, opfPath)).readAsString());

    String resolve(String base, String href) =>
        _norm(p.posix.join(base == '.' ? '' : base, href));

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
      var len = 0;
      try {
        final f = File(p.join(rootDir, href));
        if (await f.exists()) len = _textLength(await f.readAsString());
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
        final navDoc = XmlDocument.parse(await File(p.join(rootDir, navPath)).readAsString());
        final navEl = navDoc.findAllElements('nav').firstWhere(
            (n) => (n.getAttribute('epub:type') ?? n.getAttribute('type') ?? '') == 'toc',
            orElse: () => navDoc.findAllElements('nav').first);
        void walk(XmlElement ol, int level) {
          for (final li in ol.findElements('li')) {
            final a = li.findElements('a').firstOrNull ?? li.findElements('span').firstOrNull;
            final href = a?.getAttribute('href');
            if (a != null && href != null) {
              toc.add(TocItem(a.innerText.trim(), resolve(p.posix.dirname(navPath), href), level));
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
          final doc = XmlDocument.parse(await File(p.join(rootDir, ncxPath)).readAsString());
          void walk(XmlElement parent, int level) {
            for (final np in parent.findElements('navPoint')) {
              final label = np.findElements('navLabel').first.innerText.trim();
              final src = np.findElements('content').first.getAttribute('src')!;
              toc.add(TocItem(label, resolve(p.posix.dirname(ncxPath), src), level));
              walk(np, level + 1);
            }
          }
          walk(doc.findAllElements('navMap').first, 0);
        }
      }
    } catch (_) {}

    // ---- media overlays
    final clips = <MediaClip>[];
    for (final s in spine) {
      if (s.overlayId == null) continue;
      final smilItem = manifest[s.overlayId];
      if (smilItem == null) continue;
      final smilPath = resolve(opfDir, smilItem.getAttribute('href')!);
      final smilDir = p.posix.dirname(smilPath);
      try {
        final doc = XmlDocument.parse(await File(p.join(rootDir, smilPath)).readAsString());
        for (final par in doc.findAllElements('par')) {
          final text = par.findElements('text').firstOrNull;
          final audio = par.findElements('audio').firstOrNull;
          if (text == null || audio == null) continue;
          final src = text.getAttribute('src')!;
          final hashAt = src.indexOf('#');
          if (hashAt < 0) continue;
          clips.add(MediaClip(
            resolve(smilDir, src.substring(0, hashAt)),
            src.substring(hashAt + 1),
            resolve(smilDir, audio.getAttribute('src')!),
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
      .listSync(recursive: true)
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
