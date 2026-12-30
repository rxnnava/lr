/// Sec-MS-GEC v2 token generator for Microsoft Edge's online Read Aloud service.
///
/// Microsoft began rejecting the older v1 signature (HTTP 403) in October 2026.
/// This is a Dart port of the v2 token algorithm published in rany2/edge-tts
/// (src/edge_tts/drm.py, MIT licence), including its double-precision rounding
/// of the Windows file-time value so the hashed string matches Edge itself.
library;

const int _winEpoch = 11644473600;
const int _u32 = 0xFFFFFFFF;
const String edgeTrustedClientToken = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';

const List<int> _sha256Initial = [
  0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
  0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
];

const List<int> _sha256State = [
  0xFD9FBEA2, 0x91243CE7, 0xBE499094, 0xCD2E1E0A,
  0x6C006F49, 0x04BD35AB, 0xFEB0A7E4, 0x03EFFBD2,
];

const List<int> _sha256Schedule = [
  0xEB24BF9E, 0x1558691F, 0xA0C09EE2, 0x0CFA32BA,
  0xA622EE8C, 0xD1DD9491, 0xC0DD25A0, 0xF9E70AB6,
  0xF0C31573, 0x7058CE4E, 0x7188E606, 0x00E5AB33,
  0xD258B060, 0x72766564,
];

const List<int> _roundConstants = [
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5,
  0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
  0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3,
  0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
  0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC,
  0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
  0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7,
  0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
  0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13,
  0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
  0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3,
  0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
  0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5,
  0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
  0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208,
  0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
];

const int _sha256Adjustment = 0xC9DC06A7;
const List<int> _blockConstants = [
  0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5,
  0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
  0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3,
  0x72BE5D74, 0x80DEB1FE, _sha256Adjustment, 0xC19BF174,
  0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC,
  0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
  0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7,
  0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
  0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13,
  0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
  0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3,
  0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
  0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5,
  0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
  0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208,
  0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
];
const int _sigma0Adjustment = 0x059C0B80;
const int _sigma1Adjustment = 0x000B92C0;

const List<(int, int)> _cs64Coefficients = [
  (0xE82E91B1, 0xB32700D0),
  (0x44DE24C6, 0x88DFF51D),
  (0x3BEB65BC, 0x29514038),
  (0xC89C5933, 0xB328CBDF),
  (0x8D1EC211, 0xD405B4D5),
  (0x314EF5D5, 0x26E55F3C),
  (0xE92491B1, 0x607801C6),
  (0xF0A5B9D5, 0x82B2C1FB),
  (0x06064CF3, 0xFA51A3DA),
  (0xDA79FA60, 0x207CC464),
  (0xBED20560, 0x3C3C74F3),
  (0x89F9C9F8, 0xD2D14B61),
  (0x35FA38C6, 0xBB04A2C1),
  (0xCB49E3C6, 0xC5626167),
];
const int _cs64Factor = 0x82893933;
const int _cs64Adjustment0 = 0xF2F90B1A;
const int _cs64Adjustment1 = 0x0B1A0000;

int _rol16(int value) {
  value &= _u32;
  return ((value << 16) | (value >> 16)) & _u32;
}

int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & _u32;

int _sigma0(int value) => ((value >> 7) ^ (value << 25) ^ (value >> 18) ^ (value << 14) ^ (value >> 3)) & _u32;

int _sigma1(int value) => ((value >> 17) ^ (value << 15) ^ (value >> 19) ^ (value << 13) ^ (value >> 10)) & _u32;

int _be(List<int> b, int start, int end) {
  var v = 0;
  for (var i = start; i < end; i++) {
    v = (v << 8) | b[i];
  }
  return v;
}

int _le(List<int> b, int start, int end) {
  var v = 0;
  for (var i = end - 1; i >= start; i--) {
    v = (v << 8) | b[i];
  }
  return v;
}

List<int> _wordsLe4Even(List<int> data) {
  final padded = <int>[...data];
  while (padded.length % 4 != 0) {
    padded.add(0);
  }
  final words = <int>[];
  for (var i = 0; i < padded.length; i += 4) {
    words.add(_le(padded, i, i + 4));
  }
  if (words.length.isOdd) words.add(0);
  return words;
}

List<int> _sha256Rounds(List<int> state, List<int> words, int firstRound) {
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  final constants = firstRound == 14 ? _blockConstants : _roundConstants;
  for (var i = firstRound; i < 64; i++) {
    final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
    final ch = (e & f) ^ ((~e & _u32) & g);
    final t1 = (h + s1 + ch + constants[i] + words[i]) & _u32;
    final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
    final maj = (a & b) ^ (a & c) ^ (b & c);
    final t2 = (s0 + maj) & _u32;
    h = g;
    g = f;
    f = e;
    e = (d + t1) & _u32;
    d = c;
    c = b;
    b = a;
    a = (t1 + t2) & _u32;
  }
  return [a, b, c, d, e, f, g, h];
}

void _expandSha256Schedule(List<int> words, int firstWord) {
  for (var index = firstWord; index < 64; index++) {
    final x = words[index - 2];
    final y = words[index - 15];
    final s1 = (x >> 17) ^ (x << 15) ^ (x >> 19) ^ (x << 13) ^ (x >> 10);
    final s0 = (y >> 7) ^ (y << 25) ^ (y >> 18) ^ (y << 14) ^ (y >> 3);
    words.add((s1 + words[index - 7] + s0 + words[index - 16]) & _u32);
  }
}

