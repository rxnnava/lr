/// Word-level timing helpers shared by the player, the reader and the TTS
/// engines. Everything here is pure Dart so it can be unit tested.
library;

import 'pronunciation.dart';

/// One spoken word inside a paragraph (UTF-16 code-unit offsets).
class WordSpan {
  /// Index of the first character of the word.
  final int start;

  /// Index just past the last letter or digit of the word itself.
  final int end;

  /// Index just past the word together with the punctuation attached to it
  /// (`two.`, `well,`, `really?!`, `end."`), stopping before any whitespace.
  /// Highlighting and playback cuts use this end, so a finished word takes its
  /// trailing punctuation with it; the next word starts at its own first letter.
  final int cutEnd;

  /// Zero-based position of the word in the paragraph.
  final int index;

  const WordSpan(this.start, this.end, this.index, [int? cutEnd]) : cutEnd = cutEnd ?? end;

  int get length => end - start;
}

// Letters and digits from every script the reader is likely to meet: Latin
// (including accented letters), IPA, Greek, Cyrillic, Hebrew, Arabic, Indic
// and Southeast Asian scripts, kana, CJK and Hangul. Combining marks are
// included so decomposed accents stay inside the word. Whitespace, symbols and
// punctuation are deliberately left out.
const String _wordLetterClass = r'A-Za-z0-9\u00C0-\u02AF\u0300-\u036F\u0370-\u052F'
    r'\u0530-\u058F\u0590-\u06FF\u0900-\u0E7F\u10A0-\u10FF\u1E00-\u1FFF'
    r'\u3040-\u30FF\u3400-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF';

// Joiners that may sit inside a word: apostrophes, hyphens, dots in
// abbreviations, ampersands, slashes and underscores. They only stay in the
// word when another letter or digit follows, so trailing punctuation still
// belongs to the word's cut.
const String _wordJoiners = "'\u2019\\-\u2010\u2011.&/_";

// Words are letters/digits with inner joiners ("well-known", "don't", "A.I.",
// "R&B", "and/or", "snake_case"), hashtags and handles ("#hashtag", "@user"),
// tech names with trailing plus/hash ("C++", "C#", "F#"), or numbers that use a
// decimal point or thousands separator ("3.14", "1,000"); keeping those
// together means highlights and pronunciation keys never split a word, number
// or abbreviation.
final RegExp _wordPattern = RegExp(
  "(?:[0-9]+(?:[.,][0-9]+)+"
  "|[#@][$_wordLetterClass](?:[$_wordLetterClass]|[$_wordJoiners](?=[$_wordLetterClass]))*"
  "|[A-Za-z0-9]+[+#]+(?![+#]|[$_wordLetterClass])"
  "|[$_wordLetterClass](?:[$_wordLetterClass]|[$_wordJoiners](?=[$_wordLetterClass]))*)",
);
final RegExp _wordTokenPattern = RegExp('[$_wordLetterClass]+');
final RegExp _notWordLetterPattern = RegExp('[^$_wordLetterClass]');
final RegExp _digitsPattern = RegExp(r'^[0-9]+$');
final RegExp _numberPattern = RegExp(r'^[0-9]+(?:[.,][0-9]+)*$');
final RegExp _acronymPattern = RegExp(r'^[A-Z]{2,}$');

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0B || c == 0x0C;

/// End of the highlight for a word ending at [wordEnd]: the word plus every
/// punctuation mark that follows it, up to the next word or the first space.
int _cutEnd(String text, int wordEnd, int nextStart) {
  var cut = wordEnd;
  while (cut < nextStart && !_isSpace(text.codeUnitAt(cut))) {
    cut++;
  }
  return cut;
}

