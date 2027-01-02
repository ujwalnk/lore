/// Checks for identifiers and paths that come from a server or from inside a
/// book. Nothing from either is used to touch a file before passing here.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

final _safeId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$');

/// True when [id] can be used as one file or URL path component.
bool isSafeId(String id) => _safeId.hasMatch(id);

final _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*:');

/// One decoded path segment that cannot change directory on its own.
bool isPlainSegment(String s) =>
    s.isNotEmpty && s != '.' && s != '..' && !s.contains('/') && !s.contains('\\') && !s.contains('\u0000');

/// Resolves the EPUB reference [href] (percent-encoded, without fragment)
/// against [baseDir] (an already resolved folder, '' for the package root).
///
/// Returns a '/'-separated path relative to the package root, or null when the
/// reference is absolute, has a scheme, hides a separator behind an escape or
/// climbs above the root.
String? resolvePackagePath(String baseDir, String href) {
  final path = href.split('#').first.split('?').first;
  if (path.startsWith('/') || path.contains('\\') || _scheme.hasMatch(path)) return null;
  if (path.isEmpty) return null;

  final out = <String>[
    for (final s in baseDir.split('/'))
      if (s.isNotEmpty && s != '.') s,
  ];
  for (final raw in path.split('/')) {
    var s = raw;
    try {
      s = Uri.decodeComponent(raw);
    } catch (_) {} // a literal '%' in a file name: keep it as written
    if (s.isEmpty || s == '.') continue;
    if (s == '..') {
      if (out.isEmpty) return null;
      out.removeLast();
    } else if (isPlainSegment(s)) {
      out.add(s);
    } else {
      return null;
    }
  }
  return out.isEmpty ? null : out.join('/');
}

/// The existing file at [relative] ('/'-separated) under [root], with symbolic
/// links resolved, or null when it is missing or ends up outside [root].
Future<File?> containedFile(String root, String relative) async {
  final segments = relative.split('/');
  if (!segments.every(isPlainSegment)) return null;
  final file = File(p.joinAll([root, ...segments]));
  if (!await file.exists()) return null;
  final realRoot = await Directory(root).resolveSymbolicLinks();
  final real = await file.resolveSymbolicLinks();
  return p.isWithin(realRoot, real) ? File(real) : null;
}