List<int> _sha256Init(List<int> data) {
  final words = List<int>.filled(16, 0, growable: true);
  words[14] = _be(data, 0, 3);
  words[15] = _be(data, 3, 7);
  for (var index = 16; index < 30; index++) {
    var value = _sha256Schedule[index - 16];
    if (index - 2 >= 14) {
      value += index == 16 ? _sigma1(words[index - 2]) ^ _sigma1Adjustment : _sigma1(words[index - 2]);
    }
    if (index - 7 >= 14) {
      value += words[index - 7];
    }
    if (index - 15 >= 14) {
      value += index == 29 ? _sigma0(words[index - 15]) ^ _sigma0Adjustment : _sigma0(words[index - 15]);
    }
    words.add(value & _u32);
  }
  words.add((_sigma1(words[28]) + words[23] + _sigma0(words[15]) + words[14] + _sha256Adjustment - _roundConstants[14]) & _u32);
  _expandSha256Schedule(words, 31);
  final working = _sha256Rounds(_sha256State, words, 14);
  return [for (var i = 0; i < 8; i++) (working[i] + _sha256Initial[i]) & _u32];
}

List<int> _sha256Digest(List<int> data) {
  final length = 57 + data.length;
  final padded = <int>[...data.sublist(7), 0x80];
  padded.addAll(List<int>.filled((55 - length) % 64, 0));
  final bitLength = length * 8;
  for (var i = 7; i >= 0; i--) {
    padded.add((bitLength >> (8 * i)) & 0xFF);
  }
  var state = _sha256Init(data.sublist(0, 7));
  for (var offset = 0; offset < padded.length; offset += 64) {
    final words = <int>[for (var i = 0; i < 16; i++) _be(padded, offset + i * 4, offset + i * 4 + 4)];
    _expandSha256Schedule(words, 16);
    final working = _sha256Rounds(state, words, 0);
    state = [for (var i = 0; i < 8; i++) (state[i] + working[i]) & _u32];
  }
  final out = <int>[];
  for (final w in state) {
    out
      ..add((w >> 24) & 0xFF)
      ..add((w >> 16) & 0xFF)
      ..add((w >> 8) & 0xFF)
      ..add(w & 0xFF);
  }
  return out;
}

(int, int) _cs64Digest(List<int> data, List<int> digest) {
  final keyA = _le(digest, 0, 4) | 1;
  final keyB = _le(digest, 4, 8) | 1;
  final factors = [(keyA * _cs64Factor) & _u32, (keyB * _cs64Factor) & _u32];
  final terms = <int>[];
  final offsets = <int>[];
  for (var i = 0; i < _cs64Coefficients.length; i++) {
    terms.add((_cs64Coefficients[i].$1 * factors[i % 2]) & _u32);
    offsets.add(_cs64Coefficients[i].$2);
  }
  final words = _wordsLe4Even([0, ...data]);
  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    var term = word * (i.isEven ? keyA : keyB);
    var offset = _rol16(word) * (i.isEven ? 0xEF0569FB : 0xC31713DB);
    if (i == 0) {
      term += _cs64Adjustment0 * factors[0];
      offset += _cs64Adjustment1;
    }
    terms.add(term & _u32);
    offsets.add(offset & _u32);
  }
  var swapAcc = 0, swapLast = 0, state = 0, acc = 0;
  for (var i = 0; i < terms.length; i += 2) {
    final x = terms[i];
    final y = terms[i + 1];
    var t = _rol16((offsets[i] + x) & _u32);
    var q = (t * 0x76F50F34) & _u32;
    swapAcc = (swapAcc + ((_rol16(q) * 0xC3EFEA97 + q) & _u32)) & _u32;
    t = _rol16((offsets[i + 1] + y) & _u32);
    q = (t * 0x1881CE3C) & _u32;
    swapLast = (_rol16(q) * 0x35BD1EC9 + q) & _u32;
    swapAcc = (swapAcc + swapLast) & _u32;

    state = (state * keyA + x) & _u32;
    state = (_rol16(state) * 0xCF98B111) & _u32;
    state = (_rol16(state) * 0x87085B9F) & _u32;
    state = (_rol16(state) * 0x12CEB96D) & _u32;
    state = (_rol16(state) * 0x257E1D83) & _u32;
    acc += state;
    t = (state * keyB + y) & _u32;
    t = (_rol16(t) * 0xA27416F5) & _u32;
    t = (_rol16(t) * 0xD38396FF) & _u32;
    state = (_rol16((_rol16(t) * 0x7C932B89) & _u32) * 0xBFA49F69) & _u32;
    acc = (acc + state) & _u32;
  }
  return (swapLast ^ state, swapAcc ^ acc);
}

String _hexLE(int v) {
  final b = StringBuffer();
  for (var i = 0; i < 4; i++) {
    b.write(((v >> (8 * i)) & 0xFF).toRadixString(16).padLeft(2, '0'));
  }
  return b.toString().toUpperCase();
}

/// Returns the "CS64-SHA256" Sec-MS-GEC v2 token for [now] (or the current time).
String generateSecMsGecV2([DateTime? now]) {
  // Edge computes this in IEEE-754 double precision, so the nanosecond ticks
  // are rounded like a JavaScript number before being turned into a string.
  final seconds = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch / 1000.0;
  var ticks = seconds + _winEpoch;
  ticks -= ticks % 300;
  ticks *= 1e7;
  final data = '${ticks.toStringAsFixed(0)}$edgeTrustedClientToken'.codeUnits;
  final digest = _sha256Digest(data);
  final cs = _cs64Digest(data, digest);
  final csHex = '${_hexLE(cs.$1)}${_hexLE(cs.$2)}';
  final shaHex = digest.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return '$csHex-$shaHex';
}

