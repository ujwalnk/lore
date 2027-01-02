// Regression tests for the untrusted-input boundaries: book files, the reader's
// loopback server, book ids and server transport.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lore/core/safe_path.dart';
import 'package:lore/core/transport.dart';
import 'package:lore/data/epub_package.dart';
import 'package:lore/data/local_server.dart';
import 'package:lore/data/secure_http.dart';
import 'package:lore/models/book.dart';

void main() {
  late Directory tmp;
  late String book, fonts, secret;

  void write(String path, String text) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('lore_sec');
    book = '${tmp.path}/book';
    fonts = '${tmp.path}/fonts';
    secret = '${tmp.path}/secret.txt';
    write(secret, 'TOP SECRET');
    write('$book/OEBPS/ch 1.xhtml', '<html><body>hi</body></html>');
    write('$fonts/a.ttf', 'font');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('package paths', () {
    test('ordinary references resolve', () {
      expect(resolvePackagePath('OEBPS', 'ch%201.xhtml'), 'OEBPS/ch 1.xhtml');
      expect(resolvePackagePath('OEBPS/smil', '../audio/a.mp3'), 'OEBPS/audio/a.mp3');
      expect(resolvePackagePath('', 'content.opf'), 'content.opf');
      expect(resolvePackagePath('OEBPS', '100%.xhtml'), 'OEBPS/100%.xhtml');
    });
    test('escaping references are rejected', () {
      for (final bad in [
        '/etc/passwd',
        '%2Fetc/passwd',
        '../../x',
        '%2e%2e/%2e%2e/x',
        '..%2f..%2fx',
        '..%5c..%5cx',
        '..\\x',
        'file:///etc/passwd',
        'http://example.com/a',
        'a%00b',
        '',
      ]) {
        expect(resolvePackagePath('OEBPS', bad), isNull, reason: bad);
      }
    });
    test('a symbolic link cannot lead out', () async {
      Link('$book/OEBPS/leak.txt').createSync(secret);
      expect(await containedFile(book, 'OEBPS/leak.txt'), isNull);
      expect(await containedFile(book, 'OEBPS/ch 1.xhtml'), isNotNull);
    });
  });

  test('a hostile EPUB reads nothing outside its folder', () async {
    write('$book/META-INF/container.xml', '<c><rootfiles><rootfile full-path="OEBPS/c.opf"/></rootfiles></c>');
    write('$book/OEBPS/c.opf', '''<package><metadata/><manifest>
      <item id="ok" href="ch%201.xhtml" media-type="application/xhtml+xml" media-overlay="s"/>
      <item id="out" href="../../secret.txt" media-type="application/xhtml+xml"/>
      <item id="abs" href="$secret" media-type="application/xhtml+xml"/>
      <item id="s" href="a.smil" media-type="application/smil+xml"/>
      </manifest><spine><itemref idref="out"/><itemref idref="abs"/><itemref idref="ok"/></spine></package>''');
    write('$book/OEBPS/a.smil', '''<smil><body>
      <par><text src="ch%201.xhtml#a"/><audio src="x.mp3" clipBegin="0s" clipEnd="1s"/></par>
      <par><text src="ch%201.xhtml#b"/><audio src="../../secret.txt"/></par>
      <par><text src="ch%201.xhtml#c"/><audio src="%2Fetc/passwd"/></par>
      </body></smil>''');
    final pkg = await EpubPackage.load(book);
    expect(pkg.spine.map((s) => s.href).toList(), ['OEBPS/ch 1.xhtml']);
    expect(pkg.clips.map((c) => c.audioHref).toList(), ['OEBPS/x.mp3']);

    write('$book/META-INF/container.xml', '<c><rootfiles><rootfile full-path="../secret.txt"/></rootfiles></c>');
    await expectLater(EpubPackage.load(book), throwsA(isA<FormatException>()));
  });

  group('reader server', () {
    late LocalServer server;
    setUp(() async => server = await LocalServer.start(book, fonts));
    tearDown(() => server.close());

    /// Sends [target] exactly as written, without any URL normalisation.
    Future<String> raw(String target, {String? host, String method = 'GET'}) async {
      final s = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
      s.write('$method $target HTTP/1.1\r\nHost: ${host ?? '127.0.0.1:${server.port}'}\r\nConnection: close\r\n\r\n');
      final out = await utf8.decoder.bind(s).join();
      s.destroy();
      return out;
    }

    String token() => Uri.parse(server.url('x')).pathSegments.first;

    test('serves the book and fonts, with the policy and no CORS', () async {
      final page = await raw(Uri.parse(server.url('OEBPS/ch 1.xhtml')).path);
      expect(page, startsWith('HTTP/1.1 200'));
      expect(page.toLowerCase(), contains("script-src 'none'"));
      expect(page.toLowerCase(), isNot(contains('access-control-allow-origin')));
      expect(await raw('${server.fontBase}a.ttf'), startsWith('HTTP/1.1 200'));
    });

    test('refuses everything else', () async {
      final t = token();
      Link('$book/leak.txt').createSync(secret);
      for (final target in [
        '/OEBPS/ch%201.xhtml',
        '/wrong/OEBPS/ch%201.xhtml',
        '/$t/%2F${secret.substring(1).replaceAll('/', '%2F')}',
        '/$t/%2F$secret',
        '/$t//$secret',
        '/$t/../secret.txt',
        '/$t/%2e%2e/secret.txt',
        '/$t/..%2Fsecret.txt',
        '/$t/OEBPS/..%2F..%2Fsecret.txt',
        '/$t/leak.txt',
        '/$t/__st/fonts/..%2Fsecret.txt',
        '/$t/__st/fonts/secret.txt',
        '/__st/fonts/a.ttf',
      ]) {
        final r = await raw(target);
        expect(r, isNot(startsWith('HTTP/1.1 200')), reason: target);
        expect(r, isNot(contains('TOP SECRET')), reason: target);
      }
      final path = Uri.parse(server.url('OEBPS/ch 1.xhtml')).path;
      expect(await raw(path, host: 'evil.example'), startsWith('HTTP/1.1 403'));
      expect(await raw(path, method: 'POST'), startsWith('HTTP/1.1 405'));
    });

    test('recognises only its own pages', () {
      expect(server.relativePath(Uri.parse(server.url('OEBPS/ch 1.xhtml'))), 'OEBPS/ch 1.xhtml');
      expect(server.relativePath(Uri.parse('http://127.0.0.1:${server.port}/nope/a')), isNull);
      expect(server.relativePath(Uri.parse('https://example.com/a')), isNull);
    });
  });

  test('book ids that could change a path are rejected', () {
    Book parse(String id) => Book.fromJson({'uuid': id, 'title': 't'}, 's');
    expect(parse('3f2b8c1e-9a4d-4e77-b2a1-0c5d6e7f8a90').title, 't');
    for (final bad in ['..', '../x', '/data/data/app', 'a/b', 'a\\b', '', 'a?b', 'a%2Fb', 'x\n']) {
      expect(() => parse(bad), throwsFormatException, reason: bad);
    }
  });

  group('transport', () {
    Transport of(String u) => transportFor(Uri.parse(u));

    test('HTTPS anywhere, HTTP only on private addresses', () {
      expect(of('https://books.example.com'), Transport.secure);
      for (final h in ['localhost', '127.0.0.1', '10.0.0.2', '192.168.1.5', '172.16.0.1', '172.31.9.9', '100.100.1.1', '[::1]', '[fd12::1]', '[fe80::1]', 'nas', 'nas.local', 'pi.home.arpa']) {
        expect(of('http://$h:8001'), Transport.localCleartext, reason: h);
      }
      for (final h in ['books.example.com', '8.8.8.8', '172.32.0.1', '192.169.0.1', '100.128.0.1', '134744072', '0x8080808', '012.0.0.1', '127.0.0.1.evil.com', '[2001:db8::1]', 'fd.example.com', 'user@192.168.1.5']) {
        expect(of('http://$h'), Transport.refused, reason: h);
      }
      expect(of('ftp://nas'), Transport.refused);
    });

    test('typed addresses default to HTTPS', () {
      expect(parseServerUrl('books.example.com').toString(), 'https://books.example.com');
      expect(parseServerUrl('httpbooks.lan:8001')!.scheme, 'https');
      expect(parseServerUrl('HTTP://192.168.1.5:8001')!.scheme, 'http');
      expect(parseServerUrl('ftp://x'), isNull);
      expect(parseServerUrl('https://u:p@host'), isNull);
    });

    Future<_Fake> run(String url, Map<String, String> redirects) async {
      final fake = _Fake(redirects);
      final dio = Dio()..httpClientAdapter = SecureAdapter(fake);
      try {
        await dio.get<dynamic>(url, options: Options(headers: {'Authorization': 'Bearer t', 'Range': 'bytes=5-'}));
      } on DioException catch (e) {
        fake.error = e.error;
      }
      return fake;
    }

    test('a public HTTP address is never contacted', () async {
      final f = await run('http://books.example.com/a', {});
      expect(f.seen, isEmpty);
      expect(f.error, isA<InsecureTransportException>());
    });

    test('HTTPS is not downgraded by a redirect', () async {
      final f = await run('https://a.example/x', {'https://a.example/x': 'http://192.168.1.5/x'});
      expect(f.seen.length, 1);
      expect(f.error, isA<InsecureTransportException>());
    });

    test('redirects work over real sockets with a streamed body', () async {
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      s.listen((r) {
        if (r.uri.path == '/a') {
          r.response.statusCode = 302;
          r.response.headers.set('location', '/b');
        } else {
          r.response.write('${r.headers.value('authorization')} ${r.headers.value('range')}');
        }
        r.response.close();
      });
      final res = await secureDio().get<ResponseBody>('http://127.0.0.1:${s.port}/a',
          options: Options(responseType: ResponseType.stream, headers: {'Authorization': 'Bearer t', 'Range': 'bytes=5-'}));
      expect(await utf8.decoder.bind(res.data!.stream).join(), 'Bearer t bytes=5-');
      await s.close(force: true);
    });

    test('the token stays on its origin, Range travels on', () async {
      final f = await run('https://a.example/x?q=1', {
        'https://a.example/x?q=1': '/y?q=2',
        'https://a.example/y?q=2': 'https://cdn.example/z?sig=1',
      });
      expect(f.error, isNull);
      expect(f.seen.map((r) => r.$1).toList(),
          ['https://a.example/x?q=1', 'https://a.example/y?q=2', 'https://cdn.example/z?sig=1']);
      expect(f.seen.map((r) => r.$2['authorization']).toList(), ['Bearer t', 'Bearer t', null]);
      expect(f.seen.last.$2['range'], 'bytes=5-');
    });
  });
}

/// Records every request; answers a redirect where one is listed, else 200.
class _Fake implements HttpClientAdapter {
  final Map<String, String> redirects;
  final seen = <(String, Map<String, dynamic>)>[];
  Object? error;
  _Fake(this.redirects);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async {
    final url = options.uri.toString();
    seen.add((url, {for (final e in options.headers.entries) e.key.toLowerCase(): e.value}));
    final to = redirects[url];
    return ResponseBody.fromString('{}', to == null ? 200 : 302, headers: {
      if (to != null) 'location': [to],
    });
  }

  @override
  void close({bool force = false}) {}
}
