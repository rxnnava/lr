import 'dart:typed_data';

/// Concatenates PCM WAV clips that share the same format. Returns null when
/// any clip is not a plain RIFF/WAVE file with matching fmt chunks, so callers
/// can report a clear error instead of playing broken audio.
Uint8List? joinWav(List<Uint8List> clips) {
  if (clips.isEmpty) return null;
  if (clips.length == 1) return _parseWav(clips.first) == null ? null : clips.first;
  List<int>? fmt;
  final data = BytesBuilder(copy: false);
  for (final clip in clips) {
    final parsed = _parseWav(clip);
    if (parsed == null) return null;
    if (fmt == null) {
      fmt = parsed.fmt;
    } else if (!_sameBytes(fmt, parsed.fmt)) {
      return null;
    }
    data.add(parsed.data);
    if (parsed.data.length.isOdd) data.addByte(0);
  }
  final fmtLen = fmt!.length;
  final dataLen = data.length;
  final out = BytesBuilder(copy: false);
  out.add('RIFF'.codeUnits);
  out.add(_le32(4 + 8 + fmtLen + (fmtLen & 1) + 8 + dataLen));
  out.add('WAVE'.codeUnits);
  out.add('fmt '.codeUnits);
  out.add(_le32(fmtLen));
  out.add(fmt);
  if (fmtLen.isOdd) out.addByte(0);
  out.add('data'.codeUnits);
  out.add(_le32(dataLen));
  out.add(data.takeBytes());
  return out.takeBytes();
}

/// Duration of a PCM WAV clip in milliseconds, or 0 when [bytes] is not a
/// readable RIFF/WAVE file. Used by the player to anchor estimated word
/// timings and to seek inside a loaded paragraph without waiting for the audio
/// player to report a duration. MP3 clips and test stubs simply return 0.
int wavDurationMs(Uint8List? bytes) {
  final parsed = bytes == null ? null : _parseWav(bytes);
  if (parsed == null || parsed.fmt.length < 16) return 0;
  int u16(int o) => parsed.fmt[o] | (parsed.fmt[o + 1] << 8);
  int u32(int o) => parsed.fmt[o] | (parsed.fmt[o + 1] << 8) | (parsed.fmt[o + 2] << 16) | (parsed.fmt[o + 3] << 24);
  final channels = u16(2);
  final sampleRate = u32(4);
  final bits = u16(14);
  var byteRate = u32(8);
  if (byteRate <= 0) byteRate = sampleRate * (channels <= 0 ? 1 : channels) * (bits <= 0 ? 16 : bits) ~/ 8;
  if (byteRate <= 0) return 0;
  return (parsed.data.length * 1000 / byteRate).round();
}

class _WavParts {
  final List<int> fmt;
  final List<int> data;
  _WavParts(this.fmt, this.data);
}

_WavParts? _parseWav(Uint8List b) {
  if (b.length < 44) return null;
  if (b[0] != 0x52 || b[1] != 0x49 || b[2] != 0x46 || b[3] != 0x46) return null;
  if (b[8] != 0x57 || b[9] != 0x41 || b[10] != 0x56 || b[11] != 0x45) return null;
  List<int>? fmt;
  List<int>? data;
  var offset = 12;
  while (offset + 8 <= b.length) {
    final id = String.fromCharCodes(b.sublist(offset, offset + 4));
    final size = b[offset + 4] | (b[offset + 5] << 8) | (b[offset + 6] << 16) | (b[offset + 7] << 24);
    final start = offset + 8;
    if (size < 0) return null;
    final end = start + size > b.length ? b.length : start + size;
    if (id == 'fmt ') {
      fmt = b.sublist(start, end);
    } else if (id == 'data') {
      data = b.sublist(start, end);
    }
    offset = start + size + (size & 1);
    if (fmt != null && data != null) break;
  }
  if (fmt == null || fmt.length < 16 || data == null) return null;
  return _WavParts(fmt, data);
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

List<int> _le32(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
