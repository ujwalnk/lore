import 'dart:io';
import 'package:path/path.dart' as p;
import '../core/constants.dart';

/// Tiny loopback HTTP server that serves an extracted EPUB (and bundled fonts)
/// to the reader WebView. Replaces Readium's GCDWebServer adapter.
class LocalServer {
  final HttpServer _server;
  final String root;
  final String fontsDir;
  LocalServer._(this._server, this.root, this.fontsDir);

  int get port => _server.port;
  String url(String rootRelativePath) =>
      'http://127.0.0.1:$port/${rootRelativePath.split('/').map(Uri.encodeComponent).join('/')}';

  static Future<LocalServer> start(String root, String fontsDir) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final s = LocalServer._(server, root, fontsDir);
    server.listen(s._handle);
    return s;
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      final path = Uri.decodeComponent(req.uri.path);
      File file;
      if (path.startsWith(kFontRoute)) {
        file = File(p.join(fontsDir, p.basename(path)));
      } else {
        final clean = p.normalize(path.substring(1));
        if (clean.startsWith('..')) {
          req.response.statusCode = 403;
          await req.response.close();
          return;
        }
        file = File(p.join(root, clean));
      }
      if (!await file.exists()) {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      req.response.headers
        ..set('Content-Type', _mime(file.path))
        ..set('Access-Control-Allow-Origin', '*')
        ..set('Cache-Control', 'no-cache');
      await req.response.addStream(file.openRead());
      await req.response.close();
    } catch (_) {
      try {
        req.response.statusCode = 500;
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> close() => _server.close(force: true);

  static String _mime(String path) {
    switch (p.extension(path).toLowerCase()) {
      case '.xhtml':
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
