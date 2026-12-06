import 'dart:typed_data';

/// PCM16 helpers for the continuous native voice stream.
class VoiceWavHelper {
  static const int sampleRate = 16000;
  static const int channels = 1;
  static const int bitsPerSample = 16;

  /// ~1.2 s of 16 kHz mono PCM16.
  static const int chunkBytes = 38400;

  /// Prepends a 44-byte RIFF/WAVE header so any player can decode the clip.
  static Uint8List wrapPcmAsWav(
    Uint8List pcm, {
    int rate = sampleRate,
    int numChannels = channels,
  }) {
    final int dataLen = pcm.lengthInBytes;
    final int byteRate = rate * numChannels * bitsPerSample ~/ 8;
    final int blockAlign = numChannels * bitsPerSample ~/ 8;
    final Uint8List out = Uint8List(44 + dataLen);
    final ByteData bd = ByteData.view(out.buffer);

    void ascii(int off, String s) {
      for (int i = 0; i < s.length; i++) {
        out[off + i] = s.codeUnitAt(i);
      }
    }

    ascii(0, 'RIFF');
    bd.setUint32(4, 36 + dataLen, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    bd.setUint32(16, 16, Endian.little); // PCM chunk size
    bd.setUint16(20, 1, Endian.little); // format = PCM
    bd.setUint16(22, numChannels, Endian.little);
    bd.setUint32(24, rate, Endian.little);
    bd.setUint32(28, byteRate, Endian.little);
    bd.setUint16(32, blockAlign, Endian.little);
    bd.setUint16(34, bitsPerSample, Endian.little);
    ascii(36, 'data');
    bd.setUint32(40, dataLen, Endian.little);
    out.setRange(44, 44 + dataLen, pcm);
    return out;
  }

  /// RMS of a PCM16 buffer, normalised 0..1.
  static double rms(Uint8List pcm) {
    if (pcm.lengthInBytes < 2) return 0;
    final ByteData bd = ByteData.view(pcm.buffer, pcm.offsetInBytes, pcm.lengthInBytes);
    final int samples = pcm.lengthInBytes ~/ 2;
    double sum = 0;
    for (int i = 0; i < samples; i++) {
      final double v = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sum += v * v;
    }
    return samples == 0 ? 0 : _sqrt(sum / samples);
  }

  static double _sqrt(double x) {
    if (x <= 0) return 0;
    double g = x;
    for (int i = 0; i < 12; i++) {
      g = 0.5 * (g + x / g);
    }
    return g;
  }

  /// Software silence gate: drops room noise so we never relay empty chunks.
  static bool hasAudibleVoice(Uint8List pcm, {double threshold = 0.012}) =>
      rms(pcm) >= threshold;

  static String formatClock(int seconds) {
    final int s = seconds < 0 ? 0 : seconds;
    final String mm = (s ~/ 60).toString().padLeft(2, '0');
    final String ss = (s % 60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }
}