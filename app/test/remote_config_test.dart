import 'package:bebineem/core/services/remote_config_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RemoteConfigService', () {
    test('compares semantic versions accurately', () {
      expect(RemoteConfigService.isNewerVersion('2.7.0', '2.6.0'), isTrue);
      expect(RemoteConfigService.isNewerVersion('v2.7.1', '2.7.0'), isTrue);
      expect(RemoteConfigService.isNewerVersion('3.0.0', '2.9.9'), isTrue);
      expect(RemoteConfigService.isNewerVersion('2.7.0', '2.7.0'), isFalse);
      expect(RemoteConfigService.isNewerVersion('2.6.9', '2.7.0'), isFalse);
    });

    test('currentAppVersion is valid semver', () {
      expect(
        RegExp(r'^\d+\.\d+\.\d+$').hasMatch(RemoteConfigService.currentAppVersion),
        isTrue,
      );
    });
  });
}
