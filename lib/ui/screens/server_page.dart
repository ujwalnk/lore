import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:go_router/go_router.dart';
import 'package:jwt_decoder/jwt_decoder.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/constants.dart';
import '../../data/api_client.dart';
import '../../providers/providers.dart';

class ServerPage extends ConsumerStatefulWidget {
  final String? serverUuid; // set when re-logging in to an existing server
  const ServerPage({super.key, this.serverUuid});
  @override
  ConsumerState<ServerPage> createState() => _ServerPageState();
}

class _ServerPageState extends ConsumerState<ServerPage> {
  final _url = TextEditingController();
  bool _scanning = false, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.serverUuid != null) {
      final s = ref.read(serversProvider).where((e) => e.uuid == widget.serverUuid).firstOrNull;
      _url.text = s?.baseUrl ?? '';
    }
  }

  void _fail(String m) {
    log.e(m);
    if (mounted) setState(() => _error = m);
  }

  Future<void> _login() async {
    final raw = _url.text.trim();
    if (raw.isEmpty) return _fail('Enter your server URL');
    final serverUrl = raw.startsWith('http') ? raw : 'https://$raw';
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final authUrl = Uri.parse(serverUrl).resolve('$kApiPrefix/token/app').toString();
      final result = await FlutterWebAuth2.authenticate(url: authUrl, callbackUrlScheme: kAppScheme);
      final token = Uri.parse(result).queryParameters['token'];
      if (token == null) return _fail('Server did not return an auth token');
      final username = JwtDecoder.decode(token)['sub'] as String?;
      if (username == null) return _fail('Auth token is missing username');
      final session = await ApiClient.exchangeAppToken(serverUrl, token);
      await ref.read(serversProvider.notifier).saveSession(serverUrl, session['access_token'] as String,
          username: username, existingUuid: widget.serverUuid);
      if (mounted) context.go('/settings');
    } catch (e) {
      _fail('Failed to log in: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onScan(BarcodeCapture cap) async {
    if (_busy) return;
    final data = cap.barcodes.firstOrNull?.rawValue;
    if (data == null) return;
    setState(() => _busy = true);
    try {
      final u = Uri.parse(data);
      final code = u.queryParameters['device_code'];
      if (code == null) throw Exception('QR code is missing a device_code');
      final base = Uri.parse(u.origin).resolve('/').toString();
      _url.text = base;
      final token = await ApiClient.exchangeDeviceCode(base, code);
      final access = token['access_token'] as String;
      final username = await ApiClient.currentUsername(base, access);
      if (username == null) throw Exception('Signed in, but the server did not return a username');
      await ref.read(serversProvider.notifier).saveSession(base, access, username: username);
      if (mounted) context.go('/settings');
    } catch (e) {
      _fail('QR sign-in failed: $e');
      setState(() => _scanning = false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Server')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        const Text('Server url'),
        const SizedBox(height: 8),
        TextField(controller: _url, keyboardType: TextInputType.url, autocorrect: false, textInputAction: TextInputAction.done, onSubmitted: (_) => _login()),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : _login, child: _busy ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Login')),
        const SizedBox(height: 8),
        TextButton.icon(onPressed: () => setState(() => _scanning = !_scanning), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Add server with QR')),
        if (_scanning) ...[
          const Text('Scan the QR code from your server’s /device/start page.'),
          const SizedBox(height: 8),
          SizedBox(height: 300, child: ClipRRect(borderRadius: BorderRadius.circular(12), child: MobileScanner(onDetect: _onScan))),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ]),
    );
  }
}
