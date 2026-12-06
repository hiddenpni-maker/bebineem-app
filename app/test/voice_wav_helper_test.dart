import 'dart:typed_data';

import 'package:bebineem/core/voice_wav_helper.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List tone(int samples, int amplitude) {
  final Uint8List b = Uint8List(samples * 2);
  final ByteData bd = ByteData.view(b.buffer);
  for (int i = 0; i < samples; i++) {
    bd.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
  }
  return b;
}

void main() {
  group('VoiceWavHelper', () {
    test('wrapPcmAsWav writes a valid 44-byte RIFF header', () {
      final Uint8List pcm = tone(100, 1000);
      final Uint8List wav = VoiceWavHelper.wrapPcmAsWav(pcm);
      expect(wav.length, pcm.length + 44);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
      final ByteData bd = ByteData.view(wav.buffer);
      expect(bd.getUint32(4, Endian.little), 36 + pcm.length);
      expect(bd.getUint16(22, Endian.little), 1);
      expect(bd.getUint32(24, Endian.little), 16000);
      expect(bd.getUint32(40, Endian.little), pcm.length);
    });

    test('silence gate drops quiet buffers and passes loud ones', () {
      expect(VoiceWavHelper.hasAudibleVoice(tone(800, 20)), isFalse);
      expect(VoiceWavHelper.hasAudibleVoice(tone(800, 9000)), isTrue);
    });

    test('chunk size equals ~1.2s of 16kHz mono PCM16', () {
      expect(VoiceWavHelper.chunkBytes, 38400);
      expect(VoiceWavHelper.chunkBytes / (16000 * 2), closeTo(1.2, 0.001));
    });

    test('formatClock pads MM:SS', () {
      expect(VoiceWavHelper.formatClock(0), '00:00');
      expect(VoiceWavHelper.formatClock(65), '01:05');
      expect(VoiceWavHelper.formatClock(3601), '60:01');
    });
  });
}