/// Splits [text] into spoken words. Each span covers the letters or digits of
/// the word ([WordSpan.start]..[WordSpan.end]); punctuation after a word is
/// carried by [WordSpan.cutEnd], and whitespace belongs to no word. Highlighting
/// therefore always breaks at whole words, including their trailing punctuation.
List<WordSpan> wordSpans(String text) {
  final spans = <WordSpan>[];
  if (text.isEmpty) return spans;
  final matches = _wordPattern.allMatches(text).toList();
  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final nextStart = i + 1 < matches.length ? matches[i + 1].start : text.length;
    spans.add(WordSpan(m.start, m.end, i, _cutEnd(text, m.end, nextStart)));
  }
  return spans;
}

/// Largest cut at or before [chars] that never falls inside a word. Safe cuts
/// are the start of every word and the cut end of every word (the word plus its
/// trailing punctuation). Returns 0 before the first word starts and the full
/// length once everything is done.
int snapToWordEnd(String text, int chars, {List<WordSpan>? spans}) {
  if (chars <= 0) return 0;
  if (chars >= text.length) return text.length;
  final list = spans ?? wordSpans(text);
  if (list.isEmpty) return 0;
  var cut = 0;
  for (final s in list) {
    if (s.start > chars) break;
    if (s.start > cut) cut = s.start;
    if (s.cutEnd <= chars && s.cutEnd > cut) cut = s.cutEnd;
  }
  return cut;
}

/// Word index whose cut (punctuation included) is at or before [cut], or the
/// last word ending before it; -1 when no whole word is finished yet.
int wordIndexAtCut(List<WordSpan> spans, int cut) {
  var idx = -1;
  for (var i = 0; i < spans.length; i++) {
    if (spans[i].cutEnd <= cut) {
      idx = i;
    } else {
      break;
    }
  }
  return idx;
}

/// Cut reached once the spoken word ending at [chars] is finished. On-device
/// speech reports word ends without the punctuation that follows them; this
/// maps such an end onto the matching punctuation-inclusive cut (0 if no word
/// has finished yet).
int wordCutAtEnd(String text, int chars, {List<WordSpan>? spans}) {
  final list = spans ?? wordSpans(text);
  var cut = 0;
  for (final s in list) {
    if (s.end > chars) break;
    cut = s.cutEnd;
  }
  return cut;
}

/// Index of the word nearest to the character position [char]. A tap inside a
/// word picks that word; a tap in the gap between two words picks whichever
/// word is closer. Returns -1 when [text] has no words.
int wordIndexAtChar(String text, int char, {List<WordSpan>? spans}) {
  final list = spans ?? wordSpans(text);
  if (list.isEmpty) return -1;
  var best = 0;
  var bestDist = 1 << 30;
  for (var i = 0; i < list.length; i++) {
    final s = list[i];
    final int dist;
    if (char < s.start) {
      dist = s.start - char;
    } else if (char >= s.end) {
      dist = char - s.end + 1;
    } else {
      dist = 0;
    }
    if (dist < bestDist) {
      bestDist = dist;
      best = i;
    }
    if (s.start > char && dist > bestDist) break;
  }
  return best;
}

/// Start offset of the word nearest to [char] (0 before the first word or when
/// there are no words). This is where playback begins for a tapped word.
int wordStartAtChar(String text, int char, {List<WordSpan>? spans}) {
  final list = spans ?? wordSpans(text);
  if (list.isEmpty) return 0;
  final i = wordIndexAtChar(text, char, spans: list);
  return i < 0 ? 0 : list[i].start;
}

/// Lower-cases [s] and keeps only letters, digits and combining marks from any
/// script. Apostrophes, hyphens, dots, stress marks and other punctuation are
/// dropped so "Don't", "well-known" and "well known" keys compare alike.
String normalizeWord(String s) => s.toLowerCase().replaceAll(_notWordLetterPattern, '');

/// One word timing reported by a speech service (Edge Neural WordBoundary).
class WordTiming {
  /// Start of the word relative to the start of the audio clip, in milliseconds.
  final int startMs;

  /// End of the word relative to the start of the audio clip, in milliseconds.
  final int endMs;

  /// The word as spoken (without surrounding punctuation where available).
  final String text;

