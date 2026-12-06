import 'dart:convert';
import 'dart:typed_data';

class SubtitleCue {
  const SubtitleCue(this.startMs, this.endMs, this.text);
  final int startMs;
  final int endMs;
  final String text;
}

/// Decodes and repairs Persian SRT files (UTF-8, UTF-16, Windows-1256).
class PersianSrtFixer {
  static const Map<int, int> _cp1256 = <int, int>{
    0x81: 0x067E, 0x8A: 0x0679, 0x8D: 0x0686, 0x8E: 0x0698, 0x8F: 0x0688,
    0x90: 0x06AF, 0x9A: 0x0691, 0x9D: 0x200C, 0x9E: 0x200D, 0x9F: 0x06BA,
    0xA1: 0x060C, 0xAA: 0x06BE, 0xBA: 0x061B, 0xBF: 0x061F, 0xC1: 0x0621,
    0xC2: 0x0622, 0xC3: 0x0623, 0xC4: 0x0624, 0xC5: 0x0625, 0xC6: 0x0626,
    0xC7: 0x0627, 0xC8: 0x0628, 0xC9: 0x0629, 0xCA: 0x062A, 0xCB: 0x062B,
    0xCC: 0x062C, 0xCD: 0x062D, 0xCE: 0x062E, 0xCF: 0x062F, 0xD0: 0x0630,
    0xD1: 0x0631, 0xD2: 0x0632, 0xD3: 0x0633, 0xD4: 0x0634, 0xD5: 0x0635,
    0xD6: 0x0636, 0xD8: 0x0637, 0xD9: 0x0638, 0xDA: 0x0639, 0xDB: 0x063A,
    0xDC: 0x0640, 0xDD: 0x0641, 0xDE: 0x0642, 0xDF: 0x0643, 0xE1: 0x0644,
    0xE3: 0x0645, 0xE4: 0x0646, 0xE5: 0x0647, 0xE6: 0x0648, 0xEC: 0x0649,
    0xED: 0x064A,
  };

  /// Best-effort decode of raw subtitle bytes.
  static String decodeBytes(Uint8List bytes) {
    if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
      return fixText(utf8.decode(bytes.sublist(3), allowMalformed: true));
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return fixText(_decodeUtf16(bytes.sublist(2), littleEndian: true));
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return fixText(_decodeUtf16(bytes.sublist(2), littleEndian: false));
    }
    try {
      return fixText(const Utf8Decoder(allowMalformed: false).convert(bytes));
    } catch (_) {
      return fixText(_decodeCp1256(bytes));
    }
  }

  static String _decodeUtf16(Uint8List b, {required bool littleEndian}) {
    final List<int> units = <int>[];
    for (int i = 0; i + 1 < b.length; i += 2) {
      units.add(littleEndian ? (b[i + 1] << 8) | b[i] : (b[i] << 8) | b[i + 1]);
    }
    return String.fromCharCodes(units);
  }

  static String _decodeCp1256(Uint8List b) {
    final StringBuffer sb = StringBuffer();
    for (final int c in b) {
      if (c < 0x80) {
        sb.writeCharCode(c);
      } else {
        sb.writeCharCode(_cp1256[c] ?? 0x20);
      }
    }
    return sb.toString();
  }

  /// Arabic -> Persian letters, Arabic-Indic digits -> Persian, tidy whitespace.
  static String fixText(String input) {
    String s = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    s = s.replaceAll('\u064A', '\u06CC'); // ARABIC YEH -> FARSI YEH
    s = s.replaceAll('\u0649', '\u06CC'); // ALEF MAKSURA -> FARSI YEH
    s = s.replaceAll('\u0643', '\u06A9'); // ARABIC KAF -> KEHEH
    s = s.replaceAll('\u06C0', '\u0647'); // HEH WITH YEH ABOVE -> HEH
    s = s.replaceAll('\u0640', ''); // TATWEEL
    for (int i = 0; i <= 9; i++) {
      s = s.replaceAll(String.fromCharCode(0x0660 + i), String.fromCharCode(0x06F0 + i));
    }
    s = s.replaceAll(RegExp(r'<[^>]+>'), '');
    s = s.replaceAll(RegExp(r'\u200f{2,}'), '\u200f');
    s = s.replaceAll(RegExp(r'[ \t]{2,}'), ' ');
    return s;
  }

  /// True when the line is mostly Persian/Arabic and needs an RTL mark.
  static bool isRtl(String line) {
    int rtl = 0;
    int ltr = 0;
    for (final int c in line.runes) {
      if (c >= 0x0600 && c <= 0x06FF) {
        rtl++;
      } else if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
        ltr++;
      }
    }
    return rtl > ltr;
  }

  static String withRtlMark(String line) =>
      isRtl(line) && !line.startsWith('\u200f') ? '\u200f$line' : line;

  static final RegExp _timeRe = RegExp(
    r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})',
  );

  static List<SubtitleCue> parse(String srt, {int offsetMs = 0}) {
    final String text = fixText(srt);
    final List<SubtitleCue> cues = <SubtitleCue>[];
    for (final String block in text.split(RegExp(r'\n{2,}'))) {
      final Match? m = _timeRe.firstMatch(block);
      if (m == null) continue;
      int ms(int a, int b, int c, int d) =>
          (int.parse(m.group(a)!) * 3600 +
                  int.parse(m.group(b)!) * 60 +
                  int.parse(m.group(c)!)) *
              1000 +
          int.parse(m.group(d)!.padRight(3, '0'));
      final int start = ms(1, 2, 3, 4) + offsetMs;
      final int end = ms(5, 6, 7, 8) + offsetMs;
      final List<String> lines = block.split('\n');
      final int idx = lines.indexWhere((String l) => _timeRe.hasMatch(l));
      final String body = lines.sublist(idx + 1).map(withRtlMark).join('\n').trim();
      if (body.isNotEmpty) cues.add(SubtitleCue(start, end, body));
    }
    cues.sort((SubtitleCue a, SubtitleCue b) => a.startMs.compareTo(b.startMs));
    return cues;
  }

  static String? cueAt(List<SubtitleCue> cues, int positionMs) {
    for (final SubtitleCue c in cues) {
      if (positionMs >= c.startMs && positionMs <= c.endMs) return c.text;
      if (c.startMs > positionMs) break;
    }
    return null;
  }
}