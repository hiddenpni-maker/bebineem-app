import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:bebineem/core/services/voice_wav_helper.dart';

void main() {
  test('VoiceWavHelper wraps PCM bytes with valid 44-byte RIFF/WAVE header', () {
    final pcm = Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7]);
    final wav = VoiceWavHelper.wrapPcmAsWav(pcm, sampleRate: 16000, numChannels: 1);
    expect(wav.length, 44 + pcm.length);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
  });

  test('VoiceWavHelper detects silence vs audible voice', () {
    final silence = Uint8List(64);
    expect(VoiceWavHelper.hasAudibleVoice(silence), isFalse);

    final loud = Uint8List(64);
    final bd = ByteData.sublistView(loud);
    bd.setInt16(10, 1200, Endian.little);
    expect(VoiceWavHelper.hasAudibleVoice(loud), isTrue);
  });
}
