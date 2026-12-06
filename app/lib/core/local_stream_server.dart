import 'dart:io';

/// Serves one local video file over the Wi-Fi LAN with HTTP Range support,
/// so phones on the same network can play the host file without uploading it.
class LocalStreamServer {
  HttpServer? _server;
  File? _file;
  String? _url;

  String? get url => _url;
  bool get running => _server != null;

  Future<String?> start(File file, {int port = 8787}) async {
    await stop();
    _file = file;
    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
    } on SocketException {
      return null;
    }
    _server!.listen(_handle, onError: (_) {});
    final String ip = await _lanIp() ?? '127.0.0.1';
    _url = 'http://$ip:$port/video';
    return _url;
  }

  /// Prefers a real home Wi-Fi address; VPN, WSL and VirtualBox adapters last.
  Future<String?> _lanIp() async {
    try {
      final List<NetworkInterface> ifs = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final List<String> all = <String>[];
      for (final NetworkInterface i in ifs) {
        for (final InternetAddress a in i.addresses) {
          if (!a.isLoopback) all.add(a.address);
        }
      }
      for (final String a in all) {
        if (a.startsWith('192.168.')) return a;
      }
      for (final String a in all) {
        if (a.startsWith('10.') && !a.startsWith('10.0.2.')) return a;
      }
      for (final String a in all) {
        if (a.startsWith('172.')) {
          final int second = int.tryParse(a.split('.')[1]) ?? 0;
          if (second >= 16 && second <= 31) return a;
        }
      }
      return all.isEmpty ? null : all.first;
    } catch (_) {}
    return null;
  }

  Future<void> _handle(HttpRequest req) async {
    final File? f = _file;
    if (f == null || !await f.exists()) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      return;
    }
    final int length = await f.length();
    if (length <= 0) {
      req.response.statusCode = HttpStatus.noContent;
      req.response.contentLength = 0;
      try {
        await req.response.close();
      } catch (_) {}
      return;
    }

    final String? range = req.headers.value(HttpHeaders.rangeHeader);
    int start = 0;
    int end = length - 1;
    if (range != null && range.startsWith('bytes=')) {
      final List<String> parts = range.substring(6).split('-');
      start = int.tryParse(parts[0]) ?? 0;
      if (parts.length > 1 && parts[1].isNotEmpty) {
        end = int.tryParse(parts[1]) ?? end;
      }
      if (start < 0 || start >= length) start = 0;
      if (end >= length || end < start) end = length - 1;
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers
          .set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$length');
    }
    req.response.headers
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.contentTypeHeader, _contentTypeFor(f.path))
      ..set('X-Content-Type-Options', 'nosniff');
    req.response.contentLength = end - start + 1;
    if (req.method.toUpperCase() != 'HEAD') {
      try {
        await req.response.addStream(f.openRead(start, end + 1));
      } catch (_) {}
    }
    try {
      await req.response.close();
    } catch (_) {}
  }

  static String _contentTypeFor(String path) {
    final String lower = path.toLowerCase();
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.m4v')) return 'video/x-m4v';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    return 'video/mp4';
  }

  Future<void> stop() async {
    final HttpServer? s = _server;
    _server = null;
    _url = null;
    _file = null;
    if (s != null) {
      await s.close(force: true);
    }
  }
}