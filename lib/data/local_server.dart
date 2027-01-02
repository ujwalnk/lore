import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;
import '../core/constants.dart';
import '../core/safe_path.dart';

/// Sent with every response. A book is untrusted input: it gets no scripts
/// (inline, event handlers and `javascript:` URLs included), no frames, no
/// forms and nothing from the network. The app's own reader script is injected
/// through the WebView, which this policy does not apply to.
const readerContentSecurityPolicy = "default-src 'none'; script-src 'none'; "
    "style-src 'self' 'unsafe-inline' data:; img-src 'self' data: blob:; "
    "font-src 'self' data:; media-src 'self' data: blob:; connect-src 'self'; "
    "frame-src 'none'; child-src 'none'; worker-src 'none'; object-src 'none'; "
    "form-action 'none'; base-uri 'self'";

const _fontExtensions = {'.ttf', '.otf', '.woff', '.woff2'};

/// Tiny loopback HTTP server that serves an extracted EPUB (and bundled fonts)
/// to the reader WebView. Replaces Readium's GCDWebServer adapter.
///
/// Every URL starts with a random per-reader token, so other apps on the device
/// that find the port cannot read anything.
class LocalServer {
  final HttpServer _server;
  final String root;
  final String fontsDir;
  final String _token;
  LocalServer._(this._server, this.root, this.fontsDir, this._token);

  int get port => _server.port;
  String url(String rootRelativePath) =>
      'http://127.0.0.1:$port/$_token/${rootRelativePath.split('/').map(Uri.encodeComponent).join('/')}';

  /// Path prefix of the font files, for the reader stylesheet.
  String get fontBase => '/$_token$kFontRoute';

  /// The book path behind [u], or null when [u] is not a page of this server.
  String? relativePath(Uri u) {
    if (u.scheme != 'http' || u.host != '127.0.0.1' || u.port != port) return null;
    try {
      final s = u.pathSegments;
      if (s.length < 2 || s.first != _token || !s.skip(1).every(isPlainSegment)) return null;
      return s.skip(1).join('/');
    } catch (_) {
      return null;
    }
  }

  static Future<LocalServer> start(String root, String fontsDir) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final random = Random.secure();
    final token = base64Url.encode([for (var i = 0; i < 24; i++) random.nextInt(256)]);
    final s = LocalServer._(server, root, fontsDir, token);
    server.listen(s._handle);
    return s;
  }

  Future<void> _handle(HttpRequest req) async {
    Future<void> deny(int status) {
      req.response.statusCode = status;
      return req.response.close();
    }

    try {
      if (req.method != 'GET' && req.method != 'HEAD') return await deny(405);
      if (req.headers.value('host') != '127.0.0.1:$port') return await deny(403);
      final segments = req.uri.pathSegments; // each one already percent-decoded
      if (segments.isEmpty || segments.first != _token) return await deny(404);
      final rest = segments.sublist(1);
      if (rest.isEmpty || !rest.every(isPlainSegment)) return await deny(403);

      final File? file;
      if (rest.first == '__st') {
        final isFont = rest.length == 3 && rest[1] == 'fonts' && _fontExtensions.contains(p.extension(rest[2]).toLowerCase());
        file = isFont ? await containedFile(fontsDir, rest[2]) : null;
      } else {
        file = await containedFile(root, rest.join('/'));
      }
      if (file == null) return await deny(404);

      req.response.headers
        ..set('Content-Type', _mime(file.path))
        ..set('Content-Security-Policy', readerContentSecurityPolicy)
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('Cache-Control', 'no-store');
      if (req.method == 'GET') await req.response.addStream(file.openRead());
      await req.response.close();
    } catch (_) {
      try {
        await deny(500);
      } catch (_) {}
    }
  }

  Future<void> close() => _server.close(force: true);

  static String _mime(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.xhtml':
      case '.xht':
      case '.xml':
        return 'application/xhtml+xml; charset=utf-8';
      case '.html':
      case '.htm':
        return 'text/html; charset=utf-8';
      case '.css':
        return 'text/css; charset=utf-8';
      case '.js':
        return 'text/javascript; charset=utf-8';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.png':
        return 'image/png';
      case '.gif':
        return 'image/gif';
      case '.webp':
        return 'image/webp';
      case '.svg':
        return 'image/svg+xml';
      case '.ttf':
        return 'font/ttf';
      case '.otf':
        return 'font/otf';
      case '.woff':
        return 'font/woff';
      case '.woff2':
        return 'font/woff2';
      case '.mp3':
        return 'audio/mpeg';
      case '.m4a':
        return 'audio/mp4';
      default:
        return 'application/octet-stream';
    }
  }
}