  const WordTiming({required this.startMs, required this.endMs, this.text = ''});

  Map<String, dynamic> toJson() => {'s': startMs, 'e': endMs, 't': text};

  static WordTiming? tryParse(dynamic json) {
    if (json is! Map) return null;
    final rawS = json['s'];
    final rawE = json['e'];
    if (rawS is! num || rawE is! num) return null;
    final s = rawS.toInt();
    final e = rawE.toInt();
    return WordTiming(startMs: s < 0 ? 0 : s, endMs: e < s ? s : e, text: (json['t'] ?? '').toString());
  }

  /// Parses a sidecar file written by the app, accepting the shapes produced by
  /// older builds as well.
  static List<WordTiming> parseList(dynamic json) {
    if (json is! List) return const [];
    final out = <WordTiming>[];
    for (final item in json) {
      final t = tryParse(item);
      if (t != null) out.add(t);
    }
    return out;
  }
}

/// Maps audio playback position to whole-word highlight cuts for one paragraph.
///
/// [cutChars] holds the character index just after each highlighted word,
/// including its trailing punctuation; [startMs] is the clip time at which that
/// word starts being spoken. Both lists have the same length and are sorted.
/// A word stays highlighted (punctuation and all) from its start time until the
/// next word begins, so pauses after sentences never flash ahead.
class WordTimeline {
  final List<int> cutChars;
  final List<int> startMs;
  final List<int> endMs;

  /// True when the times came from the speech service rather than an estimate.
  final bool measured;

  const WordTimeline({required this.cutChars, required this.startMs, required this.endMs, this.measured = false});

  static const empty = WordTimeline(cutChars: [], startMs: [], endMs: [], measured: false);

  bool get isEmpty => cutChars.isEmpty;

  /// Number of whole words in this timeline.
  int get wordCount => cutChars.length;

  /// Character cut that should be highlighted when playback is at [positionMs].
  /// Returns 0 before the first word starts and the last cut at/after the end.
  /// [leadMs] shifts the clock slightly forward so the highlight lands with
  /// the syllable rather than after the player's next position update.
  int charsAtMs(int positionMs, {int leadMs = 0}) {
    if (cutChars.isEmpty) return 0;
    final t = positionMs + leadMs;
    if (t < startMs.first) return 0;
    var lo = 0;
    var hi = startMs.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (startMs[mid] <= t) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return cutChars[lo];
  }

  /// Total clip duration covered by the timings.
  int get totalMs => endMs.isEmpty ? 0 : endMs.last;

