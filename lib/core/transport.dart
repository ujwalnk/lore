/// Which server addresses may receive a sign-in or an access token.
library;

import 'dart:io' show InternetAddress, InternetAddressType;

enum Transport {
  /// HTTPS.
  secure,

  /// Plain HTTP to this device or a private network: allowed once the person
  /// has been told it is unencrypted.
  localCleartext,

  /// Everything else, including plain HTTP to a public host.
  refused,
}

Transport transportFor(Uri u) {
  if (u.host.isEmpty || u.userInfo.isNotEmpty) return Transport.refused;
  if (u.scheme == 'https') return Transport.secure;
  if (u.scheme == 'http' && isLocalHost(u.host)) return Transport.localCleartext;
  return Transport.refused;
}

final _ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
// Shorthand, hex and plain-integer spellings of an IPv4 address.
final _numericHost = RegExp(r'^(0x[0-9a-f]*|\d+)(\.(0x[0-9a-f]*|\d+))*$');
const _localSuffixes = ['.localhost', '.local', '.lan', '.home', '.home.arpa', '.internal'];

/// Judged from the written host alone (no DNS lookup).
bool isLocalHost(String host) {
  var h = host.toLowerCase();
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h.isEmpty) return false;

  if (h.contains(':')) {
    final a = InternetAddress.tryParse(h);
    if (a == null || a.type != InternetAddressType.IPv6) return false;
    final b = a.rawAddress;
    final loopback = b.take(15).every((x) => x == 0) && b[15] == 1;
    final uniqueLocal = (b[0] & 0xfe) == 0xfc;
    final linkLocal = b[0] == 0xfe && (b[1] & 0xc0) == 0x80;
    return loopback || uniqueLocal || linkLocal;
  }

  final m = _ipv4.firstMatch(h);
  if (m != null) {
    final parts = [for (var i = 1; i <= 4; i++) m.group(i)!];
    // A leading zero can be read as octal, i.e. as a different address.
    if (parts.any((s) => s.length > 1 && s.startsWith('0'))) return false;
    final o = parts.map(int.parse).toList();
    if (o.any((x) => x > 255)) return false;
    return o[0] == 10 ||
        o[0] == 127 ||
        (o[0] == 192 && o[1] == 168) ||
        (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
        (o[0] == 169 && o[1] == 254) ||
        (o[0] == 100 && o[1] >= 64 && o[1] <= 127); // Tailscale / CGNAT
  }
  if (_numericHost.hasMatch(h)) return false;

  return h == 'localhost' || !h.contains('.') || _localSuffixes.any(h.endsWith);
}

final _hasScheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*://');

/// What the person typed, as a URL (HTTPS when no scheme is given), or null
/// when it is not a usable http(s) address.
Uri? parseServerUrl(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return null;
  final u = Uri.tryParse(_hasScheme.hasMatch(s) ? s : 'https://$s');
  if (u == null || (u.scheme != 'http' && u.scheme != 'https')) return null;
  if (u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  return u;
}
