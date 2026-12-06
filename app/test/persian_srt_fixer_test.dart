import 'dart:convert';
import 'dart:typed_data';

import 'package:bebineem/core/persian_srt_fixer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PersianSrtFixer', () {
    test('converts Arabic Yeh and Kaf to Persian forms', () {
      expect(PersianSrtFixer.fixText('\u064A\u0643'), '\u06CC\u06A9');
    });

    test('converts Arabic-Indic digits to Persian digits', () {
      expect(PersianSrtFixer.fixText('\u0660\u0669'), '\u06F0\u06F9');
    });

    test('strips html tags and tatweel', () {
      expect(PersianSrtFixer.fixText('<i>\u0640سلام</i>'), 'سلام');
    });

    test('detects RTL lines and adds the mark once', () {
      expect(PersianSrtFixer.isRtl('سلام دنیا'), isTrue);
      expect(PersianSrtFixer.isRtl('hello world'), isFalse);
      final String once = PersianSrtFixer.withRtlMark('سلام');
      expect(PersianSrtFixer.withRtlMark(once), once);
    });

    test('parses cues with comma and dot milliseconds', () {
      const String srt = '''
1
00:00:01,000 --> 00:00:03,500
سلام دوستان

2
00:00:04.000 --> 00:00:05,000
خوش آمدید
''';
      final List<SubtitleCue> cues = PersianSrtFixer.parse(srt);
      expect(cues.length, 2);
      expect(cues[0].startMs, 1000);
      expect(cues[0].endMs, 3500);
      expect(cues[1].startMs, 4000);
      expect(cues[0].text.contains('سلام'), isTrue);
    });

    test('applies a positive and negative offset', () {
      const String srt = '1\n00:00:10,000 --> 00:00:12,000\nمتن\n';
      expect(PersianSrtFixer.parse(srt, offsetMs: 500).first.startMs, 10500);
      expect(PersianSrtFixer.parse(srt, offsetMs: -2000).first.startMs, 8000);
    });

    test('cueAt returns the active cue only', () {
      final List<SubtitleCue> cues =
          PersianSrtFixer.parse('1\n00:00:01,000 --> 00:00:02,000\nیک\n');
      expect(PersianSrtFixer.cueAt(cues, 1500)?.contains('یک'), isTrue);
      expect(PersianSrtFixer.cueAt(cues, 5000), isNull);
    });

    test('decodeBytes handles UTF-8 with BOM', () {
      final List<int> bom = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode('سلام')];
      expect(PersianSrtFixer.decodeBytes(Uint8List.fromList(bom)), 'سلام');
    });

    test('decodeBytes falls back to Windows-1256', () {
      final Uint8List b = Uint8List.fromList(<int>[0xE3, 0xCD, 0xC8]);
      expect(PersianSrtFixer.decodeBytes(b), '\u0645\u062D\u0628');
    });

    test('decodeBytes keeps ZWNJ from cp1256', () {
      final Uint8List b = Uint8List.fromList(<int>[0xE3, 0x9D, 0xED]);
      expect(PersianSrtFixer.decodeBytes(b).contains('\u200C'), isTrue);
    });
  });
}