  /// Builds a timeline from service timings, aligning each spoken word with the
  /// words of [text]. Returns null when the timings cannot be aligned reliably,
  /// so the caller can fall back to [estimate].
  static WordTimeline? fromTimings(
    String text,
    List<WordTiming> timings, {
    Map<String, String> pronunciations = const {},
  }) {
    final spans = wordSpans(text);
    if (spans.isEmpty || timings.isEmpty) return null;
    // Split every timing into its spoken word parts ("twenty-one" -> 2 parts,
    // "don't" -> 1 part, "don" + "t" from a split timing stays two parts).
    final partNorm = <String>[];
    final partStart = <int>[];
    final partEnd = <int>[];
    for (final t in timings) {
      final raw = t.text.trim();
      final parts = raw.isEmpty ? const <String>[] : _wordTokenPattern.allMatches(raw).map((m) => normalizeWord(m.group(0)!)).where((s) => s.isNotEmpty).toList();
      if (parts.isEmpty) continue;
      final dur = t.endMs - t.startMs;
      for (var i = 0; i < parts.length; i++) {
        partNorm.add(parts[i]);
        partStart.add(t.startMs + (dur * i ~/ parts.length));
        partEnd.add(t.startMs + (dur * (i + 1) ~/ parts.length));
      }
    }
    if (partNorm.isEmpty) return null;
    final pron = normalizePronunciations(pronunciations);
    // Each matched display word records the first and last timing part it
    // covers: -1 means no timing matched it.
    final matchFrom = List<int>.filled(spans.length, -1);
    final matchTo = List<int>.filled(spans.length, -1);
    var hits = 0;
    var p = 0;
    const lookahead = 12;
    const maxParts = 5;
    for (var s = 0; s < spans.length; s++) {
      final displayWord = text.substring(spans[s].start, spans[s].end);
      final key = normalizeWord(displayWord);
      final replacement = pron[key];
      // A respelled word has to match the respelling the voice was given;
      // otherwise it matches itself, exactly as written. Stress marks and
      // other IPA symbols are dropped by normalizeWord, leaving the sounds.
      final target = replacement != null ? normalizeWord(replacement) : key;
      if (target.isEmpty) continue;
      var foundFrom = -1;
      var foundTo = -1;
      final limit = partNorm.length < p + lookahead ? partNorm.length : p + lookahead;
      for (var k = p; k < limit && foundFrom < 0; k++) {
        var joined = '';
        for (var m = k; m < partNorm.length && m < k + maxParts; m++) {
          joined += partNorm[m];
          if (joined == target) {
            foundFrom = k;
            foundTo = m;
            break;
          }
          // A longer concatenation cannot become a prefix of the target.
          if (joined.length >= target.length) break;
        }
      }
      // "42" is spoken as "forty two": timing parts never spell the digits, so
      // a number takes the next timing part and any extra spoken parts are
      // skipped when the following written word is matched.
      if (foundFrom < 0 && replacement == null && _numberPattern.hasMatch(key) && p < partNorm.length) {
        foundFrom = p;
        foundTo = p;
      }
      if (foundFrom >= 0) {
        matchFrom[s] = foundFrom;
        matchTo[s] = foundTo;
        p = foundTo + 1;
        hits++;
      }
    }
    if (hits * 2 < spans.length) return null;
    final cuts = <int>[];
    final starts = <int>[];
    final ends = <int>[];
    var lastStart = 0;
    var pendingStart = -1;
    for (var s = 0; s < spans.length; s++) {
      final from = matchFrom[s];
      if (from >= 0) {
        var st = partStart[from];
        if (st < lastStart) st = lastStart;
        // Unmatched words just before this one highlight together with it.
        if (pendingStart >= 0 && st < pendingStart) st = pendingStart;
        lastStart = st;
        pendingStart = -1;
        cuts.add(spans[s].cutEnd);
        starts.add(st);
        final e = partEnd[matchTo[s]];
        ends.add(e < st ? st : e);
      } else {
        // Highlight this word together with the next matched word (or now, if
        // it is the tail of the paragraph).
        final next = _nextMatchedWord(matchFrom, s);
        if (next >= 0) {
          if (pendingStart < 0) pendingStart = lastStart;
          final nextStart = partStart[matchFrom[next]];
          cuts.add(spans[s].cutEnd);
          starts.add(nextStart < pendingStart ? pendingStart : nextStart);
          ends.add(partEnd[matchTo[next]]);
        } else {
          cuts.add(spans[s].cutEnd);
          starts.add(lastStart);
          ends.add(lastStart);
        }
      }
    }
    // Keep starts non-decreasing after the tail fill.
    for (var i = 1; i < starts.length; i++) {
      if (starts[i] < starts[i - 1]) starts[i] = starts[i - 1];
    }
    return WordTimeline(cutChars: cuts, startMs: starts, endMs: ends, measured: true);
  }

  /// Index of the next written word after [from] that matched a timing, or -1.
  static int _nextMatchedWord(List<int> matchFrom, int from) {
    for (var i = from + 1; i < matchFrom.length; i++) {
      if (matchFrom[i] >= 0) return i;
    }
    return -1;
  }

