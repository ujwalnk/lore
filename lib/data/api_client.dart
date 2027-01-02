import 'package:dio/dio.dart';
import '../core/constants.dart';
import '../core/transport.dart';
import 'secure_http.dart';

class ApiClient {
  final String baseUrl;
  final String? token;
  late final Dio dio;

  ApiClient(this.baseUrl, this.token) {
    dio = secureDio(BaseOptions(
      baseUrl: Uri.parse(baseUrl).resolve(kApiPrefix).toString(),
      connectTimeout: const Duration(seconds: 15),
      headers: {if (token != null) 'Authorization': 'Bearer $token'},
    ));
  }

  /// For image and download loaders outside [dio]. Empty when the token must
  /// not be sent to [baseUrl].
  Map<String, String> get authHeaders =>
      token == null || transportFor(Uri.parse(baseUrl)) == Transport.refused
          ? {}
          : {'Authorization': 'Bearer $token'};

  Future<List<Map<String, dynamic>>> listBooks() async {
    final r = await dio.get('/books');
    return (r.data as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> getBook(String uuid) async =>
      ((await dio.get('/books/${Uri.encodeComponent(uuid)}')).data as Map).cast<String, dynamic>();

  Future<List<Map<String, dynamic>>> listStatuses() async =>
      ((await dio.get('/statuses')).data as List).cast<Map<String, dynamic>>();

  Future<void> updateStatus(String bookUuid, String statusUuid) =>
      dio.put('/books/${Uri.encodeComponent(bookUuid)}/status', data: {'status': statusUuid});

  Future<Map<String, dynamic>?> getPosition(String bookUuid) async {
    try {
      final r = await dio.get('/books/${Uri.encodeComponent(bookUuid)}/positions');
      return (r.data as Map?)?.cast<String, dynamic>();
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<void> updatePosition(String bookUuid, Map<String, dynamic> locator, int ts) =>
      dio.post('/books/${Uri.encodeComponent(bookUuid)}/positions', data: {'locator': locator, 'timestamp': ts});

  Future<bool> validate() async {
    try {
      final r = await dio.get('/user', options: Options(validateStatus: (_) => true));
      return r.statusCode != null && r.statusCode! < 400;
    } catch (_) {
      return false;
    }
  }

  String downloadUrl(String bookUuid, String format) =>
      '${dio.options.baseUrl}/books/${Uri.encodeComponent(bookUuid)}/files?format=$format';

  String imageUrl(String sha, int size) => '${dio.options.baseUrl}/images/${Uri.encodeComponent(sha)}?s=$size';

  String legacyCoverUrl(String bookUuid, {bool audio = false, int? w, int? h}) {
    final q = [if (audio) 'audio=true', if (h != null) 'h=$h', if (w != null) 'w=$w'];
    return '${dio.options.baseUrl}/books/${Uri.encodeComponent(bookUuid)}/cover${q.isEmpty ? '' : '?${q.join('&')}'}';
  }

  // ---- auth (static: no token yet)
  static Future<Map<String, dynamic>> exchangeAppToken(String serverUrl, String token) async {
    final r = await secureDio().post(Uri.parse(serverUrl).resolve('$kApiPrefix/token/app').toString(),
        data: {'token': token});
    return (r.data as Map).cast<String, dynamic>();
  }

  static Future<Map<String, dynamic>> exchangeDeviceCode(String serverUrl, String deviceCode) async {
    final url = Uri.parse(serverUrl).resolve('$kApiPrefix/device/token').toString();
    var interval = const Duration(seconds: 1);
    final dio = secureDio();
    for (var i = 0; i < 15; i++) {
      final r = await dio.post(url,
          data: {'device_code': deviceCode},
          options: Options(validateStatus: (_) => true));
      final body = (r.data as Map).cast<String, dynamic>();
      if (r.statusCode == 200) return body;
      final err = body['error'];
      if (err == 'authorization_pending') {
        await Future.delayed(interval);
        continue;
      }
      if (err == 'slow_down') {
        interval += const Duration(seconds: 5);
        await Future.delayed(interval);
        continue;
      }
      throw Exception(body['error_description'] ?? err ?? 'Device sign-in failed');
    }
    throw Exception('Timed out waiting for device authorization');
  }

  static Future<String?> currentUsername(String serverUrl, String token) async {
    final r = await secureDio().get(Uri.parse(serverUrl).resolve('$kApiPrefix/user').toString(),
        options: Options(headers: {'Authorization': 'Bearer $token'}));
    return (r.data as Map)['username'] as String?;
  }
}
