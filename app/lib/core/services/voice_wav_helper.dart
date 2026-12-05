import 'dart:typed_data';

/// Lightweight PCM-16LE mono to WAV encoder & silence detector for
/// unlimited continuous VPN-free voice chat across Android, Windows, and Web.
class VoiceWavHelper {
  /// Returns true if the 16-bit signed little-endian PCM buffer contains
  /// audible voice energy above the noise floor.
  static bool hasAudibleVoice(Uint8List pcmBytes, {int threshold = 240}) {
    if (pcmBytes.length < 4) return false;
    final bd = ByteData.sublistView(pcmBytes);
    int peak = 0;
    for (int i = 0; i + 1 < pcmBytes.length; i += 2) {
      final sample = bd.getInt16(i, Endian.little).abs();
      if (sample > peak) {
        peak = sample;
        if (peak >= threshold) return true;
      }
    }
    return false;
  }

  /// Prepends a standard 44-byte RIFF/WAVE header to raw 16-bit PCM bytes.
  static Uint8List wrapPcmAsWav(
    Uint8List pcmBytes, {
    int sampleRate = 16000,
    int numChannels = 1,
    int bitsPerSample = 16,
  }) {
    final dataSize = pcmBytes.length;
    final byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
    final blockAlign = numChannels * (bitsPerSample ~/ 8);
    final header = ByteData(44);

    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, 36 + dataSize, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, numChannels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataSize, Endian.little);

    final out = Uint8List(44 + dataSize);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, 44 + dataSize, pcmBytes);
    return out;
  }
}
