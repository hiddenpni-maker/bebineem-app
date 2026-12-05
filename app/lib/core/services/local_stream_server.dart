import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Zero-server local HTTP Range media server for sharing a host's local
/// MKV/MP4 file directly with friends on the same Wi-Fi / LAN without
/// sending a single byte through the Railway sync server.
class LocalStreamServer {
  HttpServer? _server;
  String? _filePath;
  String? _token;
  String? _activeUrl;

  bool get isRunning => _server != null && _activeUrl != null;
  String? get activeUrl => _activeUrl;
  String? get sharedFilePath => _filePath;

  static const List<String> _virtualKeywords = [
    'tun',
    'tap',
    'vpn',
    'wireguard',
    'wg',
    'vethernet',
    'wsl',
    'vmware',
    'virtual',
    'vbox',
    'docker',
    'sing-box',
    'clash',
    'nekobox',
    'xray',
    'mihomo',
    'tailscale',
    'zerotier',
    'loopback',
    'meta',
  ];

  Future<String?> startSharing(String filePath) async {
    await stop();
    final file = File(filePath);
    if (!await file.exists()) return null;

    final lanIp = await _detectLocalIpv4();
    if (lanIp == null) return null;

    final server =
        await HttpServer.bind(InternetAddress.anyIPv4, 0, shared: true);
    final token = _randomToken();
    _server = server;
    _filePath = filePath;
    _token = token;
    _activeUrl = 'http://$lanIp:${server.port}/stream?t=$token';

    server.listen((HttpRequest request) async {
      await _handleRequest(request);
    });

    return _activeUrl;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final res = request.response;
      res.headers.set('Access-Control-Allow-Origin', '*');
      res.headers.set('Accept-Ranges', 'bytes');

      if (request.uri.path != '/stream' ||
          request.uri.queryParameters['t'] != _token ||
          _filePath == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final file = File(_filePath!);
      if (!await file.exists()) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final totalLength = await file.length();
      final mime = _guessMimeType(_filePath!);
      res.headers.set(HttpHeaders.contentTypeHeader, mime);

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        final rangeSpec = rangeHeader.substring(6).split(',').first.trim();
        final parts = rangeSpec.split('-');
        final start = int.tryParse(parts[0]) ?? 0;
        final end = (parts.length > 1 && parts[1].isNotEmpty)
            ? (int.tryParse(parts[1]) ?? (totalLength - 1))
            : (totalLength - 1);

        final clampedStart = start.clamp(0, totalLength - 1);
        final clampedEnd = end.clamp(clampedStart, totalLength - 1);
        final chunkLength = clampedEnd - clampedStart + 1;

        res.statusCode = HttpStatus.partialContent;
        res.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $clampedStart-$clampedEnd/$totalLength',
        );
        res.headers.set(HttpHeaders.contentLengthHeader, chunkLength);

        if (request.method == 'HEAD') {
          await res.close();
          return;
        }

        await res.addStream(file.openRead(clampedStart, clampedEnd + 1));
        await res.close();
        return;
      }

      res.statusCode = HttpStatus.ok;
      res.headers.set(HttpHeaders.contentLengthHeader, totalLength);
      if (request.method == 'HEAD') {
        await res.close();
        return;
      }
      await res.addStream(file.openRead());
      await res.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> stop() async {
    final srv = _server;
    _server = null;
    _filePath = null;
    _token = null;
    _activeUrl = null;
    if (srv != null) {
      await srv.close(force: true);
    }
  }

  /// Prioritizes real physical Wi-Fi / Ethernet `192.168.x.x` LAN IPs and
  /// skips VPN TUN/TAP/virtual adapters so phones on the same Wi-Fi can reach it.
  Future<String?> _detectLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );

      String? best192;
      String? best172;
      String? best10;
      String? anyFallback;

      for (final iface in interfaces) {
        final nameLower = iface.name.toLowerCase();
        final isVirtual = _virtualKeywords.any((k) => nameLower.contains(k));
        final isWifiOrEth = nameLower.contains('wi-fi') ||
            nameLower.contains('wifi') ||
            nameLower.contains('wlan') ||
            nameLower.contains('ethernet') ||
            nameLower.contains('eth');

        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('169.254.') || ip.startsWith('127.')) continue;

          if (!isVirtual) {
            if (ip.startsWith('192.168.')) {
              if (isWifiOrEth) return ip;
              best192 ??= ip;
            } else if (ip.startsWith('172.')) {
              best172 ??= ip;
            } else if (ip.startsWith('10.')) {
              best10 ??= ip;
            }
          }
          anyFallback ??= ip;
        }
      }
      return best192 ?? best172 ?? best10 ?? anyFallback;
    } catch (_) {
      return null;
    }
  }

  String _guessMimeType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    return 'application/octet-stream';
  }

  String _randomToken() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rng = Random.secure();
    return List.generate(12, (_) => chars[rng.nextInt(chars.length)]).join();
  }
}
