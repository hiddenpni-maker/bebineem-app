import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

enum UpdateDownloadStatus {
  idle,
  downloading,
  paused,
  completed,
  error,
}

class ResumableUpdaterService extends ChangeNotifier {
  UpdateDownloadStatus _status = UpdateDownloadStatus.idle;
  int _downloadedBytes = 0;
  int _totalBytes = 0;
  double _speedBytesPerSec = 0;
  bool _wasResumed = false;
  String? _errorMessage;
  File? _completedFile;

  HttpClient? _activeClient;
  bool _pausedByUser = false;

  UpdateDownloadStatus get status => _status;
  int get downloadedBytes => _downloadedBytes;
  int get totalBytes => _totalBytes;
  double get speedBytesPerSec => _speedBytesPerSec;
  bool get wasResumed => _wasResumed;
  String? get errorMessage => _errorMessage;
  double get progress =>
      _totalBytes > 0 ? (_downloadedBytes / _totalBytes).clamp(0.0, 1.0) : 0.0;

  Future<File> _resolveFile(String version, String fileName) async {
    final dir = await getApplicationDocumentsDirectory();
    final safeName = fileName.trim().isNotEmpty
        ? fileName.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        : (Platform.isWindows
            ? 'Bebineem-v$version-Windows-x64.zip'
            : 'Bebineem-v$version-Android.apk');
    return File('${dir.path}${Platform.pathSeparator}$safeName');
  }

  Future<int> inspectExistingProgress({
    required String version,
    required String fileName,
  }) async {
    final file = await _resolveFile(version, fileName);
    if (await file.exists()) {
      final len = await file.length();
      _downloadedBytes = len;
      _wasResumed = len > 0;
      notifyListeners();
      return len;
    }
    return 0;
  }

  void pauseDownload() {
    _pausedByUser = true;
    _activeClient?.close(force: true);
    _status = UpdateDownloadStatus.paused;
    _speedBytesPerSec = 0;
    notifyListeners();
  }

  Future<void> startOrResumeDownload({
    required String url,
    required String version,
    required String fileName,
  }) async {
    if (_status == UpdateDownloadStatus.downloading) return;
    _pausedByUser = false;
    _errorMessage = null;
    _status = UpdateDownloadStatus.downloading;
    notifyListeners();

    final targetFile = await _resolveFile(version, fileName);
    int existingBytes = await targetFile.exists() ? await targetFile.length() : 0;

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _activeClient = client;

    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'Bebineem-Updater/2.6.0');
      if (existingBytes > 0) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }
      final res = await req.close();

      if (res.statusCode == 416) {
        _downloadedBytes = existingBytes;
        _totalBytes = existingBytes;
        _completedFile = targetFile;
        _status = UpdateDownloadStatus.completed;
        _speedBytesPerSec = 0;
        notifyListeners();
        return;
      }

      if (res.statusCode != 200 && res.statusCode != 206) {
        throw HttpException('HTTP ${res.statusCode}');
      }

      final resumed = res.statusCode == 206;
      if (!resumed) {
        existingBytes = 0;
      }
      _wasResumed = resumed && existingBytes > 0;

      final contentLength = res.contentLength;
      _totalBytes = contentLength > 0 ? existingBytes + contentLength : 0;
      _downloadedBytes = existingBytes;
      notifyListeners();

      final sink = targetFile.openWrite(
        mode: resumed ? FileMode.append : FileMode.write,
      );

      int windowBytes = 0;
      DateTime lastTick = DateTime.now();

      try {
        await for (final chunk in res) {
          if (_pausedByUser) {
            await sink.flush();
            return;
          }
          sink.add(chunk);
          _downloadedBytes += chunk.length;
          windowBytes += chunk.length;

          final now = DateTime.now();
          final elapsedMs = now.difference(lastTick).inMilliseconds;
          if (elapsedMs >= 180) {
            _speedBytesPerSec = windowBytes / (elapsedMs / 1000.0);
            windowBytes = 0;
            lastTick = now;
            notifyListeners();
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (_pausedByUser) return;

      _completedFile = targetFile;
      if (_totalBytes <= 0) _totalBytes = _downloadedBytes;
      _speedBytesPerSec = 0;
      _status = UpdateDownloadStatus.completed;
      notifyListeners();
    } catch (e) {
      if (!_pausedByUser) {
        _status = UpdateDownloadStatus.error;
        _errorMessage = 'خطا در دانلود آپدیت (ادامه دانلود حفظ شد). دوباره تلاش کن.';
        _speedBytesPerSec = 0;
        notifyListeners();
      }
    } finally {
      client.close(force: true);
      _activeClient = null;
    }
  }

  Future<String?> launchInstaller() async {
    final file = _completedFile;
    if (file == null || !await file.exists()) {
      return 'فایل آپدیت پیدا نشد.';
    }
    try {
      if (Platform.isWindows) {
        if (file.path.toLowerCase().endsWith('.zip')) {
          await Process.start('explorer.exe', ['/select,', file.path]);
          return 'فایل نسخه جدید در پوشه باز شد — از حالت فشرده خارج کن و اجرا کن!';
        }
        await Process.start(file.path, const [], mode: ProcessStartMode.detached);
        return null;
      }
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) {
        return result.message;
      }
      return null;
    } catch (e) {
      return 'اجرای فایل نصب ممکن نشد: $e';
    }
  }

  @override
  void dispose() {
    _pausedByUser = true;
    _activeClient?.close(force: true);
    super.dispose();
  }
}
