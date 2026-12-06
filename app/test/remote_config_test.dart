import 'package:bebineem/core/remote_config.dart';
import 'package:bebineem/core/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteConfig download allowlist', () {
    test('accepts github.com and githubusercontent over https', () {
      expect(
        RemoteConfig.isAllowedDownloadUrl(
            'https://github.com/hiddenpni-maker/bebineem-app/releases/download/v1/a.apk'),
        isTrue,
      );
      expect(
        RemoteConfig.isAllowedDownloadUrl('https://objects.githubusercontent.com/x/y.zip'),
        isTrue,
      );
    });

    test('rejects http, other hosts and lookalike domains', () {
      expect(RemoteConfig.isAllowedDownloadUrl('http://github.com/a.apk'), isFalse);
      expect(RemoteConfig.isAllowedDownloadUrl('https://evil.com/a.apk'), isFalse);
      expect(
          RemoteConfig.isAllowedDownloadUrl('https://github.com.evil.com/a.apk'), isFalse);
      expect(RemoteConfig.isAllowedDownloadUrl('https://notgithubusercontent.com/a.apk'),
          isFalse);
      expect(RemoteConfig.isAllowedDownloadUrl('not a url at all'), isFalse);
    });
  });

  group('RemoteConfig.isNewer', () {
    test('compares semantic versions with and without v prefix', () {
      expect(RemoteConfig.isNewer('v3.0.1', '3.0.0'), isTrue);
      expect(RemoteConfig.isNewer('v1.2.0', '1.10.0'), isFalse);
      expect(RemoteConfig.isNewer('3.0.0', '3.0.0'), isFalse);
      expect(RemoteConfig.isNewer('v4.0.0', 'v3.9.9'), isTrue);
      expect(RemoteConfig.isNewer('v3.0.0+5', '3.0.0'), isFalse);
    });

    test('the shipped v2.9.3 release must NOT look newer than 3.0.0', () {
      expect(RemoteConfig.isNewer('v2.9.3', RemoteConfig.appVersion), isFalse);
    });
  });

  group('RemoteConfig.cleanReleaseNotes', () {
    test('strips markdown bold, headings, bullets and links', () {
      const String raw = '## عنوان\n**پررنگ**\n- مورد اول\n[لینک](https://x.com)\n`code`';
      final String out = RemoteConfig.cleanReleaseNotes(raw);
      expect(out.contains('**'), isFalse);
      expect(out.contains('##'), isFalse);
      expect(out.contains('https://x.com'), isFalse);
      expect(out.contains('عنوان'), isTrue);
      expect(out.contains('• مورد اول'), isTrue);
      expect(out.contains('لینک'), isTrue);
    });
  });

  group('RemoteConfig endpoints', () {
    test('releases API points at the right repo', () {
      expect(RemoteConfig.releasesApi,
          'https://api.github.com/repos/hiddenpni-maker/bebineem-app/releases/latest');
      expect(RemoteConfig.serverUrl.startsWith('https://'), isTrue);
      expect(RemoteConfig.appVersion, '3.0.0');
    });
  });

  group('FoxUpdater.isStaleUpdateArtifact', () {
    test('cleans installed or older update binaries without touching newer pending downloads', () {
      expect(FoxUpdater.isStaleUpdateArtifact('Bebineem-v2.9.3-universal.apk', '3.0.0'), isTrue);
      expect(FoxUpdater.isStaleUpdateArtifact('Bebineem-v3.0.0-universal.apk.part', '3.0.0'), isTrue);
      expect(FoxUpdater.isStaleUpdateArtifact('Bebineem-v3.0.0-Windows-x64.zip', '3.0.0'), isTrue);
      expect(FoxUpdater.isStaleUpdateArtifact('Bebineem-v3.0.1-universal.apk', '3.0.0'), isFalse);
      expect(FoxUpdater.isStaleUpdateArtifact('Bebineem-v3.0.1-Windows-x64.zip.part', '3.0.0'), isFalse);
      expect(FoxUpdater.isStaleUpdateArtifact('user_settings.json', '3.0.0'), isFalse);
    });
  });
}