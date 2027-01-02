import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../core/transport.dart';

class InsecureTransportException implements Exception {
  final String host;
  InsecureTransportException(this.host);
  @override
  String toString() => 'HTTPS is required for $host (plain HTTP is only allowed on a private network)';
}

/// A Dio whose every request, redirects included, obeys [transportFor].
Dio secureDio([BaseOptions? options]) => Dio(options)..httpClientAdapter = SecureAdapter();

/// Follows redirects itself so that each hop is checked before anything is sent.
class SecureAdapter implements HttpClientAdapter {
  final HttpClientAdapter _inner;
  SecureAdapter([HttpClientAdapter? inner]) : _inner = inner ?? IOHttpClientAdapter();

  static const _redirects = {301, 302, 303, 307, 308};
  static const _credentials = {'authorization', 'cookie', 'proxy-authorization'};

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    var request = options;
    var body = requestStream;
    for (var hop = 0; hop <= 5; hop++) {
      final uri = request.uri;
      if (transportFor(uri) == Transport.refused) throw InsecureTransportException(uri.host);
      request.followRedirects = false;
      final response = await _inner.fetch(request, body, cancelFuture);
      final location = response.headers['location']?.first;
      final method = request.method.toUpperCase();
      // Like dart:io, only GET / HEAD are followed: a body is never re-sent.
      if (!_redirects.contains(response.statusCode) || location == null || (method != 'GET' && method != 'HEAD')) {
        return response;
      }
      await response.stream.drain<void>();
      final next = uri.resolve(location);
      if (uri.scheme == 'https' && next.scheme != 'https') throw InsecureTransportException(next.host);
      final sameOrigin = next.scheme == uri.scheme && next.host == uri.host && next.port == uri.port;
      request = request.copyWith(
        baseUrl: '',
        path: next.toString(),
        queryParameters: <String, dynamic>{},
        headers: {
          for (final e in request.headers.entries)
            if (sameOrigin || !_credentials.contains(e.key.toLowerCase())) e.key: e.value,
        },
      );
      body = null;
    }
    throw Exception('Too many redirects');
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}
