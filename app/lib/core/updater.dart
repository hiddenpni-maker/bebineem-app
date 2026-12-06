import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'remote_config.dart';

class UpdateInfo {
  const UpdateInfo({
    required this.tag,
    required this.notes,
    required this.downloadUrl,
    required this.fileName,
    required this.sizeBytes,
  });
  final String tag;
  final String notes;
  final String downloadUrl;
  final String fileName;
  final int sizeBytes;
}

/// Discord-style updater: checks GitHub Releases, downloads resumably,
/// and only ever touches allow-listed HTTPS GitHub hosts.
class FoxUpdater {
  final http.Client _client = http.Client();

  Future<UpdateInfo?> check() async {
    try {
      final http.Response r = await _client
          .get(Uri.parse(RemoteConfig.releasesApi),
              headers: <String, String>{'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 12));
      if (r.statusCode != 200) return null;
      final Map<String, dynamic> j =
          jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      final String tag = '${j['tag_name'] ?? ''}';
      if (tag.isEmpty || !RemoteConfig.isNewer(tag, RemoteConfig.appVersion)) {
        return null;
      }
      final List<dynamic> assets = j['assets'] as List<dynamic>? ?? <dynamic>[];
      final RegExp want = Platform.isWindows
          ? RegExp(r'Windows.*x64.*\.zip$', caseSensitive: false)
          : RegExp(r'universal.*\.apk$', caseSensitive: false);
      Map<String, dynamic>? pick;
      for (final dynamic a in assets) {
        final Map<String, dynamic> m = Map<String, dynamic>.from(a as Map);
        if (want.hasMatch('${m['name']}')) {
          pick = m;
          break;
        }
      }
      if (pick == null) return null;
      final String url = '${pick['browser_download_url']}';
      if (!RemoteConfig.isAllowedDownloadUrl(url)) return null;
      return UpdateInfo(
        tag: tag,
        notes: RemoteConfig.cleanReleaseNotes('${j['body'] ?? ''}'),
        downloadUrl: url,
        fileName: '${pick['name']}',
        sizeBytes: pick['size'] is int ? pick['size'] as int : 0,
      );
    } catch (_) {
      return null;
    }
  }

  /// Resumable download. Returns the finished file, or null on failure.
  Future<File?> download(
    UpdateInfo info, {
    required void Function(double progress) onProgress,
    required bool Function() isCancelled,
  }) async {
    if (!RemoteConfig.isAllowedDownloadUrl(info.downloadUrl)) return null;
    try {
      final Directory dir = await getApplicationSupportDirectory();
      final File part = File('${dir.path}${Platform.pathSeparator}${info.fileName}.part');
      final File out = File('${dir.path}${Platform.pathSeparator}${info.fileName}');
      if (await out.exists()) await out.delete();

      int have = await part.exists() ? await part.length() : 0;
      if (info.sizeBytes > 0 && have >= info.sizeBytes) have = 0;

      final http.Request req = http.Request('GET', Uri.parse(info.downloadUrl));
      if (have > 0) req.headers['Range'] = 'bytes=$have-';
      final http.StreamedResponse res =
          await _client.send(req).timeout(const Duration(seconds: 30));

      if (res.statusCode == 200 && have > 0) {
        have = 0; // server ignored Range; restart
        if (await part.exists()) await part.delete();
      } else if (res.statusCode != 200 && res.statusCode != 206) {
        return null;
      }

      final int total = (res.contentLength ?? 0) + have;
      final IOSink sink =
          part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
      int received = have;
      try {
        await for (final List<int> chunk in res.stream) {
          if (isCancelled()) {
            await sink.flush();
            await sink.close();
            return null;
          }
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress(received / total);
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      if (total > 0 && received < total) return null;
      await part.rename(out.path);
      onProgress(1.0);
      return out;
    } catch (_) {
      return null;
    }
  }

  static bool isStaleUpdateArtifact(String fileName, String currentVersion) {
    final String lower = fileName.toLowerCase();
    if (!lower.startsWith('bebineem-')) return false;
    final bool knownExt =
        lower.endsWith('.apk') || lower.endsWith('.zip') || lower.endsWith('.part');
    if (!knownExt) return false;
    final RegExpMatch? m = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(fileName);
    if (m == null) return false;
    final String artifactVer = m.group(1)!;
    return !RemoteConfig.isNewer(artifactVer, currentVersion);
  }

  Future<void> cleanupStaleUpdates() async {
    try {
      final Directory dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) return;
      await for (final FileSystemEntity entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final String name = entity.uri.pathSegments.last;
        if (isStaleUpdateArtifact(name, RemoteConfig.appVersion)) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  void dispose() => _client.close();
}