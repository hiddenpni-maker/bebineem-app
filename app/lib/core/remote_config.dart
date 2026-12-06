/// Central, test-friendly configuration. No secrets here.
class RemoteConfig {
  static const String serverUrl = 'https://bebineem-production.up.railway.app';
  static const String githubRepo = 'hiddenpni-maker/bebineem-app';
  static const String telegramUrl = 'https://t.me/otaqe_pni';
  static const String webAppUrl = 'https://hiddenpni-maker.github.io/bebineem-app/';

  /// Must match pubspec version (3.0.0+12) or the updater misbehaves.
  static const String appVersion = '3.0.0';

  static String get releasesApi =>
      'https://api.github.com/repos/$githubRepo/releases/latest';

  /// Only HTTPS GitHub hosts may be downloaded from.
  static const Set<String> _allowedHosts = {
    'github.com',
    'www.github.com',
    'api.github.com',
  };

  static bool isAllowedDownloadUrl(String url) {
    final Uri? u = Uri.tryParse(url.trim());
    if (u == null) return false;
    if (u.scheme != 'https') return false;
    final String host = u.host.toLowerCase();
    if (_allowedHosts.contains(host)) return true;
    return host == 'githubusercontent.com' || host.endsWith('.githubusercontent.com');
  }

  /// Compares semantic versions. Returns true when [remote] is newer than [local].
  static bool isNewer(String remote, String local) {
    List<int> parse(String v) {
      final String cleaned = v.trim().replaceAll(RegExp(r'^[vV]'), '').split('+').first;
      final List<int> parts = cleaned
          .split('.')
          .map((String p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
          .toList();
      while (parts.length < 3) {
        parts.add(0);
      }
      return parts.sublist(0, 3);
    }

    final List<int> r = parse(remote);
    final List<int> l = parse(local);
    for (int i = 0; i < 3; i++) {
      if (r[i] > l[i]) return true;
      if (r[i] < l[i]) return false;
    }
    return false;
  }

  /// Strips Markdown decoration from GitHub release notes.
  static String cleanReleaseNotes(String raw) {
    final List<String> lines = raw.replaceAll('\r', '').split('\n');
    final List<String> out = <String>[];
    for (String line in lines) {
      line = line.replaceAll(RegExp(r'^#{1,6}\s*'), '');
      line = line.replaceAll('**', '').replaceAll('__', '');
      line = line.replaceAll(RegExp(r'^\s*[-*]\s+'), '• ');
      line = line.replaceAll(RegExp(r'`{1,3}'), '');
      line = line.replaceAllMapped(
        RegExp(r'\[([^\]]+)\]\([^)]+\)'),
        (Match m) => m.group(1) ?? '',
      );
      out.add(line.trimRight());
    }
    return out.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }
}