  /// Weighted per-word estimate for clips without word timings. Longer words
  /// take longer, digits and acronyms are read out in full, and punctuation
  /// adds a pause to the word it is attached to: because the highlight carries
  /// the trailing punctuation, the previous word stays lit through the pause
  /// and the next one lights up as it is actually spoken. The caller anchors
  /// these times to the player's audio clock, so the estimate never drifts.
  static WordTimeline estimate(
    String text,
    int durationMs, {
    Map<String, String> pronunciations = const {},
  }) {
    final spans = wordSpans(text);
    // Without a real clip duration the estimate would be meaningless, so the
    // reader shows no partial progress until the duration is known.
    if (spans.isEmpty || durationMs < 250) return empty;
    final pron = normalizePronunciations(pronunciations);
    final weights = <double>[];
    for (var i = 0; i < spans.length; i++) {
      final s = spans[i];
      final word = text.substring(s.start, s.end);
      final replacement = pron[normalizeWord(word)];
      // Base: roughly one unit per sound. Longer words take proportionally
      // longer, which is the dominant factor in natural speech rhythm.
      var w = 1.6 + word.length * 0.95;
      if (replacement != null) {
        // A respelled word takes as long as the respelling the voice speaks.
        final spokenNorm = normalizeWord(replacement);
        final spokenParts = replacement.split(RegExp(r'\s+')).where((p) => normalizeWord(p).isNotEmpty).length;
        w = 1.6 + spokenNorm.length * 0.95 + (spokenParts > 1 ? (spokenParts - 1) * 1.3 : 0.0);
      } else if (_numberPattern.hasMatch(word) && word.length > 2) {
        w += word.length * 0.9; // "1984", "250" and "3.14" are spoken in full
      } else if (_acronymPattern.hasMatch(word)) {
        w += word.length * 0.6; // "FBI" is spelled out letter by letter
      }
      final gapEnd = i + 1 < spans.length ? spans[i + 1].start : text.length;
      final gap = text.substring(s.end, gapEnd);
      final next = i + 1 < spans.length ? text.substring(spans[i + 1].start, spans[i + 1].end) : '';
      w += _pauseWeight(gap, prevWord: word, nextWord: next);
      weights.add(w);
    }
    final total = weights.fold<double>(0, (a, b) => a + b);
    final dur = durationMs < 1 ? 0 : durationMs;
    final cuts = <int>[];
    final starts = <int>[];
    final ends = <int>[];
    var cum = 0.0;
    for (var i = 0; i < spans.length; i++) {
      final s = dur == 0 ? 0 : (dur * cum / total).round();
      cum += weights[i];
      final e = dur == 0 ? 0 : (dur * cum / total).round();
      cuts.add(spans[i].cutEnd);
      starts.add(s);
      ends.add(e < s ? s : e);
    }
    return WordTimeline(cutChars: cuts, startMs: starts, endMs: ends, measured: false);
  }

  /// Relative length of the pause carried by the characters [gap] between two
  /// words. The pause is added to the weight of the word before the gap.
  static double _pauseWeight(String gap, {String prevWord = '', String nextWord = ''}) {
    final trimmed = gap.trim();
    // "3.14" or "1,000": a separator between digits is not a pause.
    if ((trimmed == '.' || trimmed == ',') && _digitsPattern.hasMatch(prevWord) && RegExp(r'^[0-9]').hasMatch(nextWord)) {
      return 0.1;
    }
    // A lone dash between words ("wait — what") is a clause break.
    if (trimmed.isNotEmpty && RegExp(r'^[-\u2013\u2014]+$').hasMatch(trimmed)) return 2.3;
    var weight = 0.0;
    if (gap.contains('.') || gap.contains('!') || gap.contains('?') || gap.contains('\u2026')) {
      weight = 3.4; // sentence end
    } else if (gap.contains(',') || gap.contains(';') || gap.contains(':')) {
      weight = 2.0; // short clause break
    } else if (trimmed.isNotEmpty) {
      weight = 0.3; // quotes, brackets or a slash around a word
    }
    if (gap.contains('\n') && weight < 2.9) weight = 2.9; // line break
    return weight;
  }
}
