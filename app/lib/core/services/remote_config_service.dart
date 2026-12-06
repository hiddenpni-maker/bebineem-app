import 'dart:convert';
import 'dart:io';

class PlatformDownloadTarget {
  final String url;
  final String fileName;

  const PlatformDownloadTarget({
    required this.url,
    required this.fileName,
  });
}

class RemoteAppConfig {
  final String latestVersion;
  final String minRequiredVersion;
  final List<String> servers;
  final List<String> releaseNotes;
  final PlatformDownloadTarget? android;
  final PlatformDownloadTarget? windows;

  const RemoteAppConfig({
    required this.latestVersion,
    required this.minRequiredVersion,
    required this.servers,
    required this.releaseNotes,
    this.android,
    this.windows,
  });

  PlatformDownloadTarget? get currentPlatformDownload =>
      Platform.isWindows ? windows : android;
}

class RemoteConfigService {
  static const String currentAppVersion = '2.9.4';
  static const String githubLatestReleaseApi =
      'https://api.github.com/repos/hiddenpni-maker/bebineem-app/releases/latest';
  static const String defaultServerUrl =
      'https://bebineem-production.up.railway.app';

  static bool isNewerVersion(String latest, String current) {
    final a = _parse(latest);
    final b = _parse(current);
    for (int i = 0; i < 3; i++) {
      if (a[i] > b[i]) return true;
      if (a[i] < b[i]) return false;
    }
    return false;
  }

  static List<int> _parse(String v) {
    final cleaned = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final parts = cleaned.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts.take(3).toList();
  }

  Future<RemoteAppConfig?> fetchConfig() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(Uri.parse(githubLatestReleaseApi));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'Bebineem-App/$currentAppVersion');
      final res = await req.close().timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;

      final body = await res.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final tag = (json['tag_name'] as String? ?? '').trim();
      if (tag.isEmpty) return null;

      final cleanVersion = tag.replaceFirst(RegExp(r'^[vV]'), '');
      final rawBody = (json['body'] as String? ?? '').trim();
      final notes = rawBody.isNotEmpty
          ? rawBody
              .split('\n')
              .map((l) => l
                  .replaceAll('**', '')
                  .replaceFirst(RegExp(r'^#+\s*'), '')
                  .replaceFirst(RegExp(r'^[-*•]\s*'), '')
                  .trim())
              .where((l) => l.isNotEmpty && !l.startsWith('---'))
              .take(5)
              .toList()
          : <String>['نسخه جدید ببینیم ($tag) آماده نصب است.'];

      final assets = (json['assets'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();

      bool isTrustedDownloadUrl(String rawUrl) {
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || uri.scheme != 'https') return false;
        final h = uri.host.toLowerCase();
        return h == 'github.com' ||
            h == 'objects.githubusercontent.com' ||
            h.endsWith('.githubusercontent.com');
      }

      PlatformDownloadTarget? findAsset(List<RegExp> patterns) {
        for (final p in patterns) {
          for (final a in assets) {
            final name = (a['name'] as String? ?? '');
            final url = (a['browser_download_url'] as String? ?? '');
            if (name.isNotEmpty && isTrustedDownloadUrl(url) && p.hasMatch(name)) {
              return PlatformDownloadTarget(url: url, fileName: name);
            }
          }
        }
        return null;
      }

      final androidTarget = findAsset([
        RegExp(r'arm64-v8a\.apk$', caseSensitive: false),
        RegExp(r'universal\.apk$', caseSensitive: false),
        RegExp(r'\.apk$', caseSensitive: false),
      ]);

      final windowsTarget = findAsset([
        RegExp(r'windows.*\.zip$', caseSensitive: false),
        RegExp(r'\.zip$', caseSensitive: false),
      ]);

      return RemoteAppConfig(
        latestVersion: cleanVersion,
        minRequiredVersion: '2.0.0',
        servers: const [defaultServerUrl],
        releaseNotes: notes,
        android: androidTarget,
        windows: windowsTarget,
      );
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> pickHealthyServer(List<String> servers) async {
    for (final url in servers) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 4);
      try {
        final req = await client.getUrl(Uri.parse('$url/health'));
        final res = await req.close().timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          return url;
        }
      } catch (_) {
        // try next
      } finally {
        client.close(force: true);
      }
    }
    return servers.isNotEmpty ? servers.first : null;
  }
}
