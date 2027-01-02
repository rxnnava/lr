import 'word_timing.dart';

/// Pronunciation dictionary helpers shared by the player, the reader and the
/// speech engines. A dictionary maps a normalized written word ("read") to the
/// respelling sent to the voice ("red"). Highlighting and reading progress
/// always stay in the original written text.
typedef Pronunciations = Map<String, String>;

/// Normalized dictionary key for [raw] ("Read!" -> "read").
String normalizePronunciationKey(String raw) => normalizeWord(raw);

/// Trimmed respelling with runs of whitespace collapsed to single spaces.
/// Every other character is kept as written, so special characters - IPA
/// letters ("/ˈrɛd/"), stress marks, diacritics, hyphens, apostrophes and
/// symbols such as "&" or "%" - reach the voice intact.
String cleanPronunciation(String raw) => raw.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Returns true when [raw] is one word that can be used as a dictionary key:
/// letters or digits from any script (including accents and IPA letters), with
/// special characters that belong inside words such as "don't", "well-known",
/// "R&B", "C++", "3.14" or "#hashtag". Two separate words are rejected.
bool isValidPronunciationWord(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return false;
  return wordSpans(t).length == 1 && normalizeWord(t).isNotEmpty;
}

/// Symbols that a voice reads out as words ("&" -> and, "%" -> percent,
/// "+" -> plus, "$" -> dollars). Other punctuation alone ("...") is not a
/// respelling.
final RegExp _speakableSymbolPattern = RegExp(r'[&+#@$€£¥%=×÷±°*/\\|^~<>]');

/// Returns true when [raw] contains something a voice can actually say: a
/// letter or digit from any script (including IPA symbols such as ə, ʃ, θ and
/// ɛ) or a symbol that is read aloud. All special characters are preserved.
bool isValidRespelling(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return false;
  return normalizeWord(t).isNotEmpty || _speakableSymbolPattern.hasMatch(t);
}

/// Normalized, cleaned dictionary with empty or unusable entries dropped.
Pronunciations normalizePronunciations(Pronunciations raw) {
  final out = <String, String>{};
  raw.forEach((key, value) {
    final k = normalizePronunciationKey(key);
    final v = cleanPronunciation(value);
    if (k.isEmpty || !isValidRespelling(v)) return;
    out[k] = v;
  });
  return out;
}

/// Stable signature of the dictionary used in cache keys and run identity.
String pronunciationSignature(Pronunciations raw) {
  final norm = normalizePronunciations(raw);
  final keys = norm.keys.toList()..sort();
  return keys.map((k) => '$k=${norm[k]}').join('\u001f');
}

class _Segment {
  final int displayStart;
  final int displayEnd;
  final int spokenStart;
  final int spokenEnd;
  final bool replaced;

  const _Segment({
    required this.displayStart,
    required this.displayEnd,
    required this.spokenStart,
    required this.spokenEnd,
    required this.replaced,
  });
}

/// One paragraph's original display text together with the text actually sent
/// to the speech voice after pronunciation respellings are applied.
///
/// The spoken text can be longer or shorter than the display text, so device
/// speech progress (reported in spoken offsets) is mapped back to whole-word
/// cuts in the display text with [displayCutForSpokenEnd]. A replaced word only
/// completes once its last respelled word has been spoken.
class SpokenText {
  final String display;
  final String spoken;
  final List<_Segment> _segments;
  final List<WordSpan> _displaySpans;

  const SpokenText._(this.display, this.spoken, this._segments, this._displaySpans);

  static const empty = SpokenText._('', '', [], []);

  factory SpokenText.from(String display, Pronunciations pronunciations) {
    final norm = normalizePronunciations(pronunciations);
    final spans = wordSpans(display);
    if (display.isEmpty) return SpokenText._('', '', const [], const []);
    if (spans.isEmpty || norm.isEmpty) {
      return SpokenText._(
        display,
        display,
        [_Segment(displayStart: 0, displayEnd: display.length, spokenStart: 0, spokenEnd: display.length, replaced: false)],
        spans,
      );
    }
    final buf = StringBuffer();
    final segments = <_Segment>[];
    var displayPos = 0;
    var spokenPos = 0;

    void keep(int start, int end) {
      if (end <= start) return;
      buf.write(display.substring(start, end));
      segments.add(_Segment(
        displayStart: start,
        displayEnd: end,
        spokenStart: spokenPos,
        spokenEnd: spokenPos + (end - start),
        replaced: false,
      ));
      spokenPos += end - start;
    }

    for (final s in spans) {
      keep(displayPos, s.start);
      final word = display.substring(s.start, s.end);
      final replacement = norm[normalizeWord(word)];
      if (replacement != null) {
        buf.write(replacement);
        segments.add(_Segment(
          displayStart: s.start,
          displayEnd: s.end,
          spokenStart: spokenPos,
          spokenEnd: spokenPos + replacement.length,
          replaced: true,
        ));
        spokenPos += replacement.length;
      } else {
        keep(s.start, s.end);
      }
      displayPos = s.end;
    }
    keep(displayPos, display.length);
    return SpokenText._(display, buf.toString(), segments, spans);
  }

  /// True when at least one display word was respelled.
  bool get hasReplacements => _segments.any((s) => s.replaced);

  /// Display cut (word plus trailing punctuation) completed after the voice has
  /// spoken [spokenEnd] characters of [spoken]. Safe as an input to
  /// [wordCutAtEnd]; characters inside a respelled word leave that word unread.
  int displayCutForSpokenEnd(int spokenEnd) {
    if (display.isEmpty) return 0;
    if (spokenEnd <= 0) return 0;
    final total = spoken.length;
    if (spokenEnd >= total) return wordCutAtEnd(display, display.length, spans: _displaySpans);
    var displayPos = 0;
    for (final seg in _segments) {
      if (spokenEnd >= seg.spokenEnd) {
        displayPos = seg.displayEnd;
        continue;
      }
      if (spokenEnd <= seg.spokenStart) break;
      if (seg.replaced) {
        displayPos = seg.displayStart;
      } else {
        displayPos = seg.displayStart + (spokenEnd - seg.spokenStart);
      }
      break;
    }
    return wordCutAtEnd(display, displayPos, spans: _displaySpans);
  }
}
