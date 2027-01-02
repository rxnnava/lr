// ignore_for_file: prefer_interpolation_to_compose_strings, depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_reader/core/app_controller.dart';
import 'package:lumen_reader/core/callum_tts.dart';
import 'package:lumen_reader/core/chatterbox_tts.dart';
import 'package:lumen_reader/core/edge_tts.dart';
import 'package:lumen_reader/core/elevenlabs_api.dart';
import 'package:lumen_reader/core/epub.dart';
import 'package:lumen_reader/core/gradio_tts.dart';
import 'package:lumen_reader/core/kitten_tts.dart';
import 'package:lumen_reader/core/neutts_clones.dart';
import 'package:lumen_reader/core/neutts_tts.dart';
import 'package:lumen_reader/core/playback.dart';
import 'package:lumen_reader/core/pronunciation.dart';
import 'package:lumen_reader/core/scope.dart';
import 'package:lumen_reader/core/supertonic_tts.dart';
import 'package:lumen_reader/core/wav_join.dart';
import 'package:lumen_reader/core/word_timing.dart';
import 'package:lumen_reader/main.dart';
import 'package:lumen_reader/models.dart';
import 'package:lumen_reader/screens/epub_import.dart';
import 'package:lumen_reader/screens/library_screen.dart';
import 'package:lumen_reader/screens/reader_screen.dart';
import 'package:lumen_reader/screens/text_import_screen.dart';
import 'package:lumen_reader/theme.dart';
import 'package:lumen_reader/widgets/glass.dart';
import 'package:lumen_reader/widgets/native_glass.dart';
import 'package:lumen_reader/widgets/tab_glyph.dart';
import 'package:lumen_reader/widgets/voice_picker.dart';

Book _book(String id, {List<String>? paragraphs}) => Book(
      id: id,
      title: 'Book $id',
      source: BookSource.text,
      paragraphs: paragraphs ?? const ['One.', 'Two.', 'Three.'],
    );

/// Builds a minimal 16-bit mono PCM WAV with [samples] sample frames.
Uint8List _wav(int samples, {int rate = 24000}) {
  final dataLen = samples * 2;
  final b = BytesBuilder();
  void le32(int v) => b.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
  b.add('RIFF'.codeUnits);
  le32(36 + dataLen);
  b.add('WAVE'.codeUnits);
  b.add('fmt '.codeUnits);
  le32(16);
  b.add([1, 0, 1, 0]);
  le32(rate);
  le32(rate * 2);
  b.add([2, 0, 16, 0]);
  b.add('data'.codeUnits);
  le32(dataLen);
  b.add(List<int>.generate(dataLen, (i) => (i * 7) & 0xff));
  return b.takeBytes();
}

int _le32(Uint8List b, int off) => b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);

/// Builds a minimal EPUB 3 file tree as text entries. [chapters] are written
/// under OEBPS/text unless an [href] (relative to OEBPS) is given.
Map<String, String> _epubEntries({
  String title = 'The Clockwork Garden',
  String creator = 'Ada Lovelace',
  String language = 'en',
  List<({String id, String body, String? properties, String? href})> chapters = const [],
  bool includeSpine = true,
  bool includeContainer = true,
  String opfPath = 'OEBPS/content.opf',
}) {
  final manifest = StringBuffer();
  final spine = StringBuffer();
  final entries = <String, String>{'mimetype': 'application/epub+zip'};
  final baseDir = opfPath.contains('/') ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1) : '';
  for (final c in chapters) {
    final href = c.href ?? 'text/${c.id}.xhtml';
    final resolved = Uri.decodeFull('$baseDir$href');
    entries[resolved] = '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>${c.id}</title><style>p{color:red}</style></head>'
        '<body>${c.body}</body></html>';
    manifest.write('<item id="${c.id}" href="$href" media-type="application/xhtml+xml"'
        '${c.properties != null ? ' properties="${c.properties}"' : ''}/>');
    if (includeSpine) spine.write('<itemref idref="${c.id}"/>');
  }
  if (includeContainer) {
    entries['META-INF/container.xml'] = '<?xml version="1.0"?>'
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="$opfPath" media-type="application/oebps-package+xml"/></rootfiles></container>';
  }
  entries[opfPath] = '<?xml version="1.0" encoding="utf-8"?>'
      '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
      '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:identifier id="id">test-book</dc:identifier>'
      '${title.isNotEmpty ? '<dc:title>$title</dc:title>' : ''}'
      '${creator.isNotEmpty ? '<dc:creator>$creator</dc:creator>' : ''}'
      '${language.isNotEmpty ? '<dc:language>$language</dc:language>' : ''}'
      '</metadata><manifest>$manifest</manifest><spine>$spine</spine></package>';
  return entries;
}

Uint8List _zipOf(Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((name, bytes) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

Uint8List _epubOf(Map<String, String> entries) => _zipOf({
      for (final e in entries.entries) e.key: utf8.encode(e.value),
    });

const _gradioBase = 'https://kittenml-kittentts-demo.hf.space';

/// Global position of the centre of character [index] inside the rendered
/// paragraph [paragraph] (used to aim taps at a specific word).
Offset _charCenter(WidgetTester tester, String paragraph, int index) {
  final render = tester.renderObject<RenderParagraph>(
    find.descendant(of: find.text(paragraph), matching: find.byType(RichText)),
  );
  final box = render.getBoxesForSelection(TextSelection(baseOffset: index, extentOffset: index + 1)).first;
  final rect = Rect.fromLTRB(box.left, box.top, box.right, box.bottom);
  return render.localToGlobal(rect.center);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Word timing', () {
    test('wordSpans finds words, keeps apostrophes and skips punctuation', () {
      final spans = wordSpans("Hello, brave new world! Don't stop.");
      expect(spans.length, 6);
      expect(spans.map((s) => s.index).toList(), [0, 1, 2, 3, 4, 5]);
      const text = "Hello, brave new world! Don't stop.";
      expect(spans.map((s) => text.substring(s.start, s.end)).toList(), ['Hello', 'brave', 'new', 'world', "Don't", 'stop']);
      // Trailing punctuation travels with its word; whitespace is skipped.
      expect(spans.map((s) => text.substring(s.start, s.cutEnd)).toList(), ['Hello,', 'brave', 'new', 'world!', "Don't", 'stop.']);
      expect(wordSpans('   ...  '), isEmpty);
    });

    test('snapToWordEnd never cuts inside a word', () {
      const text = 'Hello brave world';
      expect(snapToWordEnd(text, 0), 0);
      expect(snapToWordEnd(text, 3), 0); // inside "Hello"
      expect(snapToWordEnd(text, 5), 5); // end of "Hello"
      expect(snapToWordEnd(text, 8), 6); // "Hello " but not into "brave"
      expect(snapToWordEnd(text, 10), 6);
      expect(snapToWordEnd(text, 11), 11);
      expect(snapToWordEnd(text, 13), 12);
      expect(snapToWordEnd(text, 17), 17);
      expect(snapToWordEnd(text, 999), text.length);
      // Safe cuts are word starts and word ends including trailing punctuation,
      // so "two." can never be split into "two" and ".".
      expect(snapToWordEnd('Para two.', 5), 5);
      expect(snapToWordEnd('Para two.', 6), 5);
      expect(snapToWordEnd('Para two.', 8), 5); // inside "two." -> back to "two"
      expect(snapToWordEnd('Para two.', 9), 9); // whole "two." including the full stop
      expect(snapToWordEnd('Para two.', 4), 4);
      expect(snapToWordEnd('Para two.', 3), 0);
      expect(snapToWordEnd('   ', 2), 0);
      // A cut that carries punctuation is always legal for its own word.
      for (final cut in [4, 5, 9]) {
        expect(snapToWordEnd('Para two.', cut), cut);
      }
    });

    test('wordIndexAtCut and normalizeWord', () {
      final spans = wordSpans('Alpha beta gamma');
      expect(wordIndexAtCut(spans, 0), -1);
      expect(wordIndexAtCut(spans, 4), -1);
      expect(wordIndexAtCut(spans, 5), 0);
      expect(wordIndexAtCut(spans, 10), 1);
      expect(wordIndexAtCut(spans, 100), 2);
      expect(normalizeWord("Don't,"), 'dont');
      expect(normalizeWord('Café!'), 'café');
      expect(normalizeWord('  /ˈrɛd/ '), 'rɛd');
      expect(normalizeWord('ðə'), 'ðə');
    });

    test('wordSpans keeps special characters inside words and numbers', () {
      const text = "Well-known C++ and R&B fans use and/or #hashtags with 24/7 A.I. — really!";
      final spans = wordSpans(text);
      expect(
        spans.map((s) => text.substring(s.start, s.end)).toList(),
        ['Well-known', 'C++', 'and', 'R&B', 'fans', 'use', 'and/or', '#hashtags', 'with', '24/7', 'A.I', 'really'],
      );
      // Trailing punctuation still travels with the word it follows.
      expect(text.substring(spans[0].start, spans[0].cutEnd), 'Well-known');
      expect(text.substring(spans[1].start, spans[1].cutEnd), 'C++');
      expect(text.substring(spans[9].start, spans[9].cutEnd), '24/7');
      expect(text.substring(spans[10].start, spans[10].cutEnd), 'A.I.');
      expect(text.substring(spans[11].start, spans[11].cutEnd), 'really!');
      // A symbol with no word around it is still not a word.
      expect(wordSpans(' + # @ '), isEmpty);
    });

    test('punctuation stays attached to its word in measured timelines', () {
      const text = 'Wait, "stop." Now go!';
      final tl = WordTimeline.fromTimings(text, const [
        WordTiming(startMs: 0, endMs: 300, text: 'Wait'),
        WordTiming(startMs: 350, endMs: 800, text: 'stop'),
        WordTiming(startMs: 900, endMs: 1100, text: 'Now'),
        WordTiming(startMs: 1150, endMs: 1400, text: 'go'),
      ])!;
      expect(tl.cutChars, [5, 13, 17, 21]);
      expect(tl.cutChars.map((c) => text.substring(0, c)).toList(), [
        'Wait,',
        'Wait, "stop."',
        'Wait, "stop." Now',
        'Wait, "stop." Now go!',
      ]);
      // The previous word, punctuation and all, stays lit until the next starts.
      expect(tl.charsAtMs(0), 5);
      expect(tl.charsAtMs(300), 5);
      expect(tl.charsAtMs(349), 5);
      expect(tl.charsAtMs(350), 13);
      expect(tl.charsAtMs(899), 13);
      expect(tl.charsAtMs(900), 17);
      expect(tl.charsAtMs(1149), 17);
      expect(tl.charsAtMs(1150), 21);
      expect(tl.charsAtMs(5000), 21);
      // Every cut is also a legal whole-word cut for snapping.
      for (final cut in tl.cutChars) {
        expect(snapToWordEnd(text, cut), cut);
      }
    });

    test('wordCutAtEnd maps on-device word ends onto punctuation-inclusive cuts', () {
      const text = 'Hello, brave world!';
      expect(wordCutAtEnd(text, 0), 0);
      expect(wordCutAtEnd(text, 4), 0); // "Hello" not finished yet
      expect(wordCutAtEnd(text, 5), 6); // "Hello" -> "Hello,"
      expect(wordCutAtEnd(text, 6), 6);
      expect(wordCutAtEnd(text, 11), 6); // inside "brave"
      expect(wordCutAtEnd(text, 12), 12); // "brave"
      expect(wordCutAtEnd(text, 13), 12); // inside "world"
      expect(wordCutAtEnd(text, 18), 19); // "world" -> "world!"
      expect(wordCutAtEnd(text, 99), 19);
      expect(wordCutAtEnd('...', 3), 0);
    });

    test('wordIndexAtChar and wordStartAtChar pick the nearest word for a tap', () {
      const text = 'Hello, brave world!';
      expect(wordIndexAtChar(text, 0), 0);
      expect(wordIndexAtChar(text, 4), 0);
      expect(wordIndexAtChar(text, 5), 0); // on the comma -> still "Hello"
      expect(wordIndexAtChar(text, 6), 1); // space after the comma -> closer to "brave"
      expect(wordIndexAtChar(text, 7), 1);
      expect(wordIndexAtChar(text, 11), 1);
      expect(wordIndexAtChar(text, 12), 1); // tie -> earlier word
      expect(wordIndexAtChar(text, 13), 2);
      expect(wordIndexAtChar(text, 18), 2);
      expect(wordIndexAtChar(text, 40), 2);
      expect(wordStartAtChar(text, 5), 0);
      expect(wordStartAtChar(text, 6), 7);
      expect(wordStartAtChar(text, 12), 7);
      expect(wordStartAtChar(text, 13), 13);
      expect(wordStartAtChar(text, 40), 13);
      expect(wordIndexAtChar('  ... ', 3), -1);
      expect(wordStartAtChar('  ... ', 3), 0);
      expect(wordStartAtChar('', 0), 0);
    });

    test('estimate gives punctuation pauses to the word before them', () {
      // "End." keeps the highlight, full stop included, through the pause.
      final tl = WordTimeline.estimate('End. Next', 1000);
      expect(tl.cutChars, [4, 9]);
      expect(tl.startMs.first, 0);
      expect(tl.startMs[1], inExclusiveRange(500, 1000));
      expect(tl.endMs[1], 1000);
      expect(tl.charsAtMs(tl.startMs[1] - 1), 4);
      expect(tl.charsAtMs(tl.startMs[1]), 9);
    });

    test('decimals and thousands separators stay inside one word', () {
      const text = 'Add 3.14 now, then 1,000 more.';
      final spans = wordSpans(text);
      expect(spans.map((s) => text.substring(s.start, s.end)).toList(), ['Add', '3.14', 'now', 'then', '1,000', 'more']);
      expect(text.substring(spans[1].start, spans[1].cutEnd), '3.14');
      expect(text.substring(spans[2].start, spans[2].cutEnd), 'now,');
      expect(text.substring(spans[5].start, spans[5].cutEnd), 'more.');
      expect(WordTimeline.estimate('Add 3.14 now', 1500).wordCount, 3);
    });

    test('WordTimeline.fromTimings maps real word boundaries to whole-word cuts', () {
      const text = 'Hello brave world';
      final timings = const [
        WordTiming(startMs: 100, endMs: 400, text: 'Hello'),
        WordTiming(startMs: 420, endMs: 800, text: 'brave'),
        WordTiming(startMs: 820, endMs: 1200, text: 'world'),
      ];
      final tl = WordTimeline.fromTimings(text, timings)!;
      expect(tl.measured, isTrue);
      expect(tl.wordCount, 3);
      expect(tl.cutChars, [5, 11, 17]);
      expect(tl.charsAtMs(0), 0);
      expect(tl.charsAtMs(99), 0);
      expect(tl.charsAtMs(100), 5);
      expect(tl.charsAtMs(419), 5);
      expect(tl.charsAtMs(420), 11);
      expect(tl.charsAtMs(900), 17);
      expect(tl.charsAtMs(5000), 17);
      // Never a cut in the middle of a word.
      for (final cut in tl.cutChars) {
        expect(snapToWordEnd(text, cut), cut);
      }
    });

    test('WordTimeline.fromTimings tolerates mismatched timings and returns null when hopeless', () {
      const text = 'Hello brave world';
      // Missing the last word: the tail highlights with the previous word.
      final partial = WordTimeline.fromTimings(text, const [
        WordTiming(startMs: 0, endMs: 300, text: 'Hello'),
        WordTiming(startMs: 310, endMs: 600, text: 'brave'),
      ]);
      expect(partial, isNotNull);
      expect(partial!.cutChars, [5, 11, 17]);
      expect(partial.measured, isTrue);
      // Completely unrelated timings fall back to the estimate.
      expect(WordTimeline.fromTimings(text, const [WordTiming(startMs: 0, endMs: 100, text: 'zzz')]), isNull);
      expect(WordTimeline.fromTimings('', const [WordTiming(startMs: 0, endMs: 100, text: 'a')]), isNull);
    });

    test('WordTimeline.estimate is weighted, measured=false and needs a real duration', () {
      const text = 'Short. A much longer sentence follows here';
      final tl = WordTimeline.estimate(text, 4000);
      expect(tl.isEmpty, isFalse);
      expect(tl.measured, isFalse);
      final spans = wordSpans(text);
      expect(tl.wordCount, spans.length);
      expect(tl.cutChars, spans.map((s) => s.cutEnd).toList());
      expect(tl.startMs.first, 0);
      expect(tl.endMs.last, 4000);
      // Starts never go backwards and every word ends on its own cut.
      for (var i = 0; i < tl.wordCount; i++) {
        expect(tl.endMs[i], greaterThanOrEqualTo(tl.startMs[i]));
        if (i > 0) expect(tl.startMs[i], greaterThanOrEqualTo(tl.startMs[i - 1]));
      }
      expect(tl.charsAtMs(0), tl.cutChars.first);
      // No duration yet -> nothing highlighted.
      expect(WordTimeline.estimate(text, 0).isEmpty, isTrue);
      expect(WordTimeline.estimate(text, 100).isEmpty, isTrue);
      expect(WordTimeline.estimate('   ', 4000).isEmpty, isTrue);
    });

    test('WordTiming JSON round-trips through the sidecar format', () {
      final list = const [
        WordTiming(startMs: 0, endMs: 375, text: 'Hello'),
        WordTiming(startMs: 400, endMs: 800, text: 'world'),
      ];
      final decoded = jsonDecode(jsonEncode(list.map((w) => w.toJson()).toList()));
      final back = WordTiming.parseList(decoded);
      expect(back.length, 2);
      expect(back[0].startMs, 0);
      expect(back[0].endMs, 375);
      expect(back[0].text, 'Hello');
      expect(back[1].startMs, 400);
      expect(back[1].endMs, 800);
      // Malformed entries are skipped instead of throwing.
      final messy = WordTiming.parseList([
        {'s': 10, 'e': 5, 't': 'x'},
        {'s': 'nope', 'e': 3},
        'junk',
        {'s': 20, 'e': 30},
      ]);
      expect(messy.length, 2);
      expect(messy[0].endMs, 10); // clamped to the start
      expect(messy[1].endMs, 30);
      expect(WordTiming.parseList({'not': 'a list'}), isEmpty);
    });
  });

  group('Edge word boundaries', () {
    test('parseMetadata converts 100 ns ticks to milliseconds and keeps word order', () {
      final payload = jsonEncode({
        'Metadata': [
          {
            'Type': 'WordBoundary',
            'Data': {
              'Offset': 1000000,
              'Duration': 3750000,
              'text': {'Text': 'Hello', 'Length': 5, 'BoundaryType': 'WordBoundary'},
            },
          },
          {
            'Type': 'SentenceBoundary',
            'Data': {'Offset': 0, 'Duration': 1000, 'text': {'Text': 'ignored'}},
          },
          {
            'Type': 'WordBoundary',
            'Data': {'Offset': 5000000, 'Duration': 2500000, 'text': {'Text': 'world'}},
          },
          {
            'Type': 'WordBoundary',
            'Data': {'Offset': 6000000, 'Duration': 2500000, 'text': {'Text': 'earlier'}},
          },
        ],
      });
      final words = EdgeTts.parseMetadata(payload);
      expect(words.length, 3);
      expect(words[0].text, 'Hello');
      expect(words[0].startMs, 100);
      expect(words[0].endMs, 475);
      expect(words[1].text, 'world');
      expect(words[1].startMs, 500);
      expect(words[1].endMs, 750);
      expect(words[2].text, 'earlier');
      expect(words[2].startMs, 600);
      expect(words[2].endMs, 850);
      expect(EdgeTts.parseMetadata('not json'), isEmpty);
      expect(EdgeTts.parseMetadata('{"Metadata":"nope"}'), isEmpty);
    });

    test('parsed boundaries drive a measured timeline for the reader', () {
      const text = 'Hello world';
      final payload = jsonEncode({
        'Metadata': [
          {
            'Type': 'WordBoundary',
            'Data': {'Offset': 1000000, 'Duration': 3750000, 'text': {'Text': 'Hello'}},
          },
          {
            'Type': 'WordBoundary',
            'Data': {'Offset': 5000000, 'Duration': 2500000, 'text': {'Text': 'world'}},
          },
        ],
      });
      final tl = WordTimeline.fromTimings(text, EdgeTts.parseMetadata(payload))!;
      expect(tl.measured, isTrue);
      expect(tl.cutChars, [5, 11]);
      expect(tl.charsAtMs(350), 5);
      expect(tl.charsAtMs(50), 0);
      expect(tl.charsAtMs(520), 11);
    });
  });

  group('splitForTts', () {
    test('returns short text as a single piece and ignores blank text', () {
      expect(splitForTts('   ', 100), isEmpty);
      expect(splitForTts('Short and sweet.', 100), ['Short and sweet.']);
    });

    test('prefers sentence boundaries and keeps every piece within the limit', () {
      const s1 = 'The quick brown fox jumps over the lazy dog.';
      const s2 = 'Then it rests under the tall green tree for a while.';
      final pieces = splitForTts(s1 + ' ' + s2, 60);
      expect(pieces.length, 2);
      expect(pieces[0], s1);
      expect(pieces[1], s2);
      for (final p in pieces) {
        expect(p.length, lessThanOrEqualTo(60));
      }
      expect(pieces.join(' '), s1 + ' ' + s2);
    });

    test('splits long sentences at word boundaries only', () {
      const words = 'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu';
      final parts = splitForTts(words, 20);
      expect(parts.length, greaterThan(2));
      for (final p in parts) {
        expect(p.length, lessThanOrEqualTo(20));
        expect(p, p.trim());
        expect(words.contains(p), isTrue);
      }
      expect(parts.join(' '), words);
      // A single word longer than the limit is cut, never dropped.
      final long = splitForTts('a ' + 'x' * 30 + ' b', 20);
      expect(long.join('').replaceAll(' ', '').length, 32);
    });
  });

  group('joinWav', () {
    test('concatenates matching PCM clips into one valid RIFF file', () {
      final a = _wav(10);
      final b = _wav(20);
      final joined = joinWav([a, b])!;
      expect(joined.length, 44 + 60);
      expect(String.fromCharCodes(joined.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(joined.sublist(8, 12)), 'WAVE');
      expect(_le32(joined, 4), joined.length - 8);
      expect(_le32(joined, 40), 60);
      expect(joined.sublist(44, 64), a.sublist(44));
      expect(joined.sublist(64), b.sublist(44));
    });

    test('rejects mismatched formats, non-WAV data and empty input', () {
      expect(joinWav([_wav(5, rate: 24000), _wav(5, rate: 16000)]), isNull);
      expect(joinWav([Uint8List.fromList([1, 2, 3, 4])]), isNull);
      expect(joinWav([_wav(5), Uint8List.fromList([0, 0, 0, 0])]), isNull);
      expect(joinWav([]), isNull);
      final a = _wav(5);
      expect(joinWav([a]), same(a));
    });
  });

  group('GradioSpace', () {
    http.Response sse(String body) => http.Response(body, 200, headers: {'content-type': 'text/event-stream'});

    test('runs the call, follows the event stream, sends the token and downloads the clip', () async {
      final audio = Uint8List.fromList(List<int>.generate(64, (i) => i));
      final seen = <String>[];
      String? auth;
      final client = MockClient((request) async {
        final url = request.url.toString();
        seen.add(request.method + ' ' + url);
        if (request.method == 'POST' && url == _gradioBase + '/gradio_api/call/synthesize') {
          auth = request.headers['Authorization'];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['data'], ['Hello', 'kitten-tts-2', 'henry_en', 1.0, 'en']);
          return http.Response(jsonEncode({'event_id': 'evt1'}), 200);
        }
        if (request.method == 'GET' && url == _gradioBase + '/gradio_api/call/synthesize/evt1') {
          return sse(
            'event: generating\n'
            'data: null\n\n'
            'event: complete\n'
            'data: [null, {"path":"/tmp/out.wav","url":"' + _gradioBase + '/gradio_api/file=/tmp/out.wav","meta":{"_type":"gradio.FileData"}}]\n\n',
          );
        }
        if (url == _gradioBase + '/gradio_api/file=/tmp/out.wav') {
          return http.Response.bytes(audio, 200);
        }
        return http.Response('not found', 404);
      });
      final res = await GradioSpace.run(
        baseUrl: _gradioBase,
        apiName: 'synthesize',
        data: ['Hello', 'kitten-tts-2', 'henry_en', 1.0, 'en'],
        label: 'Kitten TTS 2',
        token: 'hf_secret',
        client: client,
      );
      expect(res.bytes, audio);
      expect(auth, 'Bearer hf_secret');
      expect(seen, [
        'POST ' + _gradioBase + '/gradio_api/call/synthesize',
        'GET ' + _gradioBase + '/gradio_api/call/synthesize/evt1',
        'GET ' + _gradioBase + '/gradio_api/file=/tmp/out.wav',
      ]);
    });

    test('no token means no Authorization header', () async {
      String? auth = 'unset';
      final client = MockClient((request) async {
        auth = request.headers['Authorization'];
        if (request.url.path.endsWith('/synthesize')) return http.Response(jsonEncode({'event_id': 'e'}), 200);
        if (request.url.path.endsWith('/e')) return sse('event: complete\ndata: [null]\n\n');
        return http.Response('x', 200);
      });
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'synthesize', data: ['x'], label: 'Kitten TTS 2', client: client),
        throwsA(isA<GradioTtsException>()),
      );
      expect(auth, isNull);
    });

    test('ZeroGPU quota errors are explained per engine and token state', () async {
      const quota = 'You have exceeded your ZeroGPU runs limit. Authenticate with a Hugging Face token to continue.';
      MockClient failing(String event) => MockClient((request) async {
            if (request.method == 'POST') return http.Response(jsonEncode({'event_id': 'e1'}), 200);
            return sse('event: ' + event + '\ndata: ' + jsonEncode({'error': quota}) + '\n\n');
          });

      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'generate', data: [], label: 'Chatterbox Turbo', freeGpu: true, client: failing('error')),
        throwsA(isA<GradioTtsException>().having(
          (e) => e.message,
          'message',
          allOf(contains('no anonymous GPU quota'), contains('Hugging Face token'), contains('Kitten TTS 2')),
        )),
      );
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'generate', data: [], label: 'Chatterbox Turbo', freeGpu: true, token: 'hf_x', client: failing('error')),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('out of GPU quota'))),
      );
      // A plain data frame with an error object is handled the same way.
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'synthesize', data: [], label: 'Kitten TTS 2', client: failing('generating')),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('free server quota'))),
      );
      // Non-quota errors keep the server message.
      final other = MockClient((request) async {
        if (request.method == 'POST') return http.Response(jsonEncode({'event_id': 'e1'}), 200);
        return sse('event: error\ndata: ' + jsonEncode({'error': 'Voice not found'}) + '\n\n');
      });
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'synthesize', data: [], label: 'Kitten TTS 2', client: other),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('Voice not found'))),
      );
    });

    test('HTTP status and unexpected audio hosts produce friendly errors', () async {
      final busy = MockClient((request) async => http.Response('busy', 503));
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'synthesize', data: [], label: 'Kitten TTS 2', client: busy),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('waking up or busy'))),
      );
      final evil = MockClient((request) async {
        if (request.method == 'POST') return http.Response(jsonEncode({'event_id': 'e1'}), 200);
        if (request.url.path.endsWith('/e1')) {
          return sse('event: complete\ndata: [null, {"path":"/x.wav","url":"https://evil.example/x.wav"}]\n\n');
        }
        return http.Response('nope', 404);
      });
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'synthesize', data: [], label: 'Kitten TTS 2', client: evil),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('unexpected audio address'))),
      );
      final noAudio = MockClient((request) async {
        if (request.method == 'POST') return http.Response(jsonEncode({'event_id': 'e1'}), 200);
        return sse('event: complete\ndata: ["The Space is asleep"]\n\n');
      });
      await expectLater(
        GradioSpace.run(baseUrl: _gradioBase, apiName: 'synthesize', data: ['Hi'], label: 'Kitten TTS 2', client: noAudio),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', allOf(contains('returned no audio'), contains('The Space is asleep')))),
      );
    });
  });

  group('Free human-like voices', () {
    test('voice catalogues expose the free engines', () {
      expect(KittenTts.voices.length, 100);
      expect(KittenTts.voices.any((v) => v.id == 'henry_en' && v.name == 'Henry'), isTrue);
      expect(KittenTts.voices.any((v) => v.id == 'victoria_en' && v.name == 'Victoria'), isTrue);
      expect(KittenTts.voices.any((v) => v.id == 'saoirse_en'), isTrue);
      expect(KittenTts.voices.map((v) => v.id).toSet().length, KittenTts.voices.length);
      expect(KittenTts.isKnownVoice('henry_en'), isTrue);
      expect(KittenTts.isKnownVoice('nope_en'), isFalse);

      expect(SupertonicTts.voices.length, 10);
      expect(SupertonicTts.voices.first.id, 'M1');
      expect(SupertonicTts.voices.first.name, 'Male 1');
      expect(SupertonicTts.voices.any((v) => v.id == 'F5' && v.name == 'Female 5' && v.gender == 'Female'), isTrue);

      expect(ChatterboxTts.voices.length, 1);
      expect(ChatterboxTts.voices.first.id, 'turbo');
      expect(ChatterboxTts.voices.first.engine, 'chatterbox');
      // The payload mirrors the Space's /generate signature (no reference audio).
      expect(ChatterboxTts.payload('Hi there'), ['Hi there', null, 0.8, 0, 0.0, 0.95, 1000, 1.2, true]);
    });

    test('Callum-like is a free tuned Edge preset that persists and keeps speed in the player', () async {
      expect(CallumTts.presets.map((p) => p.id).toList(), ['warm', 'deep', 'calm']);
      expect(CallumTts.presets.map((p) => p.name).toList(), ['Warm Narrator', 'Deep Narrator', 'Calm Narrator']);
      expect(CallumTts.voices.length, 3);
      expect(CallumTts.voices.every((v) => v.engine == 'callum' && v.callumLike && v.gender == 'Male'), isTrue);
      expect(CallumTts.presetById('nope').id, 'warm');

      final ssml = CallumTts.buildSsml('Hello there', CallumTts.presetById('warm'));
      expect(ssml, contains('en-GB-RyanNeural'));
      expect(ssml, contains('rate="-7%"'));
      expect(ssml, contains('pitch="-8Hz"'));
      expect(ssml, contains('Hello there'));
      expect(CallumTts.buildSsml('Hi', CallumTts.presetById('deep')), allOf(contains('rate="-12%"'), contains('pitch="-16Hz"')));

      final app = AppController();
      await app.load();
      app.setEngine('callum');
      expect(app.activeEngineLabel, 'Callum-like');
      expect(app.activeVoiceLabel, 'Warm Narrator');
      expect(app.engineSupportsPitch, isFalse);
      expect(app.pitchLabel, 'Not supported');
      expect(app.pitchSupportNote, contains('own pitch and pace'));
      expect(app.engineUsesNativeSpeed, isFalse);

      app.selectCallumVoice(CallumTts.voices[1]);
      expect(app.engine, 'callum');
      expect(app.callumPresetId, 'deep');
      expect(app.callumPresetName, 'Deep Narrator');
      expect(app.activeVoiceLabel, 'Deep Narrator');
      expect(app.activeSpeed, 1.0);
      app.setActiveSpeed(1.4);
      expect(app.cloudSpeed, 1.4);
      expect(app.activeSpeed, 1.4);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lumen.v2.engine'), 'callum');
      expect(prefs.getString('lumen.v2.callumVoice'), 'deep');
      expect(prefs.getString('lumen.v2.callumVoiceName'), 'Deep Narrator');
      expect(prefs.getDouble('lumen.v2.cloudSpeed'), 1.4);

      final again = AppController();
      await again.load();
      expect(again.engine, 'callum');
      expect(again.callumPresetId, 'deep');
      expect(again.callumPresetName, 'Deep Narrator');
      expect(again.activeVoiceLabel, 'Deep Narrator');
      expect(again.activeEngineLabel, 'Callum-like');
    });

    test('engines without native speed parameters play at 1.0 and scale in the player', () async {
      final app = AppController();
      await app.load();
      expect(app.engine, 'edge');
      expect(app.engineUsesNativeSpeed, isTrue);

      for (final id in ['kitten', 'supertonic', 'chatterbox']) {
        app.setEngine(id);
        expect(app.engineUsesNativeSpeed, isFalse, reason: id);
        expect(app.activeSpeed, 1.0);
        expect(app.pitchSupportNote, contains('no pitch control'));
      }
      app.setEngine('kitten');
      app.setActiveSpeed(1.5);
      expect(app.cloudSpeed, 1.5);
      expect(app.activeSpeed, 1.5);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('lumen.v2.cloudSpeed'), 1.5);
      // One shared cloud speed for all three Space engines.
      app.setEngine('chatterbox');
      expect(app.activeSpeed, 1.5);
      app.setActiveSpeed(3.0);
      expect(app.cloudSpeed, 2.0); // clamped

      app.setEngine('kokoro');
      expect(app.engineUsesNativeSpeed, isTrue);
      app.setActiveSpeed(1.25);
      expect(app.kokoroSpeed, 1.25);
      expect(app.cloudSpeed, 2.0);
    });

    test('voice choice, engine and Hugging Face token persist across reloads', () async {
      final app = AppController();
      await app.load();
      app.selectKittenVoice(KittenTts.voices.firstWhere((v) => v.id == 'victoria_en'));
      expect(app.engine, 'kitten');
      expect(app.activeVoiceLabel, 'Victoria');
      expect(app.activeEngineLabel, 'Kitten TTS 2');

      app.selectSupertonicVoice(SupertonicTts.voices.firstWhere((v) => v.id == 'F2'));
      expect(app.engine, 'supertonic');
      expect(app.activeVoiceLabel, 'Female 2');
      expect(app.activeEngineLabel, 'Supertonic 3');

      app.selectChatterboxVoice(ChatterboxTts.voices.first);
      expect(app.engine, 'chatterbox');
      expect(app.activeEngineLabel, 'Chatterbox Turbo');

      app.setHfToken('  hf_testtoken  ');
      expect(app.hfToken, 'hf_testtoken');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lumen.v2.hfToken'), 'hf_testtoken');
      expect(prefs.getString('lumen.v2.kittenVoice'), 'victoria_en');
      expect(prefs.getString('lumen.v2.supertonicVoice'), 'F2');

      final again = AppController();
      await again.load();
      expect(again.engine, 'chatterbox');
      expect(again.kittenVoice, 'victoria_en');
      expect(again.kittenVoiceName, 'Victoria');
      expect(again.supertonicVoice, 'F2');
      expect(again.supertonicVoiceName, 'Female 2');
      expect(again.chatterboxVoice, 'turbo');
      expect(again.hfToken, 'hf_testtoken');

      again.setHfToken('');
      expect(again.hfToken, '');
      expect(prefs.getString('lumen.v2.hfToken'), isNull);
    });

    test('unknown engine ids fall back to Edge and pitch stays unsupported for the new engines', () async {
      SharedPreferences.setMockInitialValues({'lumen.v2.engine': 'made-up'});
      final app = AppController();
      await app.load();
      expect(app.engine, 'edge');
      for (final id in ['kokoro', 'kitten', 'supertonic', 'chatterbox']) {
        app.setEngine(id);
        expect(app.engineSupportsPitch, isFalse, reason: id);
        expect(app.pitchLabel, 'Not supported');
        expect(app.pitchSupportNote, contains('no pitch control'));
      }
      app.setEngine('edge');
      expect(app.engineSupportsPitch, isTrue);
    });
  });

  group('Sleep timer', () {
    test('timed sleep timer exposes its end time and clears itself when it fires', () {
      fakeAsync((async) {
        final playback = PlaybackController(enableAudio: false);
        expect(playback.hasSleepTimer, isFalse);
        expect(playback.sleepTimerEndsAt, isNull);
        expect(playback.sleepTimerMinutes, isNull);
        expect(playback.sleepTimerRemaining, isNull);

        playback.setSleepTimer(const Duration(minutes: 15));
        expect(playback.hasSleepTimer, isTrue);
        expect(playback.sleepTimerMinutes, 15);
        expect(playback.sleepAtParagraphEnd, isFalse);
        final end = playback.sleepTimerEndsAt;
        expect(end, isNotNull);
        expect(end!.difference(DateTime.now()).inMinutes, inInclusiveRange(13, 15));
        expect(playback.sleepTimerRemaining!.inMinutes, inInclusiveRange(13, 15));

        async.elapse(const Duration(minutes: 14));
        expect(playback.hasSleepTimer, isTrue);

        // Fires at 15 minutes: playback pauses and the timer switches off.
        async.elapse(const Duration(minutes: 1, seconds: 1));
        expect(playback.hasSleepTimer, isFalse);
        expect(playback.sleepTimerEndsAt, isNull);
        expect(playback.sleepTimerMinutes, isNull);
        expect(playback.isPlaying, isFalse);
        playback.dispose();
      });
    });

    test('end-of-paragraph mode and timed mode replace each other; Off and stop clear both', () {
      fakeAsync((async) {
        final playback = PlaybackController(enableAudio: false);
        playback.setSleepAtParagraphEnd(true);
        expect(playback.sleepAtParagraphEnd, isTrue);
        expect(playback.hasSleepTimer, isTrue);
        expect(playback.sleepTimerEndsAt, isNull);
        expect(playback.sleepTimerMinutes, isNull);

        playback.setSleepTimer(const Duration(minutes: 10));
        expect(playback.sleepAtParagraphEnd, isFalse);
        expect(playback.sleepTimerMinutes, 10);

        playback.setSleepAtParagraphEnd(true);
        expect(playback.sleepTimerMinutes, isNull);
        expect(playback.sleepTimerEndsAt, isNull);
        expect(playback.sleepAtParagraphEnd, isTrue);
        // The cancelled timed timer must never fire later.
        async.elapse(const Duration(minutes: 11));
        expect(playback.sleepAtParagraphEnd, isTrue);

        playback.setSleepTimer(null);
        expect(playback.hasSleepTimer, isFalse);
        expect(playback.sleepAtParagraphEnd, isFalse);

        playback.setSleepTimer(const Duration(minutes: 5));
        expect(playback.hasSleepTimer, isTrue);
        playback.stop();
        async.flushMicrotasks();
        expect(playback.hasSleepTimer, isFalse);
        expect(playback.sleepTimerMinutes, isNull);
        async.elapse(const Duration(minutes: 6));
        expect(playback.isPlaying, isFalse);
        playback.dispose();
      });
    });

    testWidgets('reader audio bar offers Off, 5-60 minutes and end of paragraph', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      final playback = PlaybackController(enableAudio: false);
      controller.addAndOpen(_book('sleep1', paragraphs: const ['Para zero.', 'Para one.', 'Para two.']));
      controller.updateProgress('sleep1', 1);

      // Mirror LumenApp: rebuild the scope whenever the playback controller notifies.
      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'sleep1')),
        ),
      ));
      await tester.pumpAndSettle();

      // Off state: just the moon icon, no end time.
      expect(find.byIcon(Icons.bedtime_rounded), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d{2}:\d{2}$')), findsNothing);

      await tester.tap(find.byIcon(Icons.bedtime_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Sleep timer'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      for (final m in [5, 10, 15, 30, 45, 60]) {
        expect(find.text(m.toString() + ' minutes'), findsOneWidget);
      }
      expect(find.text('End of paragraph'), findsOneWidget);

      await tester.tap(find.text('15 minutes'));
      await tester.pumpAndSettle();
      expect(playback.sleepTimerMinutes, 15);
      expect(playback.sleepTimerEndsAt, isNotNull);
      final end = playback.sleepTimerEndsAt!;
      final clock = end.hour.toString().padLeft(2, '0') + ':' + end.minute.toString().padLeft(2, '0');
      expect(find.text(clock), findsOneWidget);
      expect(find.text('Sleep timer'), findsNothing);

      await tester.tap(find.byIcon(Icons.bedtime_rounded));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('End of paragraph'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End of paragraph'));
      await tester.pumpAndSettle();
      expect(playback.sleepAtParagraphEnd, isTrue);
      expect(playback.sleepTimerMinutes, isNull);
      expect(find.text('End'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.bedtime_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Off'));
      await tester.pumpAndSettle();
      expect(playback.hasSleepTimer, isFalse);
      expect(playback.sleepAtParagraphEnd, isFalse);
      expect(find.text('End'), findsNothing);
      expect(find.textContaining(RegExp(r'^\d{2}:\d{2}$')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });
  });

  group('Athena branding and Liquid Glass shell', () {
    test('books default to the Athena source label', () {
      final book = Book(id: 'b', title: 'T', source: BookSource.web, paragraphs: const ['x']);
      expect(book.displayAuthor, 'Athena');
      final imported = Book(id: 'c', title: 'T', source: BookSource.text, paragraphs: const ['x']);
      expect(imported.displayAuthor, 'Imported text');
      final novel = Book(id: 'd', title: 'T', source: BookSource.atsuNovel, paragraphs: const ['x']);
      expect(novel.displayAuthor, 'Atsumaru light novel');
    });

    testWidgets('app is titled Athena and About shows version 1.8.0 (build 8)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);
      await tester.pumpWidget(LumenApp(controller: controller, playback: playback));
      await tester.pumpAndSettle();

      expect(find.text('Athena'), findsWidgets);
      expect(find.text('Lumen Reader'), findsNothing);
      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Athena');

      // Glass surfaces are built from LiquidGlass.
      expect(find.byType(LiquidGlass), findsWidgets);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Version 1.8.0 (build 8)'),
        300,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Athena'), findsWidgets);
      expect(find.text('Version 1.8.0 (build 8)'), findsOneWidget);

      // LumenApp owns and disposes the controller it was given.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      playback.dispose();
    });

    testWidgets('selector pill drags across tabs, switches live and snaps to the nearest tab', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);
      await tester.pumpWidget(LumenApp(controller: controller, playback: playback));
      await tester.pumpAndSettle();

      final handle = tester.ensureSemantics();
      final pill = find.byKey(const ValueKey('tab-selector-pill'));
      expect(pill, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Home tab')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Library tab')), findsOneWidget);
      expect(tester.widget<AnimatedPositioned>(pill).left, closeTo(5.0, 0.01));

      // Colours: the tab the pill is on is drawn in the accent colour, the
      // others in plain text ink.
      final accent = Theme.of(tester.element(find.byKey(const ValueKey('tab-icon-home'))))
          .extension<LumenColors>()!
          .accent;
      Color iconColor(String id) =>
          tester.widget<TabGlyph>(find.byKey(ValueKey('tab-icon-$id'))).color;
      Color labelColor(String id) =>
          tester.widget<Text>(find.byKey(ValueKey('tab-label-$id'))).style!.color!;
      expect(iconColor('home'), accent);
      expect(labelColor('home'), accent);
      expect(iconColor('library'), isNot(accent));

      // At rest the soft tinted pill is shown behind the icons, and the clear
      // drop that lives on top of them is offstage (not painted at all).
      final restFade = tester.widget<AnimatedOpacity>(
        find.descendant(of: find.byKey(const ValueKey('tab-rest-pill')), matching: find.byType(AnimatedOpacity)),
      );
      expect(restFade.opacity, 1.0);
      final restFill = tester.widget<DecoratedBox>(find.byKey(const ValueKey('tab-rest-pill-fill')));
      final restColor = (restFill.decoration as BoxDecoration).color!;
      expect(restColor.a, greaterThan(0.5), reason: 'the resting pill has a soft tinted fill');
      final dropVisibility = tester.widget<Visibility>(
        find.descendant(of: pill, matching: find.byType(Visibility)),
      );
      expect(dropVisibility.visible, isFalse);

      // Start on the Home tab and drag right, enough to cross into Library.
      final gesture = await tester.startGesture(tester.getCenter(find.text('Home')));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(100, 0));
      await tester.pump();

      // Held for a drag, the pill swells above its resting size and the
      // tinted capsule swaps for the completely clear liquid drop on top.
      final scaleFinder = find.descendant(of: pill, matching: find.byType(AnimatedScale), skipOffstage: false);
      expect(tester.widget<AnimatedScale>(scaleFinder).scale, closeTo(1.16, 0.001));
      expect(
        tester.widget<Visibility>(find.descendant(of: pill, matching: find.byType(Visibility))).visible,
        isTrue,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.descendant(of: find.byKey(const ValueKey('tab-rest-pill')), matching: find.byType(AnimatedOpacity)),
            )
            .opacity,
        0.0,
      );
      final dropLens = tester.widget<LiquidGlass>(find.byKey(const ValueKey('liquid-drop-lens')));
      expect(dropLens.blur, closeTo(12, 0.001), reason: 'the moving drop carries a soft neutral frost');
      // A calm lens while moving: only a gentle zoom and an even rim band, so
      // the drop bends the icons under it without warping them.
      expect(dropLens.zoom, closeTo(1.035, 0.001), reason: 'the drop magnifies the icons only slightly');
      expect(dropLens.zoom, lessThan(1.06), reason: 'magnification stays subtle');
      expect(dropLens.refract, closeTo(14, 0.001), reason: 'the drop bends the icons under it gently');
      expect(dropLens.dispersion, lessThanOrEqualTo(0.08), reason: 'the rim only whispers colour');
      expect(dropLens.prism, lessThanOrEqualTo(0.3), reason: 'specular highlight stays neutral and quiet');
      expect(dropLens.saturate, lessThanOrEqualTo(1.15), reason: 'colours are not boosted');
      expect(dropLens.rainbow, 0, reason: 'the moving drop never fills with a rainbow band');

      // Live switch while the pill is still held: Library is showing, Home is offstage.
      expect(find.text('Athena'), findsNothing);
      expect(find.text('Library'), findsNWidgets(2));
      final during = tester.widget<AnimatedPositioned>(pill);
      expect(during.duration, Duration.zero);
      expect(during.left, greaterThan(60.0));
      // The icon and label now under the drop are highlighted in the accent
      // colour straight away, before the finger is lifted.
      expect(iconColor('library'), accent);
      expect(labelColor('library'), accent);
      expect(iconColor('home'), isNot(accent));

      await gesture.up();
      await tester.pumpAndSettle();
      // Released, the drop springs home and hands back to the tinted pill,
      // with Library still highlighted.
      expect(
        tester.widget<Visibility>(find.descendant(of: pill, matching: find.byType(Visibility))).visible,
        isFalse,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.descendant(of: find.byKey(const ValueKey('tab-rest-pill')), matching: find.byType(AnimatedOpacity)),
            )
            .opacity,
        1.0,
      );
      expect(iconColor('library'), accent);
      expect(labelColor('library'), accent);
      expect(iconColor('home'), isNot(accent));
      // Snapped to the Library slot: one cell + inset on an 800px test surface.
      final settled = tester.widget<AnimatedPositioned>(pill);
      expect(settled.duration, isNot(Duration.zero));
      expect(settled.left, closeTo(154.0 + 5.0, 1.0));
      expect(find.text('Athena'), findsNothing);
      expect(find.text('Library'), findsNWidgets(2));
      expect(find.bySemanticsLabel(RegExp('Library tab')), findsOneWidget);

      // A short drag that does not cross the middle of the next tab snaps back.
      final back = await tester.startGesture(tester.getCenter(find.text('Library').last));
      await back.moveBy(const Offset(30, 0));
      await tester.pump();
      await back.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedPositioned>(pill).left, closeTo(154.0 + 5.0, 1.0));
      expect(find.text('Athena'), findsNothing);

      // Dragging left again crosses back to Home.
      final left = await tester.startGesture(tester.getCenter(find.text('Library').last));
      await left.moveBy(const Offset(-40, 0));
      await tester.pump();
      await left.moveBy(const Offset(-80, 0));
      await tester.pump();
      expect(find.text('Athena'), findsWidgets);
      await left.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedPositioned>(pill).left, closeTo(5.0, 0.01));

      // Tapping still selects a tab directly.
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('APPEARANCE'), findsOneWidget);

      handle.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      playback.dispose();
    });

    testWidgets('every section tab has its own filled glyph and hidden tabs leave the bar', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);
      await tester.pumpWidget(LumenApp(controller: controller, playback: playback));
      await tester.pumpAndSettle();

      // Athena's five sections keep their slots; each one is drawn with its
      // own 24px filled glyph that sits above the label.
      expect(kAllTabs, ['home', 'library', 'web', 'atsu', 'settings']);
      expect(find.byType(TabGlyph), findsNWidgets(5));
      for (final id in kAllTabs) {
        final glyph = tester.widget<TabGlyph>(find.byKey(ValueKey('tab-icon-$id')));
        expect(glyph.id, id, reason: 'the $id tab draws its own glyph');
        expect(glyph.size, 24);
        expect(find.byKey(ValueKey('tab-label-$id')), findsOneWidget);
      }
      expect(find.bySemanticsLabel(RegExp('Web tab')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Atsu tab')), findsOneWidget);

      // Turning a section off removes its slot and glyph from the bar, while
      // the remaining sections keep theirs.
      expect(controller.toggleTab('atsu', false), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(TabGlyph), findsNWidgets(4));
      expect(find.byKey(const ValueKey('tab-icon-atsu')), findsNothing);
      expect(find.byKey(const ValueKey('tab-icon-settings')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      playback.dispose();
    });

    testWidgets('each tab glyph paints a distinct filled silhouette inside its 24px box', (tester) async {
      Future<Uint8List> capture(String id) async {
        final key = GlobalKey();
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: TabGlyph(id: id, color: const Color(0xFFFFFFFF), size: 24),
            ),
          ),
        ));
        final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 3);
          return image.toByteData(format: ui.ImageByteFormat.rawRgba);
        });
        return bytes!.buffer.asUint8List();
      }

      // 24px at 3x: a 72px square of raw RGBA pixels.
      const side = 72;
      final silhouettes = <int>{};
      for (final id in kAllTabs) {
        final rgba = await capture(id);
        expect(rgba.length, side * side * 4, reason: '$id renders a 24px glyph');
        var filled = 0;
        var onEdge = 0;
        var hash = 17;
        for (var y = 0; y < side; y++) {
          for (var x = 0; x < side; x++) {
            final alpha = rgba[(y * side + x) * 4 + 3];
            if (alpha < 128) continue;
            filled++;
            hash = (hash * 31 + x * 131 + y) & 0x3fffffff;
            if (x == 0 || y == 0 || x == side - 1 || y == side - 1) onEdge++;
          }
        }
        // Solid enough to read at bar size (about a fifth of the box), yet
        // with cut-out detail; clear of the edges so nothing is cut off.
        expect(filled, greaterThan(side * side ~/ 5), reason: '$id is a solid filled glyph');
        expect(filled, lessThan(side * side * 4 ~/ 5), reason: '$id keeps its cut-out detail');
        expect(onEdge, 0, reason: '$id stays inside its 24px box');
        expect(silhouettes.add(hash), isTrue, reason: '$id has a silhouette of its own');
      }
      expect(silhouettes.length, kAllTabs.length);
    });
  });

  group('Liquid Glass setting and prism glass', () {
    test('Liquid Glass is on by default and the choice persists', () async {
      final controller = AppController();
      await controller.load();
      expect(controller.liquidGlass, isTrue);
      expect(buildLumenTheme(Brightness.dark, pureBlack: true).extension<LumenColors>()!.glassEnabled, isTrue);
      expect(buildLumenTheme(Brightness.light, glass: false).extension<LumenColors>()!.glassEnabled, isFalse);

      controller.setLiquidGlass(false);
      expect(controller.liquidGlass, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('lumen.v2.liquidGlass'), isFalse);

      // A fresh controller reads the saved choice back.
      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.liquidGlass, isFalse);
      reloaded.setLiquidGlass(true);
      expect(prefs.getBool('lumen.v2.liquidGlass'), isTrue);
      controller.dispose();
      reloaded.dispose();
    });

    test('glass surfaces pass calm Apple-like defaults to the shader', () {
      // Every LiquidGlass defaults to a soft 18px frost with a restrained
      // saturation lift, gentle refraction, quiet rim wobble, a neutral white
      // specular highlight and a very slight zoom. No coloured prism, no
      // rainbow.
      const glass = LiquidGlass(child: SizedBox());
      expect(glass.blur, closeTo(18, 0.001));
      expect(glass.refract, closeTo(8, 0.001));
      expect(glass.dispersion, closeTo(0.06, 0.001));
      expect(glass.prism, closeTo(0.35, 0.001));
      expect(glass.zoom, closeTo(1.02, 0.001));
      expect(glass.saturate, closeTo(1.12, 0.001));
      expect(glass.turbulence, greaterThan(0.0));
      expect(glass.turbulence, lessThanOrEqualTo(0.2));
      expect(glass.rainbow, 0);

      // Panels join the same Liquid Glass family with a soft frost by default
      // (long scrolling lists still pass blur: 0 for a completely clear lens).
      const panel = GlassPanel(child: SizedBox());
      expect(panel.blur, closeTo(8, 0.001));
    });

    test('liquid glass shader is neutral: no coloured prism, no rainbow, restrained rim', () {
      final src = File('shaders/liquid_glass.frag').readAsStringSync();
      // One rim band around the whole outline, capped at half the slab's
      // thickness so thin pills and chips never sample the far edge.
      expect(src, contains('float band = min(ref * 2.6, 0.5 * min(halfSize.x, halfSize.y));'));
      // The rim pull is derived from that band instead of a fixed multiple of
      // u_refract, so it stays inside the band on every side.
      expect(src, contains('vec2 off = -n * bend * band * 0.42;'));
      expect(src, isNot(contains('vec2 off = -n * bend * ref * 2.0;')));
      // Magnification stays a plain zoom around the centre.
      expect(src, contains('vec2 base = halfSize + c / zoom;'));
      // Turbulence peaks at the outline and fades with the bend, not the
      // other way round.
      expect(src, contains('turbAmt * 1.1 * inv'));
      // The specular sheen is pure neutral white, with no green / purple tint.
      expect(src, contains('col += vec3(1.0) * glow * (0.04 + 0.18 * max(lit, 0.0));'));
      expect(src, isNot(contains('green = vec3')));
      expect(src, isNot(contains('purple = vec3')));
      expect(src, isNot(contains('prismTint')));
      // No spectral or rainbow code remains, even though u_rainbow stays in
      // the uniform layout for compatibility.
      expect(src, isNot(contains('spectrum')));
      expect(src, isNot(contains('rainbowAmt')));
      expect(src, isNot(contains('fringe')));
      expect(src, contains('uniform float u_rainbow;'));
    });

    testWidgets('glass chips and panels dip on press and still fire their taps', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        theme: buildLumenTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                GlassChip(
                  selected: true,
                  onTap: () => taps++,
                  child: const Text('Chip'),
                ),
                const SizedBox(height: 12),
                GlassPanel(
                  onTap: () => taps++,
                  child: const Padding(padding: EdgeInsets.all(12), child: Text('Card')),
                ),
                const SizedBox(height: 12),
                const GlassPanel(child: Padding(padding: EdgeInsets.all(12), child: Text('Static'))),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();

      AnimatedScale scaleIn(Finder scope) => tester.widget<AnimatedScale>(
            find.descendant(of: scope, matching: find.byType(AnimatedScale)).first,
          );

      final chip = find.widgetWithText(GlassChip, 'Chip');
      expect(scaleIn(chip).scale, closeTo(1.0, 0.001));
      final gesture = await tester.startGesture(tester.getCenter(chip));
      await tester.pump(const Duration(milliseconds: 200));
      expect(scaleIn(chip).scale, closeTo(0.95, 0.001));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(scaleIn(chip).scale, closeTo(1.0, 0.001));

      // A tappable card dips on press as well; a non-interactive card never moves.
      final card = find.widgetWithText(GlassPanel, 'Card');
      final staticCard = find.widgetWithText(GlassPanel, 'Static');
      final cardGesture = await tester.startGesture(tester.getCenter(card));
      await tester.pump(const Duration(milliseconds: 200));
      expect(scaleIn(card).scale, closeTo(0.985, 0.001));
      expect(scaleIn(staticCard).scale, closeTo(1.0, 0.001));
      await cardGesture.up();
      await tester.pumpAndSettle();
      expect(taps, 2);
    });

    testWidgets('every glass component is a softly frosted neutral lens without painted shading', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildLumenTheme(Brightness.dark, pureBlack: true),
        home: Scaffold(
          body: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlassIconButton(icon: Icons.search, onPressed: () {}, tooltip: 'Search'),
                  const SizedBox(height: 12),
                  GlassChip(onTap: () {}, child: const Text('Lens chip')),
                  const SizedBox(height: 12),
                  SoftButton(label: 'Soft lens', onPressed: () {}),
                  const SizedBox(height: 12),
                  GradientButton(label: 'Gradient lens', onPressed: () {}),
                  const SizedBox(height: 12),
                  GlassPanel(onTap: () {}, child: const Padding(padding: EdgeInsets.all(10), child: Text('Panel lens'))),
                  const SizedBox(height: 12),
                  GlassSegmented<String>(values: const ['One', 'Two'], selected: 'One', label: (v) => v, onChanged: (_) {}),
                  const SizedBox(height: 12),
                  const GlassTag(text: 'Tag lens'),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      // Every component - buttons, chips, panels, segmented track and tags -
      // is a softly frosted neutral lens with restrained refraction, subtle
      // saturation and no painted gloss / sheen / coloured prism layers.
      final lenses = tester.widgetList<LiquidGlass>(find.byType(LiquidGlass)).toList();
      expect(lenses.length, 7);
      for (final g in lenses) {
        expect(g.blur, greaterThan(0), reason: 'glass components carry a soft frost');
        expect(g.blur, lessThanOrEqualTo(12), reason: 'the frost stays light');
        expect(g.zoom, greaterThan(1.0), reason: 'glass components gently magnify the backdrop');
        expect(g.zoom, lessThanOrEqualTo(1.04), reason: 'magnification stays restrained');
        expect(g.refract, greaterThan(0), reason: 'glass components gently refract the backdrop');
        expect(g.dispersion, lessThanOrEqualTo(0.08), reason: 'no heavy chromatic fringing');
        expect(g.saturate, lessThanOrEqualTo(1.15), reason: 'colours behind the glass stay natural');
        expect(g.prism, lessThanOrEqualTo(0.35), reason: 'specular highlight stays neutral and quiet');
        expect(g.rainbow, 0);
      }
      final panel = find.widgetWithText(GlassPanel, 'Panel lens');
      final panelLens = tester.widget<LiquidGlass>(find.descendant(of: panel, matching: find.byType(LiquidGlass)));
      expect(panelLens.blur, closeTo(8, 0.001));
      expect(panelLens.zoom, closeTo(1.015, 0.001));
      final gradient = find.widgetWithText(GradientButton, 'Gradient lens');
      expect(tester.widget<LiquidGlass>(find.descendant(of: gradient, matching: find.byType(LiquidGlass))).blur, closeTo(8, 0.001));
      final tag = find.widgetWithText(GlassTag, 'Tag lens');
      final tagLens = tester.widget<LiquidGlass>(find.descendant(of: tag, matching: find.byType(LiquidGlass)));
      expect(tagLens.zoom, closeTo(1.01, 0.001));
      expect(tagLens.blur, closeTo(6, 0.001));
      final button = find.byType(GlassIconButton);
      final buttonLens = tester.widget<LiquidGlass>(find.descendant(of: button, matching: find.byType(LiquidGlass)));
      expect(buttonLens.zoom, closeTo(1.03, 0.001));
      expect(buttonLens.blur, closeTo(10, 0.001));
      final chip = find.widgetWithText(GlassChip, 'Lens chip');
      expect(tester.widget<LiquidGlass>(find.descendant(of: chip, matching: find.byType(LiquidGlass))).zoom, closeTo(1.015, 0.001));
      final soft = find.widgetWithText(SoftButton, 'Soft lens');
      expect(tester.widget<LiquidGlass>(find.descendant(of: soft, matching: find.byType(LiquidGlass))).blur, closeTo(8, 0.001));
      // The list tiles explicitly opt out of frost for cheap scrolling.
      final listTile = tester.widget<GlassPanel>(find.widgetWithText(GlassPanel, 'Panel lens'));
      expect(listTile.blur, closeTo(8, 0.001));
    });

    testWidgets('frosted glass draws a backdrop filter only while Liquid Glass is on', (tester) async {
      Widget probe(bool glass) => MaterialApp(
            home: Theme(
              data: buildLumenTheme(Brightness.dark, glass: glass),
              child: const Center(
                child: LiquidGlass(blur: 12, child: SizedBox(width: 80, height: 40)),
              ),
            ),
          );

      await tester.pumpWidget(probe(true));
      await tester.pump();
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(BackdropFilter), findsOneWidget);

      await tester.pumpWidget(probe(false));
      await tester.pump();
      expect(find.byType(LiquidGlass), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('native glass tab bar keeps the Flutter bar outside iOS', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildLumenTheme(Brightness.dark),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: NativeGlassTabBar(
              tabs: const ['home', 'library', 'settings'],
              current: 'home',
              onSelect: (_) {},
              fallback: const SizedBox(key: ValueKey('shader-bar-fallback'), height: 62),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Outside iOS the platform view is never created and the shader bar is
      // shown untouched.
      expect(find.byKey(const ValueKey('shader-bar-fallback')), findsOneWidget);
      expect(find.byType(UiKitView), findsNothing);
    });

    testWidgets('Settings > Customisation turns Liquid Glass off and on', (tester) async {
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);
      await tester.pumpWidget(LumenApp(controller: controller, playback: playback));
      await tester.pumpAndSettle();

      // Glass on: surfaces are softly frosted Liquid Glass lenses. In widget
      // tests the shader filter is unavailable, so they use the Gaussian blur
      // fallback (a BackdropFilter) composed with the restrained saturation.
      expect(find.byType(LiquidGlass), findsWidgets);
      expect(find.byType(BackdropFilter), findsWidgets);

      // The tab bar itself is a neutral, softly frosted Apple Books-style
      // capsule: gentle zoom, restrained refraction and a quiet white rim.
      final barGlass = tester.widget<LiquidGlass>(find.byKey(const ValueKey('liquid-tab-bar-glass')));
      expect(barGlass.blur, closeTo(18, 0.001));
      expect(barGlass.zoom, closeTo(1.02, 0.001));
      expect(barGlass.zoom, lessThan(1.04), reason: 'the bar magnifies only very gently');
      expect(barGlass.refract, closeTo(12, 0.001));
      expect(barGlass.dispersion, lessThanOrEqualTo(0.08));
      expect(barGlass.saturate, lessThanOrEqualTo(1.15));
      expect(barGlass.prism, lessThanOrEqualTo(0.3));
      expect(barGlass.rainbow, 0);
      // The resting selection is a neutral glass pill, not an accent wash.
      final restFill = tester.widget<DecoratedBox>(find.byKey(const ValueKey('tab-rest-pill-fill')));
      final restColor = (restFill.decoration as BoxDecoration).color!;
      expect(restColor.r, closeTo(restColor.g, 0.02));
      expect(restColor.g, closeTo(restColor.b, 0.02));

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('APPEARANCE'), findsOneWidget);

      final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
      final glassSwitch = find.byKey(const ValueKey('liquid-glass-switch'));
      await tester.scrollUntilVisible(glassSwitch, 200, scrollable: list);
      await tester.pumpAndSettle();
      expect(find.text('CUSTOMISATION'), findsOneWidget);
      expect(find.text('Liquid Glass'), findsOneWidget);
      expect(tester.widget<Switch>(glassSwitch).value, isTrue);

      // Off: every glass surface becomes a flat solid coloured box.
      await tester.ensureVisible(glassSwitch);
      await tester.pumpAndSettle();
      await tester.tap(glassSwitch);
      await tester.pumpAndSettle();
      expect(controller.liquidGlass, isFalse);
      expect(tester.widget<Switch>(glassSwitch).value, isFalse);
      expect(find.byType(LiquidGlass), findsWidgets);
      expect(find.byType(BackdropFilter), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('lumen.v2.liquidGlass'), isFalse);

      // On again: the glass surfaces come back.
      await tester.ensureVisible(glassSwitch);
      await tester.pumpAndSettle();
      await tester.tap(glassSwitch);
      await tester.pumpAndSettle();
      expect(controller.liquidGlass, isTrue);
      expect(tester.widget<Switch>(glassSwitch).value, isTrue);
      expect(find.byType(LiquidGlass), findsWidgets);
      expect(find.byType(BackdropFilter), findsWidgets);
      expect(prefs.getBool('lumen.v2.liquidGlass'), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      playback.dispose();
    });
  });

  group('Gapless paragraph prefetch', () {
    test('startAt prepares the next paragraphs ahead and remembers them', () async {
      final dir = Directory.systemTemp.createTempSync('lumen_prefetch_');
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      final book = controller.addAndOpen(_book('pf1', paragraphs: [for (var i = 0; i < 12; i++) 'Paragraph number $i.']));
      final calls = <String>[];
      late Completer<void> reached;
      late String reachedText;
      final playback = PlaybackController(enableAudio: false)
        ..debugCacheDir = dir.path
        ..debugSynth = (app, text) async {
          calls.add(text);
          if (!reached.isCompleted && text == reachedText) reached.complete();
          return Uint8List.fromList(List<int>.filled(600, 7));
        };

      // Starting paragraph 0 synthesises it and queues the 6 after it.
      reachedText = 'Paragraph number 6.';
      reached = Completer<void>();
      await playback.startAt(controller, book, 0);
      await reached.future.timeout(const Duration(seconds: 10), onTimeout: () => fail('window 0 never reached paragraph 6; calls=$calls'));
      expect(calls.toSet(), {for (var i = 0; i <= 6; i++) 'Paragraph number $i.'});
      expect(calls.length, 7);

      // Nothing listed after the window is touched while paragraph 0 plays.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls.length, 7);

      // Moving to paragraph 1: the clip is already in memory, so playback
      // never shows the loading state, and the window slides on by one.
      reachedText = 'Paragraph number 7.';
      reached = Completer<void>();
      final loadingStates = <bool>[];
      playback.addListener(() => loadingStates.add(playback.isLoading));
      await playback.debugCompleteParagraph();
      expect(playback.index, 1);
      expect(loadingStates, isNotEmpty);
      expect(loadingStates.contains(true), isFalse);
      await reached.future.timeout(const Duration(seconds: 10), onTimeout: () => fail('window 1 never reached paragraph 7; calls=$calls states=$loadingStates'));

      // Only paragraph 7 was new: 1-6 came from memory, so no duplicate calls.
      expect(calls.length, 8);
      expect(calls.toSet().length, 8);
      expect(calls.toSet(), {for (var i = 0; i <= 7; i++) 'Paragraph number $i.'});

      // Jumping ahead replaces the window instead of re-fetching paragraphs
      // that are already prepared.
      reachedText = 'Paragraph number 9.';
      reached = Completer<void>();
      await playback.startAt(controller, book, 3);
      await reached.future.timeout(const Duration(seconds: 10), onTimeout: () => fail('window 2 never reached paragraph 9; calls=$calls'));
      expect(calls.length, 10);
      expect(calls.toSet().length, 10);
      expect(calls.toSet(), {for (var i = 0; i <= 9; i++) 'Paragraph number $i.'});

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });
  });

  group('Playlist paragraph hand-off', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('lumen_queue_');
    });
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> settleUntil(bool Function() done, String what) async {
      final sw = Stopwatch()..start();
      while (!done()) {
        if (sw.elapsed > const Duration(seconds: 10)) fail('Timed out waiting for $what');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    // A controller whose "audio player" only records transport operations, so
    // the playlist hand-off can be followed without plugins or real decoding.
    PlaybackController pretend(AppController controller, {void Function(String text)? onSynth}) {
      return PlaybackController(enableAudio: false)
        ..debugCacheDir = dir.path
        ..debugPretendPlayer = true
        ..debugSynth = (app, text) async {
          onSynth?.call(text);
          return Uint8List.fromList(List<int>.filled(600, 7));
        };
    }

    test('paragraphs load as one playlist and the native hand-off between them never stops or reloads', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      final paragraphs = [for (var i = 0; i < 8; i++) 'Paragraph number $i.'];
      final book = controller.addAndOpen(_book('pl1', paragraphs: paragraphs));
      final synthCalls = <String>[];
      final playback = pretend(controller, onSynth: synthCalls.add);
      final log = playback.debugTransportLog;

      await playback.startAt(controller, book, 0);
      // Lookahead clips are appended to the loaded playlist as they arrive.
      await settleUntil(() => log.contains('append:6'), 'the lookahead run to be appended; log=$log');
      expect(playback.index, 0);
      expect(playback.isPlaying, isTrue);
      expect(playback.isLoading, isFalse);
      expect(playback.error, isNull);
      expect(log.where((e) => e == 'stop').length, 1, reason: 'only the initial start halts audio: $log');
      expect(log.where((e) => e.startsWith('load:')).length, 1, reason: 'one playlist load for the whole run: $log');
      expect(log.where((e) => e == 'play').length, 1);
      expect(log.where((e) => e.startsWith('seek:')), isEmpty);
      expect(synthCalls.toSet(), paragraphs.take(7).toSet());
      expect(synthCalls.length, 7, reason: 'each prepared paragraph is synthesized exactly once');

      // Zero-length native hand-off: the player walks into the next item by
      // itself and the paragraph being read follows, with no transport call.
      final before = List.of(log);
      playback.debugSlotAdvance(1);
      expect(playback.index, 1);
      expect(playback.isPlaying, isTrue);
      expect(playback.isLoading, isFalse);
      expect(playback.spokenChars, 0);
      expect(controller.bookById('pl1')!.paragraphIndex, 1);
      expect(controller.bookById('pl1')!.listenedIndex, 1);
      expect(log, before, reason: 'the hand-off needs no stop, load, seek or play');

      // The audio clock for the new paragraph drives its highlight from zero.
      playback.debugSetSpokenChars(9);
      expect(playback.spokenChars, greaterThan(0));
      expect(playback.spokenChars, lessThanOrEqualTo(paragraphs[1].length));

      // The prefetch window slid on by one, so the clip after the run is
      // prepared and appended without any other transport call.
      await settleUntil(() => log.contains('append:7'), 'the run to grow by the next prepared clip; log=$log');
      expect(log.sublist(before.length), ['append:7']);

      // Every further step of the run follows the same silent way.
      final runLog = List.of(log);
      for (var i = 2; i < paragraphs.length; i++) {
        playback.debugSlotAdvance(i);
        expect(playback.index, i);
        expect(playback.spokenChars, 0);
        expect(playback.isLoading, isFalse);
        expect(playback.isPlaying, isTrue);
        expect(controller.bookById('pl1')!.paragraphIndex, i);
      }
      expect(log, runLog, reason: 'no step through the run stops, reloads or seeks');
      // A slot past the loaded run is not a paragraph step.
      playback.debugSlotAdvance(paragraphs.length);
      expect(playback.index, paragraphs.length - 1);

      // Only when the run plays out does the player report completion.
      await playback.debugCompleteParagraph();
      expect(playback.isCompleted, isTrue);
      expect(playback.isPlaying, isFalse);
      expect(playback.spokenChars, paragraphs.last.length);
      expect(log, runLog, reason: 'finishing the run does not reload anything either');

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    test('the skip button jumps inside the loaded playlist with a seek, never a reload', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      final paragraphs = [for (var i = 0; i < 10; i++) 'Sentence number $i here.'];
      final book = controller.addAndOpen(_book('pl2', paragraphs: paragraphs));
      final playback = pretend(controller);
      final log = playback.debugTransportLog;

      await playback.startAt(controller, book, 0);
      await settleUntil(() => log.contains('append:6'), 'the lookahead run to be appended; log=$log');
      final loaded = log.length;

      await playback.next(controller, book);
      expect(playback.index, 1);
      expect(playback.isPlaying, isTrue);
      expect(playback.spokenChars, 0);
      expect(log.sublist(loaded), ['seek:1', 'play']);
      expect(controller.bookById('pl2')!.paragraphIndex, 1);

      await playback.next(controller, book);
      expect(playback.index, 2);
      expect(log.sublist(loaded), ['seek:1', 'play', 'seek:2', 'play']);
      expect(log.where((e) => e == 'stop').length, 1, reason: 'still only the first start halted audio: $log');
      expect(log.where((e) => e.startsWith('load:')).length, 1, reason: 'still one playlist load: $log');

      // Paused: skipping still moves on and stays paused; play resumes there.
      await playback.pause();
      expect(playback.isPlaying, isFalse);
      final pausedAt = log.length;
      await playback.next(controller, book);
      expect(playback.index, 3);
      expect(playback.isPlaying, isFalse, reason: 'skipping while paused does not start speaking');
      expect(log.sublist(pausedAt), ['seek:3']);
      await playback.togglePlay(controller, book, 3);
      expect(playback.isPlaying, isTrue);
      expect(log.sublist(pausedAt), ['seek:3', 'play']);

      // Skipping back speaks a different clip from the current one, so that
      // takes a fresh load of the run starting at the previous paragraph.
      final beforePrevious = log.length;
      await playback.previous(controller, book);
      expect(playback.index, 2);
      expect(playback.isPlaying, isTrue);
      final prevLog = log.sublist(beforePrevious);
      expect(prevLog[0], 'stop');
      expect(prevLog[1], startsWith('load:'));
      expect(prevLog, contains('play'));
      expect(prevLog.where((e) => e.startsWith('seek:')), isEmpty);

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    test('end-of-paragraph sleep trims the playlist and parks on the next paragraph without reloading', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      final paragraphs = [for (var i = 0; i < 6; i++) 'Bedtime line $i.'];
      final book = controller.addAndOpen(_book('pl3', paragraphs: paragraphs));
      final playback = pretend(controller);
      final log = playback.debugTransportLog;

      await playback.startAt(controller, book, 0);
      await settleUntil(() => log.contains('append:5'), 'the whole run to be appended; log=$log');

      // Arming the sleep cuts the loaded playlist back to the paragraph that is
      // playing, so the player comes to rest at that paragraph's end.
      playback.setSleepAtParagraphEnd(true);
      await settleUntil(() => log.contains('trim:1'), 'the playlist to be trimmed to the current paragraph; log=$log');
      expect(log.last, 'trim:1');
      final trimmedAt = log.length;

      // The clipped run playing out is what the player reports at the
      // paragraph boundary: playback parks on the next paragraph, paused, and
      // nothing has been loaded or restarted in the process.
      await playback.debugCompleteParagraph();
      expect(playback.index, 1);
      expect(playback.isPlaying, isFalse);
      expect(playback.isLoading, isFalse);
      expect(playback.hasSleepTimer, isFalse, reason: 'the end-of-paragraph sleep has done its job');
      expect(log, hasLength(trimmedAt), reason: 'parking at the boundary is not a reload: $log');
      expect(controller.bookById('pl3')!.paragraphIndex, 1);
      expect(controller.bookById('pl3')!.listenedIndex, 0, reason: 'the next paragraph is not marked as heard');

      // Pressing play carries on from that paragraph: a fresh run is loaded
      // starting there, with no loading state, and speaks it.
      await playback.togglePlay(controller, book, 1);
      expect(playback.isPlaying, isTrue);
      expect(playback.index, 1);
      expect(playback.isLoading, isFalse);
      final resumed = log.sublist(trimmedAt);
      expect(resumed.first, 'stop');
      expect(resumed, contains('play'));
      expect(resumed.where((e) => e.startsWith('load:')), hasLength(1));

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    test('a voice change mid-run stops the queue growing and the next skip loads the new voice', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      final paragraphs = [for (var i = 0; i < 10; i++) 'Voice line $i.'];
      final book = controller.addAndOpen(_book('pl4', paragraphs: paragraphs));
      final synthCalls = <String>[];
      final playback = pretend(controller, onSynth: synthCalls.add);
      final log = playback.debugTransportLog;

      await playback.startAt(controller, book, 0);
      await settleUntil(() => log.contains('append:6'), 'the lookahead run to be appended; log=$log');

      // The reader switches voice while paragraph 0 is still playing: the
      // clips already queued are in the old voice, so nothing more is added.
      controller.selectKittenVoice(const VoiceOption(id: 'other_en', name: 'Other'));
      final callsBefore = synthCalls.length;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(log.contains('append:7'), isFalse, reason: 'a run in the old voice is not extended: $log');
      expect(synthCalls.length, callsBefore);

      // Skipping on does not play the stale old-voice clip: the paragraph is
      // loaded afresh in the new voice as a new run.
      final beforeSkip = log.length;
      await playback.next(controller, book);
      expect(playback.index, 1);
      expect(playback.isPlaying, isTrue);
      expect(playback.error, isNull);
      final skipLog = log.sublist(beforeSkip);
      expect(skipLog.first, 'stop');
      expect(skipLog.where((e) => e.startsWith('seek:')), isEmpty, reason: 'the queued clip is in the old voice: $skipLog');
      expect(skipLog.where((e) => e.startsWith('load:')), hasLength(1));
      expect(skipLog, contains('play'));
      expect(synthCalls, contains('Voice line 1.'));
      expect(synthCalls.where((t) => t == 'Voice line 1.').length, greaterThan(1), reason: 'paragraph 1 is synthesized again in the new voice');

      // The new run grows again as its own clips arrive.
      await settleUntil(() => log.where((e) => e.startsWith('append:')).length >= 7, 'the new run to grow; log=$log');

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });
  });

  group('Reader double-tap', () {
    testWidgets('double-tap a word starts reading from that word, single tap does not', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      controller.setEngine('device');
      final playback = PlaybackController(enableAudio: false);
      const para0 = 'Alpha beta gamma delta.';
      const para1 = 'Second paragraph here.';
      final book = controller.addAndOpen(_book('dt1', paragraphs: const [para0, para1]));

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'dt1')),
        ),
      ));
      await tester.pumpAndSettle();

      // A single tap only records progress: it never starts speech.
      await tester.tap(find.text(para1));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(book.paragraphIndex, 1);
      expect(playback.isActiveFor(book.id), isFalse);

      // Double-tap on "gamma" in the first paragraph.
      final pos = _charCenter(tester, para0, 11);
      await tester.tapAt(pos);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(pos);
      await tester.pumpAndSettle();
      expect(playback.isActiveFor(book.id), isTrue);
      expect(playback.index, 0);
      // Speech starts at the tapped word; the skipped prefix stays unread.
      expect(playback.spokenChars, 11);
      // Starting speech records the tapped paragraph as the listening position,
      // while the skipped prefix above stays unread.
      expect(book.paragraphIndex, 0);

      final dim = Colors.white.withValues(alpha: unreadTextOpacity(true));
      expect(dim, isNot(Colors.white));
      List<String> partsOf(String paragraph) {
        final rich = tester.widget<RichText>(find.descendant(of: find.text(paragraph), matching: find.byType(RichText)));
        final outer = (rich.text as TextSpan).children!.first as TextSpan;
        return outer.children!.cast<TextSpan>().map((s) => s.text!).toList();
      }

      expect(partsOf(para0), ['Alpha beta ', 'gamma delta.']);
      // A paragraph with no speech of its own keeps its normal unread ink.
      expect(DefaultTextStyle.of(tester.element(find.text(para1))).style.color, dim);

      // Progress reported by the voice is relative to the spoken suffix
      // ("gamma delta.") and lands on the full paragraph.
      playback.debugSetSpokenChars(5); // "gamma" cut
      await tester.pump();
      expect(playback.spokenChars, 16);
      expect(partsOf(para0), ['Alpha beta gamma', ' delta.']);

      playback.debugSetSpokenChars(7); // inside "delta.": snaps back to its start
      await tester.pump();
      expect(playback.spokenChars, 17);
      expect(partsOf(para0), ['Alpha beta gamma ', 'delta.']);

      playback.debugSetSpokenChars(12); // whole suffix spoken, full stop included
      await tester.pump();
      expect(playback.spokenChars, 23);
      expect(partsOf(para0), ['Alpha beta gamma delta.']);
      final rich = tester.widget<RichText>(find.descendant(of: find.text(para0), matching: find.byType(RichText)));
      final outer = (rich.text as TextSpan).children!.first as TextSpan;
      expect(outer.children!.cast<TextSpan>().single.style!.color, Colors.white);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('double-tap a word in a scrolled paragraph starts at that word', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      controller.setEngine('device');
      final playback = PlaybackController(enableAudio: false);
      final paras = List<String>.generate(16, (i) => 'Opening line nine $i with a short tail.');
      // Paragraphs whose words sit at different character offsets than the
      // first paragraph on screen, so reading the tap off the wrong paragraph
      // shows up as the wrong word.
      paras[10] = 'Zebra crossing lights blink while quiet owls watch from above.';
      paras[11] = 'Another entirely different sentence sits here for tapping.';
      final book = controller.addAndOpen(_book('dt2', paragraphs: paras));
      controller.updateProgress(book.id, 9);

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'dt2')),
        ),
      ));
      await tester.pumpAndSettle();

      // The chapter opens scrolled to paragraph 9, so earlier paragraphs are
      // not built at all. Double-tap "few" in paragraph 10 (a paragraph that is
      // on screen but is not the first one laid out).
      final target = paras[10];
      final pos = _charCenter(tester, target, target.indexOf('quiet') + 1);
      await tester.tapAt(pos);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(pos);
      await tester.pumpAndSettle();
      expect(playback.isActiveFor(book.id), isTrue);
      expect(playback.index, 10);
      expect(playback.spokenChars, target.indexOf('quiet'));

      // Double-tap again on a different word of a later visible paragraph
      // while speech is active: it jumps straight to that word.
      final later = paras[11];
      final pos2 = _charCenter(tester, later, later.indexOf('tapping') + 1);
      await tester.tapAt(pos2);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(pos2);
      await tester.pumpAndSettle();
      expect(playback.index, 11);
      expect(playback.spokenChars, later.indexOf('tapping'));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });
  });

  group('Pronunciation guide', () {
    test('normalizes entries, validates them and builds a stable signature', () {
      expect(normalizePronunciationKey('Read!'), 'read');
      expect(normalizePronunciationKey("Don't"), 'dont');
      expect(normalizePronunciationKey('Café!'), 'café');
      expect(normalizePronunciationKey('well-known'), 'wellknown');
      expect(normalizePronunciationKey('R&B'), 'rb');
      expect(normalizePronunciationKey('C++'), 'c');
      expect(cleanPronunciation('  EYE   ther  '), 'EYE ther');
      expect(cleanPronunciation('  /ˈrɛd/  '), '/ˈrɛd/');
      expect(isValidPronunciationWord('read'), isTrue);
      expect(isValidPronunciationWord("don't"), isTrue);
      expect(isValidPronunciationWord('well-known'), isTrue);
      expect(isValidPronunciationWord('R&B'), isTrue);
      expect(isValidPronunciationWord('C++'), isTrue);
      expect(isValidPronunciationWord('#hashtag'), isTrue);
      expect(isValidPronunciationWord('naïve'), isTrue);
      expect(isValidPronunciationWord('ə'), isTrue);
      expect(isValidPronunciationWord('two words'), isFalse);
      expect(isValidPronunciationWord('   '), isFalse);
      expect(isValidPronunciationWord('...'), isFalse);
      expect(isValidRespelling('red'), isTrue);
      // Special characters are kept, not stripped, and count as sayable.
      expect(isValidRespelling('  ... '), isFalse);
      expect(isValidRespelling('/ˈrɛd/'), isTrue);
      expect(isValidRespelling('ðə'), isTrue);
      expect(isValidRespelling('ə'), isTrue);
      expect(isValidRespelling('dʒɪf'), isTrue);
      expect(isValidRespelling('EYE-ther'), isTrue);
      expect(isValidRespelling('R&B'), isTrue);
      expect(isValidRespelling('%'), isTrue);
      expect(isValidRespelling('&'), isTrue);
      expect(isValidRespelling('?!'), isFalse);
      final special = normalizePronunciations({'GIF': ' /ˈdʒɪf/ ', 'ə': 'uh', 'R&B': 'R and B', 'symbol': '...'});
      expect(special, {'gif': '/ˈdʒɪf/', 'ə': 'uh', 'rb': 'R and B'});
      // Keys normalize like the reader's word lookup; unusable respellings drop out.
      final norm = normalizePronunciations({'Read!': ' red ', '': 'x', 'bad two': 'y', 'gif': '...'});
      expect(norm, {'read': 'red', 'badtwo': 'y'});
      expect(pronunciationSignature({'gif': 'jif', 'read': 'red'}), pronunciationSignature({'read': 'red', 'gif': 'jif'}));
      expect(pronunciationSignature({'read': 'red'}), isNot(pronunciationSignature({'read': 'reed'})));
      expect(pronunciationSignature({}), '');
    });

    test('spoken text applies respellings while display cuts stay on whole written words', () {
      final s = SpokenText.from('Please read this, read it again.', {'read': 'red'});
      expect(s.spoken, 'Please red this, red it again.');
      expect(s.hasReplacements, isTrue);
      expect(s.displayCutForSpokenEnd(0), 0);
      expect(s.displayCutForSpokenEnd(7), 6); // "Please"
      // Inside the respelled word nothing of "read" counts as read yet.
      expect(s.displayCutForSpokenEnd(8), 6);
      expect(s.displayCutForSpokenEnd(9), 6);
      expect(s.displayCutForSpokenEnd(10), 11); // "red" finished -> "read"
      expect(s.displayCutForSpokenEnd(16), 17); // "this,"
      expect(s.displayCutForSpokenEnd(20), 22); // second "read"
      expect(s.displayCutForSpokenEnd(30), 32); // whole paragraph
      expect(s.displayCutForSpokenEnd(999), 32);

      // A multi-word respelling only completes once its sound is finished.
      final either = SpokenText.from('either way', {'either': 'EYE ther'});
      expect(either.spoken, 'EYE ther way');
      expect(either.displayCutForSpokenEnd(3), 0);
      expect(either.displayCutForSpokenEnd(5), 0);
      expect(either.displayCutForSpokenEnd(8), 6);
      expect(either.displayCutForSpokenEnd(13), 10);

      // No dictionary: the spoken text is the written text, untouched.
      final plain = SpokenText.from('Hello world', const {});
      expect(plain.spoken, 'Hello world');
      expect(plain.hasReplacements, isFalse);
      expect(plain.displayCutForSpokenEnd(5), 5);
      expect(SpokenText.from('', {'read': 'red'}).spoken, '');
    });

    test('special characters in words and respellings reach the voice and still time', () {
      final s = SpokenText.from(
        'Read the R&B C++ guide.',
        {'read': '/ˈrɛd/', 'the': 'ðə', 'rb': 'R and B', 'c': 'see plus plus'},
      );
      expect(s.spoken, '/ˈrɛd/ ðə R and B see plus plus guide.');
      expect(s.hasReplacements, isTrue);
      expect(s.displayCutForSpokenEnd(s.spoken.length), s.display.length);

      const text = 'Read the R&B guide.';
      final tl = WordTimeline.fromTimings(
        text,
        const [
          WordTiming(startMs: 0, endMs: 200, text: '/ˈrɛd/'),
          WordTiming(startMs: 200, endMs: 300, text: 'ðə'),
          WordTiming(startMs: 300, endMs: 450, text: 'R'),
          WordTiming(startMs: 450, endMs: 600, text: 'and'),
          WordTiming(startMs: 600, endMs: 750, text: 'B'),
          WordTiming(startMs: 750, endMs: 950, text: 'guide'),
        ],
        pronunciations: {'read': '/ˈrɛd/', 'the': 'ðə', 'rb': 'R and B'},
      )!;
      expect(tl.measured, isTrue);
      expect(tl.cutChars, [4, 8, 12, 19]);
      expect(tl.startMs, [0, 200, 300, 750]);
      expect(tl.endMs, [200, 300, 750, 950]);
      expect(tl.charsAtMs(300), 12);

      // Accented and symbol-bearing written words match their normalized keys.
      final accented = SpokenText.from('A café for C++ fans.', {'café': 'ka-FAY', 'c': 'see plus plus'});
      expect(accented.spoken, 'A ka-FAY for see plus plus fans.');
    });

    test('pronunciation entries with special characters save and reload unchanged', () async {
      final app = AppController();
      await app.load();
      expect(app.setPronunciation('R&B', '  /ɑːr & biː/ '), isTrue);
      expect(app.setPronunciation('Read', '/ˈrɛd/'), isTrue);
      expect(app.setPronunciation('the', 'ðə'), isTrue);
      expect(app.setPronunciation('C++', 'see plus plus'), isTrue);
      expect(app.setPronunciation('symbol', '%'), isTrue);
      expect(app.setPronunciation('read', '...'), isFalse);
      expect(app.setPronunciation('two words', 'x'), isFalse);
      expect(app.pronunciations, {
        'rb': '/ɑːr & biː/',
        'read': '/ˈrɛd/',
        'the': 'ðə',
        'c': 'see plus plus',
        'symbol': '%',
      });
      final again = AppController();
      await again.load();
      expect(again.pronunciations, app.pronunciations);
    });

    test('pronunciation entries validate, persist across reloads and clear', () async {
      final app = AppController();
      await app.load();
      expect(app.setPronunciation('Read!', '  red '), isTrue);
      expect(app.pronunciations, {'read': 'red'});
      expect(app.setPronunciation('two words', 'x'), isFalse);
      expect(app.setPronunciation('gif', '...'), isFalse);
      expect(app.pronunciations, {'read': 'red'});
      expect(app.setPronunciation('GIF', 'jif'), isTrue);
      expect(app.setPronunciation('read', 'reed'), isTrue, reason: 'saving the same word again replaces it');
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString('lumen.v2.pronunciations')!), {'read': 'reed', 'gif': 'jif'});

      final again = AppController();
      await again.load();
      expect(again.pronunciations, {'read': 'reed', 'gif': 'jif'});
      again.removePronunciation(' Read ');
      expect(again.pronunciations, {'gif': 'jif'});
      again.clearPronunciations();
      expect(again.pronunciations, isEmpty);
      expect(prefs.getString('lumen.v2.pronunciations'), isNull);

      // A damaged stored value never breaks loading.
      SharedPreferences.setMockInitialValues({'lumen.v2.pronunciations': 'not json'});
      final broken = AppController();
      await broken.load();
      expect(broken.pronunciations, isEmpty);
    });

    test('measured timelines follow respelled words and stay on written cuts', () {
      const text = 'Please read this, then read it again.';
      final words = const [
        WordTiming(startMs: 0, endMs: 300, text: 'Please'),
        WordTiming(startMs: 300, endMs: 560, text: 'red'),
        WordTiming(startMs: 560, endMs: 800, text: 'this'),
        WordTiming(startMs: 900, endMs: 1100, text: 'then'),
        WordTiming(startMs: 1100, endMs: 1400, text: 'red'),
        WordTiming(startMs: 1400, endMs: 1600, text: 'it'),
        WordTiming(startMs: 1600, endMs: 2000, text: 'again'),
      ];
      final tl = WordTimeline.fromTimings(text, words, pronunciations: {'read': 'red'})!;
      expect(tl.measured, isTrue);
      expect(tl.cutChars, [6, 11, 17, 22, 27, 30, 37]);
      expect(tl.startMs, [0, 300, 560, 900, 1100, 1400, 1600]);
      expect(tl.charsAtMs(299), 6);
      expect(tl.charsAtMs(300), 11);
      expect(tl.charsAtMs(1099), 22);
      expect(tl.charsAtMs(1100), 27);

      // Without the dictionary the voice said "red" for the written "read",
      // so that word cannot be timed and waits for the following word.
      final noDict = WordTimeline.fromTimings(text, words)!;
      expect(noDict.startMs[1], 560);
    });

    test('timings split inside a contraction or a respelling still line up', () {
      const text = "Don't read either.";
      final tl = WordTimeline.fromTimings(
        text,
        const [
          WordTiming(startMs: 0, endMs: 150, text: 'Don'),
          WordTiming(startMs: 150, endMs: 250, text: 't'),
          WordTiming(startMs: 280, endMs: 480, text: 'red'),
          WordTiming(startMs: 520, endMs: 700, text: 'EYE'),
          WordTiming(startMs: 700, endMs: 900, text: 'ther'),
        ],
        pronunciations: {'read': 'red', 'either': 'EYE-ther'},
      )!;
      // "Don't" (0..5), "read" (6..10), "either." (11..18); the contraction and
      // the respelling were each spoken as two timed parts, which belong to
      // their single written word.
      expect(tl.cutChars, [5, 10, 18]);
      expect(tl.startMs, [0, 280, 520]);
      expect(tl.endMs, [250, 480, 900]); // whole respelling highlights until it ends
      expect(tl.charsAtMs(240), 5);
      expect(tl.charsAtMs(280), 10);
      expect(tl.charsAtMs(519), 10);
      expect(tl.charsAtMs(520), 18);

      // Only the respelling is in the dictionary, so "read" has no timing of
      // its own and waits together with "either." instead of crashing when
      // the next matching timing sits past the number of written words.
      final partial = WordTimeline.fromTimings(
        text,
        const [
          WordTiming(startMs: 0, endMs: 150, text: 'Don'),
          WordTiming(startMs: 150, endMs: 250, text: 't'),
          WordTiming(startMs: 280, endMs: 480, text: 'red'),
          WordTiming(startMs: 520, endMs: 700, text: 'EYE'),
          WordTiming(startMs: 700, endMs: 900, text: 'ther'),
        ],
        pronunciations: {'either': 'EYE-ther'},
      )!;
      expect(partial.cutChars, [5, 10, 18]);
      expect(partial.startMs, [0, 520, 520]);
      expect(partial.endMs, [250, 900, 900]);
    });

    test('spoken numbers and respellings drive the estimated timeline', () {
      const text = "Don't stop at 42.";
      final tl = WordTimeline.fromTimings(text, const [
        WordTiming(startMs: 0, endMs: 150, text: 'Don'),
        WordTiming(startMs: 150, endMs: 250, text: 't'),
        WordTiming(startMs: 300, endMs: 600, text: 'stop'),
        WordTiming(startMs: 620, endMs: 700, text: 'at'),
        WordTiming(startMs: 720, endMs: 900, text: 'forty'),
        WordTiming(startMs: 900, endMs: 1050, text: 'two'),
      ])!;
      expect(tl.cutChars, [5, 10, 13, 17]);
      expect(tl.startMs, [0, 300, 620, 720]);
      expect(tl.charsAtMs(720), 17);

      // A shorter respelling takes less estimated time; a longer one more.
      const pair = 'read more';
      final plain = WordTimeline.estimate(pair, 1000);
      final shorter = WordTimeline.estimate(pair, 1000, pronunciations: {'read': 'red'});
      expect(shorter.startMs[1], lessThan(plain.startMs[1]));
      const pair2 = 'either way';
      final plain2 = WordTimeline.estimate(pair2, 1000);
      final longer = WordTimeline.estimate(pair2, 1000, pronunciations: {'either': 'EYE ther'});
      expect(longer.startMs[1], greaterThan(plain2.startMs[1]));
    });
  });

  group('EPUB import', () {
    test('reads metadata, spine order and chapter paragraphs', () {
      final bytes = _epubOf(_epubEntries(chapters: const [
        (id: 'cover', body: '<div><img src="../cover.jpg" alt="Cover"/></div>', properties: null, href: null),
        (id: 'nav', body: '<nav><ol><li><a href="text/c1.xhtml">One</a></li></ol></nav>', properties: 'nav', href: 'nav.xhtml'),
        (id: 'c1', body: '<h1>Chapter One</h1><p>Hello&nbsp;world &amp; friends.</p><p>Second <em>line</em> with <span>style</span>.<script>alert("x")</script></p>', properties: null, href: null),
        (id: 'c2', body: '<p>Line one.<br/>Line two.</p><blockquote><p>A quote.</p></blockquote><ul><li>First item</li><li>Second item</li></ul>', properties: null, href: null),
      ]));
      final book = parseEpub(bytes, fileName: 'garden.epub');
      expect(book.title, 'The Clockwork Garden');
      expect(book.author, 'Ada Lovelace');
      expect(book.language, 'en');
      expect(book.chapterCount, 2);
      expect(book.paragraphs, [
        'Chapter One',
        'Hello world & friends.',
        'Second line with style.',
        'Line one.',
        'Line two.',
        'A quote.',
        'First item',
        'Second item',
      ]);
    });

    test('falls back to manifest order, the file name and percent-encoded hrefs', () {
      final bytes = _epubOf(_epubEntries(
        title: '',
        creator: '',
        language: '',
        includeSpine: false,
        chapters: const [
          (id: 'one', body: '<p>First &amp; best.</p>', properties: null, href: 'text/chapter%20one.xhtml'),
          (id: 'two', body: '<p>Second.</p>', properties: null, href: null),
        ],
      ));
      final book = parseEpub(bytes, fileName: 'my-book.epub');
      expect(book.title, 'my-book');
      expect(book.author, '');
      expect(book.language, '');
      expect(book.paragraphs, ['First & best.', 'Second.']);
      expect(book.chapterCount, 2);
    });

    test('finds the package file without a container record', () {
      final bytes = _epubOf(_epubEntries(
        includeContainer: false,
        chapters: const [
          (id: 'one', body: '<p>Found.</p>', properties: null, href: null),
        ],
      ));
      final book = parseEpub(bytes);
      expect(book.title, 'The Clockwork Garden');
      expect(book.paragraphs, ['Found.']);
    });

    test('reports helpful errors for damaged, DRM and textless EPUBs', () {
      String messageOf(Uint8List bytes) {
        try {
          parseEpub(bytes);
          fail('expected an EpubException');
        } on EpubException catch (e) {
          return e.message;
        }
      }

      expect(messageOf(Uint8List(0)), 'That EPUB file is empty.');
      expect(messageOf(Uint8List.fromList(utf8.encode('not an epub'))), contains('could not be opened as an EPUB'));
      expect(messageOf(_epubOf({'mimetype': 'application/epub+zip'})), 'This EPUB is missing its package file, so it cannot be read.');
      final silent = _epubOf(_epubEntries(chapters: const [
        (id: 'art', body: '<div><img src="art.jpg"/></div>', properties: null, href: null),
      ]));
      expect(messageOf(silent), 'No readable text was found in this EPUB.');

      final drm = _epubEntries(chapters: const [
        (id: 'c1', body: '<p>Secret.</p>', properties: null, href: null),
      ]);
      drm['META-INF/encryption.xml'] = '<?xml version="1.0"?>'
          '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
          '<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>'
          '<enc:CipherData><enc:CipherReference URI="OEBPS/text/c1.xhtml"/></enc:CipherData></enc:EncryptedData></encryption>';
      expect(messageOf(_epubOf(drm)), 'This EPUB is copy-protected (DRM) and cannot be imported.');

      // Font obfuscation alone is not DRM: the book text is still readable.
      final fonts = _epubEntries(chapters: const [
        (id: 'c1', body: '<p>Readable.</p>', properties: null, href: null),
      ]);
      fonts['META-INF/encryption.xml'] = '<?xml version="1.0"?>'
          '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">'
          '<enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>'
          '<enc:CipherData><enc:CipherReference URI="OEBPS/fonts/a.otf"/></enc:CipherData></enc:EncryptedData></encryption>';
      expect(parseEpub(_epubOf(fonts)).paragraphs, ['Readable.']);
    });

    test('decodes legacy single-byte chapters instead of garbling them', () {
      final entries = _epubEntries(chapters: const [
        (id: 'c1', body: '<p>placeholder</p>', properties: null, href: null),
      ]);
      final files = <String, List<int>>{
        for (final e in entries.entries) e.key: utf8.encode(e.value),
      };
      files['OEBPS/text/c1.xhtml'] = latin1.encode('<html><body><p>Café naïve résumé.</p></body></html>');
      final book = parseEpub(_zipOf(files));
      expect(book.paragraphs, ['Café naïve résumé.']);
    });

    testWidgets('importEpubFile saves the book to the Library and opens the reader', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);
      final bytes = _epubOf(_epubEntries(chapters: const [
        (id: 'c1', body: '<p>First paragraph.</p><p>Second paragraph.</p>', properties: null, href: null),
      ]));

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(
            theme: buildLumenTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => importEpubFile(context, picker: () async => EpubPick('garden.epub', bytes)),
                    child: const Text('Pick EPUB'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick EPUB'));
      await tester.pumpAndSettle();

      expect(controller.libraryBooks, hasLength(1));
      final book = controller.libraryBooks.single;
      expect(book.title, 'The Clockwork Garden');
      expect(book.author, 'Ada Lovelace');
      expect(book.source, BookSource.epub);
      expect(book.displayAuthor, 'Ada Lovelace');
      expect(book.inLibrary, isTrue);
      expect(book.paragraphs, ['First paragraph.', 'Second paragraph.']);
      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(find.textContaining('Imported The Clockwork Garden'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('importEpubFile explains a broken file and stays put', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(
            theme: buildLumenTheme(Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => importEpubFile(
                      context,
                      picker: () async => EpubPick('broken.epub', Uint8List.fromList(utf8.encode('not an epub'))),
                    ),
                    child: const Text('Pick broken'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick broken'));
      await tester.pumpAndSettle();

      expect(controller.libraryBooks, isEmpty);
      expect(find.byType(ReaderScreen), findsNothing);
      expect(find.textContaining('could not be opened as an EPUB'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('Library offers EPUB import, opens text import and tags EPUB books', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(
            theme: buildLumenTheme(Brightness.light),
            home: Scaffold(body: LibraryScreen(onOpenSettings: () {}, onNavigate: (_) {})),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Your Library is empty'), findsOneWidget);
      expect(find.text('Import EPUB'), findsOneWidget);
      expect(find.text('Import text'), findsOneWidget);
      expect(find.byTooltip('Import book'), findsOneWidget);

      await tester.tap(find.byTooltip('Import book'));
      await tester.pumpAndSettle();
      expect(find.text('Choose an .epub book from Files'), findsOneWidget);
      expect(find.text('Paste or type a chapter, story or notes'), findsOneWidget);
      await tester.tap(find.text('Import text').last);
      await tester.pumpAndSettle();
      expect(find.byType(TextImportScreen), findsOneWidget);

      Navigator.of(tester.element(find.byType(TextImportScreen))).pop();
      await tester.pumpAndSettle();
      controller.addEpubBook(const EpubBook(title: 'Garden', author: 'Ada', paragraphs: ['A.', 'B.']));
      await tester.pumpAndSettle();
      expect(find.text('Your Library is empty'), findsNothing);
      expect(find.text('EPUB'), findsOneWidget);
      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('Garden'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });
  });

  group('NeuTTS Mini 1', () {
    const base = 'https://neuphonic-neutts-mini-1.hf.space';

    test('exposes all 20 built-in voices with a keyless CPU payload', () {
      expect(NeuttsTts.voices.length, 20);
      expect(NeuttsTts.voices.map((v) => v.id).toSet().length, 20);
      expect(NeuttsTts.voices.map((v) => v.name).toList(), [
        'Arthur', 'Nora', 'Jonas', 'Lena', 'Javier', 'Valeria', 'Camille', 'Louis', 'Elise', 'Giulia',
        'Luca', 'Haruka', 'Ren', 'Minji', 'Junho', 'Rafael', 'Sofia', 'Wei', 'Lin', 'Jun',
      ]);
      expect(NeuttsTts.voices.every((v) => v.engine == 'neutts'), isTrue);
      expect(NeuttsTts.voices.where((v) => v.locale == 'en').length, 2);
      expect(NeuttsTts.voices.where((v) => v.locale == 'de').length, 2);
      expect(NeuttsTts.voices.where((v) => v.locale == 'fr').length, 3);
      expect(NeuttsTts.voices.where((v) => v.locale == 'zh').length, 3);
      expect(NeuttsTts.voices.where((v) => v.locale == 'ja').length, 2);
      expect(NeuttsTts.isKnownVoice('arthur'), isTrue);
      expect(NeuttsTts.isKnownVoice('nope'), isFalse);
      expect(NeuttsTts.voiceById('nope').id, 'arthur');
      expect(NeuttsTts.voiceById('wei').name, 'Wei');
      expect(NeuttsTts.languageNameFor(NeuttsTts.voiceById('jonas')), 'German');
      expect(NeuttsTts.payload('Hello there', NeuttsTts.voiceById('arthur')), ['Hello there', 'English', 'Built-in voice', 'Arthur', null, null, '']);
      expect(NeuttsTts.payload('Hallo', NeuttsTts.voiceById('jonas')).sublist(1, 4), ['German', 'Built-in voice', 'Jonas']);
      expect(NeuttsTts.payload('你好', NeuttsTts.voiceById('wei')).sublist(1, 4), ['Chinese', 'Built-in voice', 'Wei']);
    });

    test('choosing a NeuTTS voice switches engine and persists across reloads', () async {
      final app = AppController();
      await app.load();
      app.selectNeuttsVoice(NeuttsTts.voiceById('sofia'));
      expect(app.engine, 'neutts');
      expect(app.neuttsVoice, 'sofia');
      expect(app.neuttsVoiceName, 'Sofia');
      expect(app.activeVoiceLabel, 'Sofia');
      expect(app.activeEngineLabel, 'NeuTTS Mini 1');
      expect(app.engineSupportsPitch, isFalse);
      expect(app.pitchSupportNote, contains('no pitch control'));
      expect(app.engineUsesNativeSpeed, isFalse);
      expect(app.activeSpeed, 1.0);
      app.setActiveSpeed(1.3);
      expect(app.cloudSpeed, 1.3);
      expect(app.activeSpeed, 1.3);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lumen.v2.engine'), 'neutts');
      expect(prefs.getString('lumen.v2.neuttsVoice'), 'sofia');
      expect(prefs.getString('lumen.v2.neuttsVoiceName'), 'Sofia');

      final again = AppController();
      await again.load();
      expect(again.engine, 'neutts');
      expect(again.neuttsVoice, 'sofia');
      expect(again.activeVoiceLabel, 'Sofia');
      expect(again.activeEngineLabel, 'NeuTTS Mini 1');
      expect(again.activeSpeed, 1.3);
    });

    test('streamed feed updates are de-duplicated by item key', () {
      final seen = <int, List<WordTiming>>{};
      final blank = {'k': 0, 'w': []};
      final one = {'k': 1, 'w': [['One', 0, 0.24]]};
      final two = {'k': 2, 'w': [['two', 0.24, 0.44]]};
      final done = {'k': 3, 'w': []};
      expect(NeuttsTts.wordsFromFeed([[blank]], seen), isEmpty);
      expect(NeuttsTts.wordsFromFeed([[blank, one]], seen).map((w) => w.text).toList(), ['One']);
      // The same cumulative frame arriving again adds nothing twice.
      final grown = NeuttsTts.wordsFromFeed([[blank, one, two, done]], seen);
      expect(grown.map((w) => w.text).toList(), ['One', 'two']);
      expect(grown[0].startMs, 0);
      expect(grown[0].endMs, 240);
      expect(grown[1].startMs, 240);
      expect(grown[1].endMs, 440);
      // Malformed frames and entries are ignored.
      expect(NeuttsTts.wordsFromFeed(null, seen), isEmpty);
      expect(NeuttsTts.wordsFromFeed(['not a feed'], seen), isEmpty);
      final messy = <int, List<WordTiming>>{};
      NeuttsTts.wordsFromFeed([
        [
          {'k': 1, 'w': [['ok', 0, 0.5], ['bad'], 'junk', [42, 0, 1]]},
        ],
        [],
      ], messy);
      expect(messy[1]!.map((w) => w.text).toList(), ['ok', '42']);
    });

    test('synthesizes through the public Space, streams word timings and offsets chunks', () async {
      final long1 = 'A' * 290;
      final long2 = 'B' * 20;
      final audio1 = _wav(24000);
      final audio2 = _wav(12000);
      var posts = 0;
      final bodies = <List<dynamic>>[];
      http.Response sse(String body) => http.Response(body, 200, headers: {'content-type': 'text/event-stream'});
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == base + '/gradio_api/call/generate') {
          posts++;
          bodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          return http.Response(jsonEncode({'event_id': 'e' + posts.toString()}), 200);
        }
        if (request.method == 'GET' && url == base + '/gradio_api/call/generate/e1') {
          return sse(
            'event: generating\n'
            'data: ' + jsonEncode([[{'k': 1, 'w': [[long1, 0, 0.5]]}], []]) + '\n\n'
            'event: complete\n'
            'data: ' + jsonEncode([null, {'path': '/o1.wav', 'url': base + '/gradio_api/file=/o1.wav'}]) + '\n\n',
          );
        }
        if (request.method == 'GET' && url == base + '/gradio_api/call/generate/e2') {
          return sse(
            'event: generating\n'
            'data: ' + jsonEncode([[{'k': 1, 'w': [[long2, 0, 0.25]]}], []]) + '\n\n'
            'event: complete\n'
            'data: ' + jsonEncode([null, {'path': '/o2.wav', 'url': base + '/gradio_api/file=/o2.wav'}]) + '\n\n',
          );
        }
        if (url == base + '/gradio_api/file=/o1.wav') return http.Response.bytes(audio1, 200);
        if (url == base + '/gradio_api/file=/o2.wav') return http.Response.bytes(audio2, 200);
        return http.Response('not found', 404);
      });

      final result = await NeuttsTts.synthesize(text: long1 + ' ' + long2, voice: 'arthur', client: client);
      expect(posts, 2, reason: 'text over the 300 character cap is split into two requests');
      expect(bodies[0], [long1, 'English', 'Built-in voice', 'Arthur', null, null, '']);
      expect(bodies[1], [long2, 'English', 'Built-in voice', 'Arthur', null, null, '']);
      expect(result.audio.length, 44 + 48000 + 24000);
      expect(result.words.length, 2);
      expect(result.words[0].text, long1);
      expect(result.words[0].startMs, 0);
      expect(result.words[0].endMs, 500);
      // The second chunk's words are shifted by the first clip's real length.
      expect(result.words[1].text, long2);
      expect(result.words[1].startMs, 1000);
      expect(result.words[1].endMs, 1250);

      // The resulting timings map onto the long paragraph for measured highlighting.
      final tl = WordTimeline.fromTimings(long1 + ' ' + long2, result.words)!;
      expect(tl.measured, isTrue);
      expect(tl.startMs, [0, 1000]);
      expect(tl.cutChars, [290, 311]);
    });
  });

  group('NeuTTS family', () {
    const nanoBase = 'https://neuphonic-neutts-nano-multilingual-collection.hf.space';
    const airBase = 'https://neuphonic-neutts-air.hf.space';
    const twoEBase = 'https://neuphonic-neutts-2e.hf.space';
    http.Response sse(String body) => http.Response(body, 200, headers: {'content-type': 'text/event-stream'});

    setUp(() {
      NeuttsTts.debugResetNanoDefaults();
      NeuttsTts.debugClearUploadCache();
    });

    test('exposes Nano, Air and 2E voices and routes clones to the best model', () async {
      expect(NeuttsModels.all.map((m) => m.id).toList(), ['neutts', 'neutts_nano', 'neutts_air', 'neutts_2e']);
      expect(NeuttsModels.nano.label, 'NeuTTS Nano');
      expect(NeuttsModels.nano.baseUrl, nanoBase);
      expect(NeuttsModels.nano.apiName, 'infer');
      expect(NeuttsModels.nano.gpu, isTrue);
      expect(NeuttsModels.nano.languages, ['en', 'es', 'de', 'fr']);
      expect(NeuttsModels.air.label, 'NeuTTS Air');
      expect(NeuttsModels.air.baseUrl, airBase);
      expect(NeuttsModels.air.apiName, 'predict');
      expect(NeuttsModels.air.gpu, isTrue);
      expect(NeuttsModels.air.languages, ['en']);
      expect(NeuttsModels.twoE.label, 'NeuTTS 2E');
      expect(NeuttsModels.twoE.baseUrl, twoEBase);
      expect(NeuttsModels.twoE.apiName, 'infer');
      expect(NeuttsModels.twoE.gpu, isTrue);
      expect(NeuttsModels.twoE.languages, ['en']);
      expect(NeuttsModels.byId('neutts_nano').id, 'neutts_nano');
      expect(NeuttsModels.byId('missing').id, 'neutts');

      expect(NeuttsModels.bestForClone('en').id, 'neutts_air');
      expect(NeuttsModels.bestForClone('es').id, 'neutts_nano');
      expect(NeuttsModels.bestForClone('de').id, 'neutts_nano');
      expect(NeuttsModels.bestForClone('fr').id, 'neutts_nano');
      for (final code in ['it', 'ja', 'ko', 'pt', 'zh']) {
        expect(NeuttsModels.bestForClone(code).id, 'neutts', reason: code);
      }

      // Nano: four ready-to-pick built-in reference voices.
      expect(NeuttsTts.nanoReferences.length, 4);
      expect(NeuttsTts.nanoVoices.map((v) => v.id).toList(), ['nano-jo', 'nano-mateo', 'nano-greta', 'nano-juliette']);
      expect(NeuttsTts.nanoVoices.map((v) => v.name).toList(), ['Jo', 'Mateo', 'Greta', 'Juliette']);
      expect(NeuttsTts.nanoVoices.map((v) => v.locale).toList(), ['en', 'es', 'de', 'fr']);
      expect(NeuttsTts.nanoVoices.every((v) => v.engine == 'neutts_nano'), isTrue);
      expect(NeuttsTts.nanoVoices.every((v) => v.tags.first == 'NeuTTS Nano'), isTrue);
      expect(NeuttsTts.nanoReferences.map((r) => r.fileName).toList(), ['jo.wav', 'mateo.wav', 'greta.wav', 'juliette.wav']);
      expect(NeuttsTts.nanoReferences.every((r) => r.refText.isNotEmpty && r.refAudioPath.startsWith('/tmp/gradio/')), isTrue);
      expect(NeuttsTts.builtInVoicesFor('neutts_nano').length, 4);
      expect(NeuttsTts.builtInVoicesFor('neutts').length, 20);

      // Air: clone-only, no built-in voices.
      expect(NeuttsTts.builtInVoicesFor('neutts_air'), isEmpty);
      expect(NeuttsTts.nanoVoiceById('nope').id, 'nano-jo');
      expect(NeuttsTts.nanoVoiceById('nano-greta').name, 'Greta');
      expect(NeuttsTts.nanoReferenceById('nano-juliette').locale, 'fr');

      // 2E: four speakers x seven emotions as individual voices.
      expect(NeuttsTts.twoESpeakers, ['emily', 'paul', 'sophie', 'steven']);
      expect(NeuttsTts.twoEEmotions, ['neutral', 'angry', 'sad', 'happy', 'surprised', 'disgusted', 'fearful']);
      expect(NeuttsTts.twoEVoices.length, 28);
      expect(NeuttsTts.twoEVoices.map((v) => v.id).toSet().length, 28);
      expect(NeuttsTts.builtInVoicesFor('neutts_2e').length, 28);
      final sadPaul = NeuttsTts.twoEVoices.firstWhere((v) => v.id == '2e-paul-sad');
      expect(sadPaul.name, 'Paul · Sad');
      expect(sadPaul.locale, 'en');
      expect(sadPaul.engine, 'neutts_2e');
      expect(sadPaul.tags, ['NeuTTS 2E', 'English', 'GPU', 'Paul', 'Sad']);
      expect(NeuttsTts.twoEVoiceById('2e-steven-fearful').name, 'Steven · Fearful');
      expect(NeuttsTts.twoEVoiceById('nope').id, '2e-emily-neutral');
      expect(NeuttsTts.isKnownVoice('nano-mateo'), isTrue);
      expect(NeuttsTts.isKnownVoice('2e-paul-happy'), isTrue);
      expect(NeuttsTts.isKnownVoice('nope'), isFalse);

      // Payloads for each Space.
      expect(NeuttsTts.airPayload('Hello', refText: 'My sample.', serverPath: '/tmp/a.wav'), [
        'My sample.',
        {'path': '/tmp/a.wav', 'meta': {'_type': 'gradio.FileData'}},
        'Hello',
      ]);
      expect(
        NeuttsTts.nanoPayload('Hola', refText: 'Referencia.', refAudio: '/tmp/default.wav', languageName: 'Spanish'),
        ['Referencia.', '/tmp/default.wav', 'Hola', 'Spanish'],
      );
      expect(NeuttsTts.twoEPayload('Hello', speaker: 'emily', emotion: 'happy'), ['Hello', 'emily', 'happy', 1.0, 50]);

      // AppController picks sensible defaults for each model and persists them.
      SharedPreferences.setMockInitialValues({});
      final app = AppController();
      await app.load();
      expect(app.engine, 'edge');

      app.setEngine('neutts_nano');
      expect(app.engine, 'neutts_nano');
      expect(app.neuttsVoice, 'nano-jo');
      expect(app.neuttsVoiceName, 'Jo');
      expect(app.activeVoiceLabel, 'Jo');
      expect(app.activeEngineLabel, 'NeuTTS Nano');
      expect(app.engineSupportsPitch, isFalse);
      expect(app.pitchSupportNote, contains('NeuTTS Nano'));
      expect(app.engineUsesNativeSpeed, isFalse);
      app.selectNeuttsVoice(NeuttsTts.nanoVoices[1]);
      expect(app.engine, 'neutts_nano');
      expect(app.neuttsVoice, 'nano-mateo');
      expect(app.neuttsVoiceName, 'Mateo');
      app.setActiveSpeed(1.4);
      expect(app.cloudSpeed, 1.4);
      expect(app.activeSpeed, 1.4);

      app.setEngine('neutts_2e');
      expect(app.neuttsVoice, '2e-emily-neutral');
      expect(app.neuttsVoiceName, 'Emily · Neutral');
      expect(app.activeVoiceLabel, 'Emily · Neutral');
      expect(app.activeEngineLabel, 'NeuTTS 2E');
      expect(app.pitchSupportNote, contains('emotion'));
      app.selectNeuttsVoice(NeuttsTts.twoEVoices.firstWhere((v) => v.id == '2e-paul-sad'));
      expect(app.engine, 'neutts_2e');
      expect(app.neuttsVoice, '2e-paul-sad');
      expect(app.activeVoiceLabel, 'Paul · Sad');
      expect(app.activeSpeed, 1.4);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lumen.v2.engine'), 'neutts_2e');
      expect(prefs.getString('lumen.v2.neuttsVoice'), '2e-paul-sad');
      expect(prefs.getString('lumen.v2.neuttsVoiceName'), 'Paul · Sad');

      final saved = AppController();
      await saved.load();
      expect(saved.engine, 'neutts_2e');
      expect(saved.neuttsVoice, '2e-paul-sad');
      expect(saved.neuttsVoiceName, 'Paul · Sad');
      expect(saved.activeSpeed, 1.4);

      // Air has no built-in voice: it starts empty and says so.
      app.setEngine('neutts_air');
      expect(app.engine, 'neutts_air');
      expect(app.neuttsVoice, '');
      expect(app.activeVoiceLabel, 'Clone a voice');
      expect(app.activeEngineLabel, 'NeuTTS Air');
      expect(app.pitchSupportNote, contains('NeuTTS Air'));

      app.setEngine('neutts');
      expect(app.neuttsVoice, 'arthur');
      expect(app.neuttsVoiceName, 'Arthur');
      expect(app.activeEngineLabel, 'NeuTTS Mini 1');
      app.dispose();
      saved.dispose();
    });

    test('Nano built-in voices call infer with the bundled reference and the HF token', () async {
      final wav = _wav(24000);
      final bodies = <List<dynamic>>[];
      final auths = <String?>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == nanoBase + '/gradio_api/call/infer') {
          auths.add(request.headers['authorization']);
          bodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          return http.Response(jsonEncode({'event_id': 'e1'}), 200);
        }
        if (request.method == 'GET' && url == nanoBase + '/gradio_api/call/infer/e1') {
          auths.add(request.headers['authorization']);
          return sse('event: complete\ndata: ' + jsonEncode([{'path': '/o.wav', 'url': nanoBase + '/gradio_api/file=/o.wav'}]) + '\n\n');
        }
        if (url == nanoBase + '/gradio_api/file=/o.wav') {
          auths.add(request.headers['authorization']);
          return http.Response.bytes(wav, 200);
        }
        return http.Response('not found', 404);
      });

      final result = await NeuttsTts.synthesize(
        text: 'Hola, ¿cómo estás?',
        voice: 'nano-mateo',
        engine: 'neutts_nano',
        token: 'hf_test',
        client: client,
      );
      expect(result.audio, wav);
      expect(result.words, isEmpty);
      expect(bodies.length, 1);
      expect(bodies.single, [
        NeuttsTts.nanoReferences[1].refText,
        {'path': NeuttsTts.nanoReferences[1].refAudioPath, 'meta': {'_type': 'gradio.FileData'}},
        'Hola, ¿cómo estás?',
        'Spanish',
      ]);
      expect(auths, everyElement('Bearer hf_test'));
    });

    test('Nano built-in voices refresh a stale reference through update_defaults and retry', () async {
      final wav = _wav(12000);
      final inferBodies = <List<dynamic>>[];
      final updates = <List<dynamic>>[];
      final order = <String>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == nanoBase + '/gradio_api/call/infer') {
          inferBodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          order.add('infer');
          return http.Response(jsonEncode({'event_id': 'i' + inferBodies.length.toString()}), 200);
        }
        if (request.method == 'GET' && url.startsWith(nanoBase + '/gradio_api/call/infer/i')) {
          final n = int.parse(url.substring(url.lastIndexOf('/i') + 2));
          if (n == 1) {
            order.add('error');
            return sse('event: error\ndata: ' + jsonEncode({'error': "FileNotFoundError: [Errno 2] No such file or directory: '/tmp/old/greta.wav'"}) + '\n\n');
          }
          return sse('event: complete\ndata: ' + jsonEncode([{'path': '/o.wav', 'url': nanoBase + '/gradio_api/file=/o.wav'}]) + '\n\n');
        }
        if (request.method == 'POST' && url == nanoBase + '/gradio_api/call/update_defaults') {
          updates.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          order.add('update_defaults');
          return http.Response(jsonEncode({'event_id': 'u1'}), 200);
        }
        if (request.method == 'GET' && url == nanoBase + '/gradio_api/call/update_defaults/u1') {
          return sse(
            'event: complete\ndata: ' +
                jsonEncode([
                  'Ein frischer Referenztext.',
                  {'path': '/tmp/new/greta.wav', 'meta': {'_type': 'gradio.FileData'}, 'url': nanoBase + '/gradio_api/file=/tmp/new/greta.wav'},
                  'Standardtext',
                ]) +
                '\n\n',
          );
        }
        if (url == nanoBase + '/gradio_api/file=/o.wav') return http.Response.bytes(wav, 200);
        return http.Response('not found', 404);
      });

      final result = await NeuttsTts.synthesize(text: 'Hallo zusammen.', voice: 'nano-greta', engine: 'neutts_nano', client: client);
      expect(result.audio, wav);
      expect(order, ['infer', 'error', 'update_defaults', 'infer']);
      expect(updates.single, ['German']);
      expect(inferBodies.length, 2);
      expect(inferBodies[0][0], NeuttsTts.nanoReferences[2].refText);
      expect((inferBodies[0][1] as Map)['path'], NeuttsTts.nanoReferences[2].refAudioPath);
      expect(inferBodies[1], [
        'Ein frischer Referenztext.',
        {'path': '/tmp/new/greta.wav', 'meta': {'_type': 'gradio.FileData'}, 'url': nanoBase + '/gradio_api/file=/tmp/new/greta.wav'},
        'Hallo zusammen.',
        'German',
      ]);

      // The refreshed reference is reused for the next sentence without
      // calling update_defaults again.
      final again = await NeuttsTts.synthesize(text: 'Noch ein Satz.', voice: 'nano-greta', engine: 'neutts_nano', client: client);
      expect(again.audio, wav);
      expect(updates.length, 1);
      expect(inferBodies.length, 3);
      expect(inferBodies[2][0], 'Ein frischer Referenztext.');
      expect((inferBodies[2][1] as Map)['path'], '/tmp/new/greta.wav');
    });

    test('2E synthesizes with the chosen speaker, emotion and token', () async {
      final wav = _wav(24000);
      final bodies = <List<dynamic>>[];
      final auths = <String?>[];
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == twoEBase + '/gradio_api/call/infer') {
          auths.add(request.headers['authorization']);
          bodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          return http.Response(jsonEncode({'event_id': 'e1'}), 200);
        }
        if (request.method == 'GET' && url == twoEBase + '/gradio_api/call/infer/e1') {
          auths.add(request.headers['authorization']);
          return sse('event: complete\ndata: ' + jsonEncode([{'path': '/o.wav', 'url': twoEBase + '/gradio_api/file=/o.wav'}]) + '\n\n');
        }
        if (url == twoEBase + '/gradio_api/file=/o.wav') {
          auths.add(request.headers['authorization']);
          return http.Response.bytes(wav, 200);
        }
        return http.Response('not found', 404);
      });

      final result = await NeuttsTts.synthesize(
        text: 'I am thrilled!',
        voice: '2e-paul-happy',
        engine: 'neutts_2e',
        token: 'hf_2e',
        client: client,
      );
      expect(result.audio, wav);
      expect(result.words, isEmpty);
      expect(bodies.single, ['I am thrilled!', 'paul', 'happy', 1.0, 50]);
      expect(auths, everyElement('Bearer hf_2e'));

      // Unknown 2E ids fall back to Emily · Neutral rather than crashing.
      bodies.clear();
      final fallbackClient = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == twoEBase + '/gradio_api/call/infer') {
          bodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          return http.Response(jsonEncode({'event_id': 'f1'}), 200);
        }
        if (request.method == 'GET' && url == twoEBase + '/gradio_api/call/infer/f1') {
          return sse('event: complete\ndata: ' + jsonEncode([{'path': '/o.wav', 'url': twoEBase + '/gradio_api/file=/o.wav'}]) + '\n\n');
        }
        if (url == twoEBase + '/gradio_api/file=/o.wav') return http.Response.bytes(wav, 200);
        return http.Response('not found', 404);
      });
      await NeuttsTts.synthesize(text: 'Hello', voice: 'unknown', engine: 'neutts_2e', client: fallbackClient);
      expect(bodies.single.sublist(1, 3), ['emily', 'neutral']);
    });

    test('Air without a cloned voice explains what to do instead of speaking', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response('should not be called', 500);
      });
      await expectLater(
        NeuttsTts.synthesize(text: 'Hello', voice: '', engine: 'neutts_air', client: client),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('only speaks cloned voices'))),
      );
      expect(calls, 0);
    });
  });

  group('ElevenLabs alignment', () {
    test('character alignment becomes whole-word timings', () {
      final words = ElevenLabsApi.wordsFromAlignment({
        'characters': ['H', 'i', ' ', 't', 'h', 'e', 'r', 'e', '!'],
        'character_start_times_seconds': [0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.5],
        'character_end_times_seconds': [0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.5, 0.6],
      });
      expect(words.length, 2);
      expect(words[0].text, 'Hi');
      expect(words[0].startMs, 0);
      expect(words[0].endMs, 100);
      expect(words[1].text, 'there!');
      expect(words[1].startMs, 150);
      expect(words[1].endMs, 600);
      expect(ElevenLabsApi.wordsFromAlignment(null), isEmpty);
      expect(ElevenLabsApi.wordsFromAlignment({'characters': 'x'}), isEmpty);

      // A chunk may carry several characters at one time; they stay one word.
      final multi = ElevenLabsApi.wordsFromAlignment({
        'characters': ['He', 'llo', ' ', 'you'],
        'character_start_times_seconds': [0, 0.1, 0.2, 0.3],
        'character_end_times_seconds': [0.1, 0.2, 0.3, 0.5],
      });
      expect(multi.map((w) => w.text).toList(), ['Hello', 'you']);
      expect(multi[0].startMs, 0);
      expect(multi[0].endMs, 200);
      expect(multi[1].startMs, 300);
      expect(multi[1].endMs, 500);

      final tl = WordTimeline.fromTimings('Hi there!', words)!;
      expect(tl.cutChars, [2, 9]);
      expect(tl.charsAtMs(100), 2);
      expect(tl.charsAtMs(150), 9);
    });
  });

  group('Reader pronunciation and playlist seek', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('lumen_seek_');
    });
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<void> settleUntil(bool Function() done, String what) async {
      final sw = Stopwatch()..start();
      while (!done()) {
        if (sw.elapsed > const Duration(seconds: 10)) fail('Timed out waiting for ' + what);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    PlaybackController pretend(AppController controller, {void Function(String text)? onSynth}) {
      return PlaybackController(enableAudio: false)
        ..debugCacheDir = dir.path
        ..debugPretendPlayer = true
        ..debugSynth = (app, text) async {
          onSynth?.call(text);
          return _wav(24000); // 1.0 s of 24 kHz PCM
        };
    }

    test('respellings change what the voice says and invalidate only the affected clip', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      const para = 'Please read this, read it again.';
      final book = controller.addAndOpen(_book('pr2', paragraphs: const [para, 'Another line.']));
      final calls = <String>[];
      final playback = pretend(controller, onSynth: calls.add);

      await playback.startAt(controller, book, 0);
      await settleUntil(() => calls.length >= 2, 'both clips to be synthesized; calls=' + calls.toString());
      expect(calls.toSet(), {para, 'Another line.'});

      // Add a pronunciation: the paragraph is synthesized again with "red".
      controller.setPronunciation('read', 'red');
      await playback.startAt(controller, book, 0);
      await settleUntil(() => calls.length >= 4, 'the respelled paragraph and its lookahead; calls=' + calls.toString());
      expect(calls.sublist(2).toSet(), {'Please red this, red it again.', 'Another line.'});

      // The written text is still what the reader highlights: a timeline cut
      // on the clip text lands on whole written words.
      playback.debugSetSpokenChars(11); // through the first "read"
      expect(playback.spokenChars, 11);
      playback.debugSetSpokenChars(14); // inside "this" snaps back to its start
      expect(playback.spokenChars, 12);
      playback.debugSetSpokenChars(18); // "this,"
      expect(playback.spokenChars, 18);

      // Restoring the old dictionary reuses the first clip from cache.
      controller.removePronunciation('read');
      final before = calls.length;
      await playback.startAt(controller, book, 0);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(calls.length, before, reason: 'the original clip is still cached under its own key');

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    test('seeking to a word inside the loaded playlist only seeks the player', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      const paragraphs = ['One two three four.', 'Second line here.'];
      final book = controller.addAndOpen(_book('seek1', paragraphs: paragraphs));
      final playback = pretend(controller);
      final log = playback.debugTransportLog;

      await playback.startAt(controller, book, 0);
      await settleUntil(() => log.contains('load:2') || log.contains('append:1'), 'the whole run to be loaded; log=' + log.toString());
      // "three" is the third word of the first paragraph.
      final expectedMs = WordTimeline.estimate(paragraphs[0], 1000).startMs[2];
      final before = log.length;
      final handled = await playback.seekToChar(controller, book, 0, startChar: 8);
      expect(handled, isTrue);
      expect(playback.index, 0);
      expect(playback.spokenChars, 8);
      expect(playback.isPlaying, isTrue);
      expect(playback.isLoading, isFalse);
      expect(log.sublist(before), ['seek:0', 'seekAt:0:' + expectedMs.toString(), 'play']);
      expect(log.where((e) => e == 'stop').length, 1, reason: 'seeking never reloads the run: ' + log.toString());
      expect(log.where((e) => e.startsWith('load:')).length, 1);
      expect(controller.bookById('seek1')!.paragraphIndex, 0);

      // A word in a later paragraph of the same run seeks to that slot.
      final atNext = log.length;
      final handledNext = await playback.seekToChar(controller, book, 1, startChar: 0);
      expect(handledNext, isTrue);
      expect(playback.index, 1);
      expect(playback.spokenChars, 0);
      expect(log.sublist(atNext), ['seek:1', 'play']);

      // Mid-word taps count from the start of that word.
      final atFirst = log.length;
      final handledFirst = await playback.seekToChar(controller, book, 0, startChar: 12);
      expect(handledFirst, isTrue);
      expect(playback.spokenChars, 8);
      expect(log.sublist(atFirst), ['seek:0', 'seekAt:0:' + expectedMs.toString(), 'play']);

      // Changing the dictionary mid-run makes the loaded clips stale: the
      // shortcut declines so the reader reloads in the new pronunciation.
      controller.setPronunciation('one', 'won');
      expect(await playback.seekToChar(controller, book, 0, startChar: 0), isFalse);
      expect(log.length, greaterThanOrEqualTo(atFirst + 3));

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    test('words without any timeline fall back instead of seeking blindly', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      final book = controller.addAndOpen(_book('seek2', paragraphs: const ['Alpha beta gamma.', 'Next one.']));
      // A non-WAV stub has no clip duration and no timings, so the time of a
      // mid-paragraph word is unknown; only the paragraph start can be seeked.
      final playback = PlaybackController(enableAudio: false)
        ..debugCacheDir = dir.path
        ..debugPretendPlayer = true
        ..debugSynth = (app, text) async => Uint8List.fromList(List<int>.filled(600, 7));
      final log = playback.debugTransportLog;
      await playback.startAt(controller, book, 0);
      await settleUntil(() => log.contains('load:2') || log.contains('append:1'), 'the whole run to be loaded; log=' + log.toString());
      expect(await playback.seekToChar(controller, book, 0, startChar: 6), isFalse);
      expect(await playback.seekToChar(controller, book, 0, startChar: 0), isTrue);
      expect(log.last, 'play');
      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    test('seeking inside a run that started mid-paragraph times the suffix clip', () async {
      final controller = AppController();
      await controller.load();
      controller.setEngine('kitten');
      const para = 'One two three four five.';
      final book = controller.addAndOpen(_book('seek3', paragraphs: const [para, 'Second line here.']));
      final playback = pretend(controller);
      final log = playback.debugTransportLog;

      // Start reading at "three" (offset 8): slot 0 holds only the suffix.
      await playback.startAt(controller, book, 0, startChar: 8);
      await settleUntil(() => log.contains('load:2') || log.contains('append:1'), 'the whole run to be loaded; log=' + log.toString());
      expect(playback.spokenChars, 8);

      // Tapping "four" (offset 14, relative 6 in the suffix clip) seeks by the
      // suffix's own timeline rather than the whole paragraph's.
      final suffix = para.substring(8);
      final expectedMs = WordTimeline.estimate(suffix, 1000, pronunciations: const {}).startMs[1];
      final before = log.length;
      final handled = await playback.seekToChar(controller, book, 0, startChar: 14);
      expect(handled, isTrue);
      expect(playback.index, 0);
      expect(playback.spokenChars, 14);
      expect(playback.isPlaying, isTrue);
      expect(log.sublist(before), ['seek:0', 'seekAt:0:' + expectedMs.toString(), 'play']);
      expect(log.where((e) => e == 'stop').length, 1, reason: 'no reload: ' + log.toString());

      // A word before the suffix clip's start cannot be seeked in place.
      expect(await playback.seekToChar(controller, book, 0, startChar: 4), isFalse);
      // A later paragraph of the run is a whole-paragraph clip and still seeks.
      expect(await playback.seekToChar(controller, book, 1, startChar: 0), isTrue);

      await playback.stop();
      playback.dispose();
      controller.dispose();
    });

    testWidgets('pronunciation guide sheet adds, edits and removes words', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      final playback = PlaybackController(enableAudio: false);
      controller.addAndOpen(_book('pr3', paragraphs: const ['Please read this.']));

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'pr3')),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Pronunciation guide'));
      await tester.pumpAndSettle();
      expect(find.text('Pronunciation guide'), findsOneWidget);
      expect(find.textContaining('No words yet.'), findsOneWidget);

      // Two words are rejected with a plain hint and nothing is saved.
      await tester.enterText(find.byKey(const ValueKey('pronunciation-word')), 'two words');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), 'x');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pump();
      expect(controller.pronunciations, isEmpty);
      expect(find.text('Type one word, like read or GIF.'), findsOneWidget);

      // A valid entry is saved in normalized form and shown in the list.
      await tester.enterText(find.byKey(const ValueKey('pronunciation-word')), 'Read');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), 'red');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pumpAndSettle();
      expect(controller.pronunciations, {'read': 'red'});
      expect(find.textContaining('No words yet.'), findsNothing);
      expect(find.byTooltip('Remove pronunciation for read'), findsOneWidget);
      expect(find.byTooltip('Edit pronunciation for read'), findsOneWidget);

      // Editing loads the entry into the fields; saving replaces it.
      await tester.tap(find.byTooltip('Edit pronunciation for read'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('pronunciation-word'))).controller!.text, 'read');
      expect(tester.widget<TextField>(find.byKey(const ValueKey('pronunciation-say'))).controller!.text, 'red');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), 'reed');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pumpAndSettle();
      expect(controller.pronunciations, {'read': 'reed'});

      // Removing brings the empty state back.
      await tester.tap(find.byTooltip('Remove pronunciation for read'));
      await tester.pumpAndSettle();
      expect(controller.pronunciations, isEmpty);
      expect(find.textContaining('No words yet.'), findsOneWidget);

      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('pronunciation sheet keeps special characters in words and respellings', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      final playback = PlaybackController(enableAudio: false);
      controller.addAndOpen(_book('pr4', paragraphs: const ['Read the R&B C++ guide.']));

      await tester.pumpWidget(AnimatedBuilder(
        animation: Listenable.merge([controller, playback]),
        builder: (_, _) => LumenScope(
          app: controller,
          playback: playback,
          child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'pr4')),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Pronunciation guide'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('pronunciation-word')), 'R&B');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), ' /ˈɑːr & biː/ ');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pumpAndSettle();
      expect(controller.pronunciations, {'rb': '/ˈɑːr & biː/'});
      expect(find.byTooltip('Remove pronunciation for rb'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('pronunciation-word')), 'C++');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), 'see plus plus');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pumpAndSettle();
      expect(controller.pronunciations['c'], 'see plus plus');

      // A symbol-only respelling that a voice reads out is accepted too.
      await tester.enterText(find.byKey(const ValueKey('pronunciation-word')), 'symbol');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), '%');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pumpAndSettle();
      expect(controller.pronunciations['symbol'], '%');

      // Punctuation alone is still refused.
      await tester.enterText(find.byKey(const ValueKey('pronunciation-word')), 'read');
      await tester.enterText(find.byKey(const ValueKey('pronunciation-say')), '...');
      await tester.tap(find.text('Save pronunciation'));
      await tester.pump();
      expect(controller.pronunciations.containsKey('read'), isFalse);
      expect(find.textContaining('Type how it should sound'), findsOneWidget);

      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });
  });
  group('NeuTTS voice cloning', () {
    const base = 'https://neuphonic-neutts-mini-1.hf.space';
    const airBase = 'https://neuphonic-neutts-air.hf.space';
    const nanoBase = 'https://neuphonic-neutts-nano-multilingual-collection.hf.space';
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

    setUp(() {
      NeuttsTts.debugClearUploadCache();
      NeuttsTts.debugResetNanoDefaults();
    });

    void mockPathProvider(Directory dir) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') return dir.path;
        if (call.method == 'getTemporaryDirectory') return dir.path;
        return null;
      });
    }

    void clearPathProvider() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    }

    Directory tempDir(String prefix) {
      final dir = Directory.systemTemp.createTempSync(prefix);
      addTearDown(() {
        try {
          dir.deleteSync(recursive: true);
        } catch (_) {}
      });
      return dir;
    }

    test('clone model round-trips through JSON and refuses unsafe file names', () {
      final clone = NeuttsClone(
        id: 'clone-1',
        name: 'My narrator',
        languageCode: 'en',
        transcript: 'Hello from my own recording.',
        audioPath: 'C:/docs/neutts_clones/clone-1.m4a',
        durationMs: 6200,
      );
      expect(clone.languageName, 'English');
      expect(clone.fileName, 'clone-1.m4a');
      expect(clone.extension, 'm4a');
      expect(clone.durationLabel, '6.2 s');
      final json = clone.toJson();
      expect(json, {
        'id': 'clone-1',
        'name': 'My narrator',
        'language': 'en',
        'transcript': 'Hello from my own recording.',
        'file': 'clone-1.m4a',
        'durationMs': 6200,
      });
      final back = NeuttsClone.fromJson(json, 'C:/docs')!;
      expect(back.id, 'clone-1');
      expect(back.name, 'My narrator');
      expect(back.transcript, 'Hello from my own recording.');
      expect(back.languageCode, 'en');
      expect(back.durationMs, 6200);
      expect(back.audioPath, 'C:/docs' + Platform.pathSeparator + 'clone-1.m4a');

      // The picker entry carries the language name before the Cloned tag so
      // the NeuTTS request body and the English filter read it correctly.
      final vo = back.toVoiceOption();
      expect(vo.id, 'clone-1');
      expect(vo.engine, 'neutts');
      expect(vo.locale, 'en');
      expect(vo.tags, ['NeuTTS', 'English', 'Cloned']);
      expect(NeuttsTts.languageNameFor(vo), 'English');
      expect(vo.description, contains('English'));
      expect(vo.description, contains('NeuTTS Air'));
      expect(vo.description, contains('NeuTTS Nano'));

      final de = NeuttsClone.fromJson({...json, 'language': 'de', 'file': 'a.wav'}, 'C:/docs')!;
      expect(de.languageName, 'German');
      expect(NeuttsTts.languageNameFor(de.toVoiceOption()), 'German');
      expect(NeuttsClone.fromJson({...json, 'language': 'xx'}, 'C:/docs')!.languageCode, 'en');
      expect(NeuttsClone.fromJson({...json, 'durationMs': -5}, 'C:/docs')!.durationMs, 0);
      expect(NeuttsClone.fromJson({...json, 'durationMs': 'long'}, 'C:/docs')!.durationMs, 0);

      // Unsafe or incomplete entries are refused.
      for (final raw in [
        null,
        'clone-1',
        {...json, 'file': '../escape.wav'},
        {...json, 'file': 'sub/dir.wav'},
        {...json, 'file': r'sub\dir.wav'},
        {...json, 'id': '  '},
        {...json, 'name': ''},
        {...json, 'transcript': '   '},
        {...json, 'file': ''},
      ]) {
        expect(NeuttsClone.fromJson(raw, 'C:/docs'), isNull, reason: 'raw=' + raw.toString());
      }

      // Extension falls back to wav when the stored file name is unusual.
      const odd = NeuttsClone(id: 'clone-2', name: 'N', languageCode: 'en', transcript: 't', audioPath: 'C:/docs/clone-2.bin');
      expect(odd.extension, 'wav');
      const upper = NeuttsClone(id: 'clone-3', name: 'N', languageCode: 'en', transcript: 't', audioPath: 'C:/docs/clone-3.MP3');
      expect(upper.extension, 'mp3');
      const unmeasured = NeuttsClone(id: 'clone-4', name: 'N', languageCode: 'en', transcript: 't', audioPath: 'x.wav');
      expect(unmeasured.durationLabel, '');
    });

    test('clone payload carries the uploaded sample as Gradio FileData', () {
      expect(NeuttsTts.cloneSource, 'Clone from a recording');
      expect(kNeuttsLanguageNames['en'], 'English');
      expect(kNeuttsLanguageNames.length, 9);
      expect(kNeuttsSampleExtensions, ['wav', 'mp3', 'm4a']);
      expect(kNeuttsSampleMaxSeconds, 20);
      expect(kNeuttsSampleMaxBytes, 20 * 1024 * 1024);
      expect(kNeuttsCloneIdPrefix, 'clone-');
      final payload = NeuttsTts.clonePayload(
        'Hello again',
        languageName: 'English',
        voiceName: 'My narrator',
        serverPath: '/tmp/gradio/abc/clone-1.wav',
        transcript: 'Hello from my own recording.',
      );
      expect(payload, [
        'Hello again',
        'English',
        'Clone from a recording',
        'My narrator',
        {
          'path': '/tmp/gradio/abc/clone-1.wav',
          'meta': {'_type': 'gradio.FileData'},
        },
        'Hello from my own recording.',
        '',
      ]);
    });

    test('GradioSpace.uploadFile posts the sample as multipart and reads the server path', () async {
      String? method;
      Uri? uri;
      String? contentType;
      Uint8List? sentBytes;
      final client = MockClient((request) async {
        method = request.method;
        uri = request.url;
        contentType = request.headers['content-type'];
        sentBytes = request.bodyBytes;
        return http.Response(jsonEncode(['/tmp/gradio/abc/clone-1.wav']), 200);
      });
      final bytes = Uint8List.fromList(utf8.encode('sample-audio-bytes'));
      final path = await GradioSpace.uploadFile(
        baseUrl: base,
        bytes: bytes,
        filename: 'clone-1.wav',
        label: 'NeuTTS Mini 1',
        client: client,
      );
      expect(path, '/tmp/gradio/abc/clone-1.wav');
      expect(method, 'POST');
      expect(uri.toString(), base + '/gradio_api/upload');
      expect(contentType, startsWith('multipart/form-data; boundary='));
      final body = latin1.decode(sentBytes!);
      expect(body, contains('name="files"'));
      expect(body, contains('filename="clone-1.wav"'));
      expect(body, contains('sample-audio-bytes'));

      // A JSON object with a path, name or file key is accepted as well.
      final objectClient = MockClient((request) async => http.Response(jsonEncode({'path': '/tmp/gradio/obj.wav'}), 200));
      expect(
        await GradioSpace.uploadFile(baseUrl: base, bytes: bytes, filename: 'x.wav', label: 'NeuTTS Mini 1', client: objectClient),
        '/tmp/gradio/obj.wav',
      );

      // Busy servers, unexpected bodies and missing paths give plain errors.
      final busy = MockClient((request) async => http.Response('busy', 503));
      await expectLater(
        GradioSpace.uploadFile(baseUrl: base, bytes: bytes, filename: 'x.wav', label: 'NeuTTS Mini 1', client: busy),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('waking up or busy'))),
      );
      final notJson = MockClient((request) async => http.Response('<html>oops</html>', 200));
      await expectLater(
        GradioSpace.uploadFile(baseUrl: base, bytes: bytes, filename: 'x.wav', label: 'NeuTTS Mini 1', client: notJson),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('unexpected upload response'))),
      );
      final noPath = MockClient((request) async => http.Response(jsonEncode({'detail': 'no'}), 200));
      await expectLater(
        GradioSpace.uploadFile(baseUrl: base, bytes: bytes, filename: 'x.wav', label: 'NeuTTS Mini 1', client: noPath),
        throwsA(isA<GradioTtsException>().having((e) => e.message, 'message', contains('did not accept the voice sample'))),
      );
    });

    test('a Mini 1 clone keeps its payload, word timings and upload cache across chunks', () async {
      final dir = tempDir('neutts_clone_');
      final sample = File(dir.path + Platform.pathSeparator + 'sample.m4a')..writeAsBytesSync(List<int>.generate(32, (i) => i));
      final clone = NeuttsClone(
        id: 'clone-abc',
        name: 'La voce',
        languageCode: 'it',
        transcript: 'Questo è il mio campione.',
        audioPath: sample.path,
        durationMs: 6000,
      );
      final long1 = 'A' * 290;
      final long2 = 'B' * 20;
      final audio1 = _wav(24000);
      final audio2 = _wav(12000);
      final uploads = <String>[];
      final bodies = <List<dynamic>>[];
      http.Response sse(String body) => http.Response(body, 200, headers: {'content-type': 'text/event-stream'});
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == base + '/gradio_api/upload') {
          uploads.add(utf8.decode(request.bodyBytes, allowMalformed: true));
          return http.Response(jsonEncode(['/tmp/gradio/xyz/clone-abc.m4a']), 200);
        }
        if (request.method == 'POST' && url == base + '/gradio_api/call/generate') {
          bodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          return http.Response(jsonEncode({'event_id': 'g' + bodies.length.toString()}), 200);
        }
        if (request.method == 'GET' && url == base + '/gradio_api/call/generate/g1') {
          return sse(
            'event: generating\n'
            'data: ' + jsonEncode([[{'k': 1, 'w': [[long1, 0, 0.5]]}], []]) + '\n\n'
            'event: complete\n'
            'data: ' + jsonEncode([null, {'path': '/o1.wav', 'url': base + '/gradio_api/file=/o1.wav'}]) + '\n\n',
          );
        }
        if (request.method == 'GET' && url == base + '/gradio_api/call/generate/g2') {
          return sse(
            'event: generating\n'
            'data: ' + jsonEncode([[{'k': 1, 'w': [[long2, 0, 0.25]]}], []]) + '\n\n'
            'event: complete\n'
            'data: ' + jsonEncode([null, {'path': '/o2.wav', 'url': base + '/gradio_api/file=/o2.wav'}]) + '\n\n',
          );
        }
        if (url == base + '/gradio_api/file=/o1.wav') return http.Response.bytes(audio1, 200);
        if (url == base + '/gradio_api/file=/o2.wav') return http.Response.bytes(audio2, 200);
        return http.Response('not found', 404);
      });

      final result = await NeuttsTts.synthesize(text: long1 + ' ' + long2, voice: clone.id, clone: clone, client: client);
      expect(uploads.length, 1, reason: 'the sample is uploaded once per call and reused for every chunk');
      expect(uploads.single, contains('name="files"'));
      expect(uploads.single, contains('filename="clone-abc.m4a"'));
      expect(bodies.length, 2);
      expect(bodies[0][0], long1);
      expect(bodies[1][0], long2);
      for (final body in bodies) {
        expect(body.sublist(1), [
          'Italian',
          'Clone from a recording',
          'La voce',
          {
            'path': '/tmp/gradio/xyz/clone-abc.m4a',
            'meta': {'_type': 'gradio.FileData'},
          },
          'Questo è il mio campione.',
          '',
        ]);
      }
      expect(result.audio.length, 44 + 48000 + 24000);
      expect(result.words.map((w) => w.text).toList(), [long1, long2]);
      expect(result.words[0].endMs, 500);
      expect(result.words[1].startMs, 1000);
      expect(result.words[1].endMs, 1250);
    });

    test('an English clone uploads once to Air, sends the reference body and reuses the upload across calls', () async {
      final dir = tempDir('neutts_clone_air_');
      final sample = File(dir.path + Platform.pathSeparator + 'sample.m4a')..writeAsBytesSync(List<int>.generate(32, (i) => i));
      final clone = NeuttsClone(
        id: 'clone-abc',
        name: 'My narrator',
        languageCode: 'en',
        transcript: 'This is my sample.',
        audioPath: sample.path,
        durationMs: 6000,
      );
      final long1 = 'A' * 290;
      final long2 = 'B' * 20;
      final audio1 = _wav(24000);
      final audio2 = _wav(12000);
      final uploads = <String>[];
      final bodies = <List<dynamic>>[];
      http.Response sse(String body) => http.Response(body, 200, headers: {'content-type': 'text/event-stream'});
      final client = MockClient((request) async {
        final url = request.url.toString();
        if (request.method == 'POST' && url == airBase + '/gradio_api/upload') {
          uploads.add(utf8.decode(request.bodyBytes, allowMalformed: true));
          return http.Response(jsonEncode(['/tmp/gradio/xyz/clone-abc.m4a']), 200);
        }
        if (request.method == 'POST' && url == airBase + '/gradio_api/call/predict') {
          bodies.add((jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>);
          return http.Response(jsonEncode({'event_id': 'p' + bodies.length.toString()}), 200);
        }
        if (request.method == 'GET' && url.startsWith(airBase + '/gradio_api/call/predict/p')) {
          final n = int.parse(url.substring(url.lastIndexOf('/p') + 2));
          final path = '/o$n.wav';
          return sse('event: complete\ndata: ' + jsonEncode([{'path': path, 'url': airBase + '/gradio_api/file=' + path}]) + '\n\n');
        }
        if (request.method == 'GET' && url.startsWith(airBase + '/gradio_api/file=/o')) {
          final n = int.parse(url.substring(url.lastIndexOf('/o') + 2).replaceAll('.wav', ''));
          return http.Response.bytes(n.isOdd ? audio1 : audio2, 200);
        }
        return http.Response('not found', 404);
      });

      final result = await NeuttsTts.synthesize(text: long1 + ' ' + long2, voice: clone.id, clone: clone, engine: 'neutts_air', client: client);
      expect(uploads.length, 1, reason: 'the sample is uploaded once and reused for every chunk');
      expect(uploads.single, contains('name="files"'));
      expect(uploads.single, contains('filename="clone-abc.m4a"'));
      expect(bodies.length, 2);
      expect(bodies[0], [
        'This is my sample.',
        {
          'path': '/tmp/gradio/xyz/clone-abc.m4a',
          'meta': {'_type': 'gradio.FileData'},
        },
        long1,
      ]);
      expect(bodies[1][0], 'This is my sample.');
      expect((bodies[1][1] as Map<String, dynamic>)['path'], '/tmp/gradio/xyz/clone-abc.m4a');
      expect(bodies[1][2], long2);
      expect(result.audio.length, 44 + 48000 + 24000);
      expect(result.words, isEmpty, reason: 'Air returns audio only');

      // A later paragraph (a separate synthesis call) reuses the uploaded
      // sample instead of sending the recording again.
      final next = await NeuttsTts.synthesize(text: 'Another paragraph.', voice: clone.id, clone: clone, engine: 'neutts_air', client: client);
      expect(uploads.length, 1, reason: 'the cached upload is reused across calls');
      expect(bodies.length, 3);
      expect(bodies[2], [
        'This is my sample.',
        {
          'path': '/tmp/gradio/xyz/clone-abc.m4a',
          'meta': {'_type': 'gradio.FileData'},
        },
        'Another paragraph.',
      ]);
      expect(next.audio.length, audio1.length);
      expect(next.words, isEmpty);
    });

    test('a German clone runs on Nano, re-uploads a deleted sample and explains a second failure', () async {
      final dir = tempDir('neutts_clone_stale_');
      final sample = File(dir.path + Platform.pathSeparator + 'p.wav')..writeAsBytesSync(_wav(1000));
      final clone = NeuttsClone(
        id: 'clone-retry',
        name: 'Retry voice',
        languageCode: 'de',
        transcript: 'Hallo zusammen.',
        audioPath: sample.path,
      );
      final clip = _wav(12000);
      http.Response sse(String body) => http.Response(body, 200, headers: {'content-type': 'text/event-stream'});

      MockClient staleClient({required bool recover, required String tag, required List<int> uploads, required List<List<dynamic>> bodies}) {
        return MockClient((request) async {
          final url = request.url.toString();
          if (request.method == 'POST' && url == nanoBase + '/gradio_api/upload') {
            uploads.add(1);
            return http.Response(jsonEncode(['/tmp/gradio/$tag${uploads.length}/clone-retry.wav']), 200);
          }
          if (request.method == 'POST' && url == nanoBase + '/gradio_api/call/infer') {
            final data = (jsonDecode(request.body) as Map<String, dynamic>)['data'] as List<dynamic>;
            bodies.add(data);
            return http.Response(jsonEncode({'event_id': 'e' + bodies.length.toString()}), 200);
          }
          if (request.method == 'GET' && url.startsWith(nanoBase + '/gradio_api/call/infer/e')) {
            final n = int.parse(url.substring(url.lastIndexOf('/e') + 2));
            if (!recover || n == 1) {
              return sse('event: error\ndata: ' + jsonEncode({'error': 'This voice sample has been deleted: upload or record it again.'}) + '\n\n');
            }
            return sse('event: complete\ndata: ' + jsonEncode([{'path': '/o.wav', 'url': nanoBase + '/gradio_api/file=/o.wav'}]) + '\n\n');
          }
          if (url == nanoBase + '/gradio_api/file=/o.wav') return http.Response.bytes(clip, 200);
          return http.Response('not found', 404);
        });
      }

      // First try: the Space forgot the sample, so it is uploaded again once
      // and the retry succeeds with the new server path and the German voice.
      final uploads = <int>[];
      final bodies = <List<dynamic>>[];
      final ok = await NeuttsTts.synthesize(text: 'Hallo zusammen.', voice: clone.id, clone: clone, engine: 'neutts_nano', client: staleClient(recover: true, tag: 'a', uploads: uploads, bodies: bodies));
      expect(ok.audio, clip);
      expect(ok.words, isEmpty);
      expect(uploads.length, 2);
      expect(bodies.length, 2);
      expect(bodies.first, [
        'Hallo zusammen.',
        {
          'path': '/tmp/gradio/a1/clone-retry.wav',
          'meta': {'_type': 'gradio.FileData'},
        },
        'Hallo zusammen.',
        'German',
      ]);
      expect((bodies.last[1] as Map<String, dynamic>)['path'], '/tmp/gradio/a2/clone-retry.wav');
      expect((bodies.last[1] as Map<String, dynamic>)['meta'], {'_type': 'gradio.FileData'});
      expect(bodies.last[2], 'Hallo zusammen.');
      expect(bodies.last[3], 'German');

      // Second try: the cached sample is reported gone; it is uploaded once
      // more, reported gone again, and the reader gets one plain explanation.
      final uploads2 = <int>[];
      final bodies2 = <List<dynamic>>[];
      await expectLater(
        NeuttsTts.synthesize(text: 'Hallo zusammen.', voice: clone.id, clone: clone, engine: 'neutts_nano', client: staleClient(recover: false, tag: 'b', uploads: uploads2, bodies: bodies2)),
        throwsA(isA<GradioTtsException>().having(
          (e) => e.message,
          'message',
          'NeuTTS Nano could not keep the sample for the cloned voice "Retry voice" on its server. Try again in a moment.',
        )),
      );
      expect(uploads2.length, 1, reason: 'the warm cache was tried first, then a fresh upload');
      expect(bodies2.length, 2);
      expect((bodies2.first[1] as Map<String, dynamic>)['path'], '/tmp/gradio/a2/clone-retry.wav');
      expect((bodies2.last[1] as Map<String, dynamic>)['path'], '/tmp/gradio/b1/clone-retry.wav');
    });

    test('a cloned voice whose sample file is missing explains what to do', () async {
      final clone = NeuttsClone(
        id: 'clone-missing',
        name: 'Lost voice',
        languageCode: 'en',
        transcript: 'Hello.',
        audioPath: Directory.systemTemp.path + Platform.pathSeparator + 'lumen_no_such_sample.wav',
      );
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response('should not be called', 500);
      });
      await expectLater(
        NeuttsTts.synthesize(text: 'Hello there.', voice: clone.id, clone: clone, client: client),
        throwsA(isA<GradioTtsException>().having(
          (e) => e.message,
          'message',
          allOf(contains('Lost voice'), contains('missing from this device'), contains('Remove the voice')),
        )),
      );
      expect(calls, 0);
    });

    test('cloned voices are saved with their sample, reloaded and removed', () async {
      SharedPreferences.setMockInitialValues({
        'lumen.v2.engine': 'neutts',
        'lumen.v2.neuttsVoice': 'arthur',
        'lumen.v2.neuttsVoiceName': 'Arthur',
      });
      final docs = tempDir('lumen_clone_docs_');
      final srcDir = tempDir('lumen_clone_src_');
      addTearDown(clearPathProvider);
      mockPathProvider(docs);
      final wav = _wav(24000);
      final source = File(srcDir.path + Platform.pathSeparator + 'narrator.wav')..writeAsBytesSync(wav);

      final app = AppController();
      await app.load();
      expect(app.neuttsClones, isEmpty);
      expect(app.activeNeuttsClone, isNull);
      expect(app.engine, 'neutts');

      final clone = await app.addNeuttsClone(
        name: '  My narrator  ',
        transcript: ' Hello from my own recording. ',
        languageCode: 'en',
        sourcePath: source.path,
        durationMs: 6200,
      );
      expect(clone, isNotNull);
      expect(app.lastCloneError, isNull);
      expect(clone!.id, startsWith(kNeuttsCloneIdPrefix));
      expect(clone.name, 'My narrator');
      expect(clone.transcript, 'Hello from my own recording.');
      // The sample was copied into the app's own folder, not left in temp.
      expect(clone.audioPath, isNot(source.path));
      expect(clone.audioPath, endsWith('.wav'));
      expect(File(clone.audioPath).existsSync(), isTrue);
      expect(File(clone.audioPath).readAsBytesSync(), wav);
      expect(app.neuttsClones.length, 1);
      // The new clone becomes the active NeuTTS voice straight away, on the
      // model that speaks its language: English clones run on Air.
      expect(app.neuttsVoice, clone.id);
      expect(app.neuttsVoiceName, 'My narrator');
      expect(app.engine, 'neutts_air');
      expect(app.activeEngineLabel, 'NeuTTS Air');
      expect(app.activeNeuttsClone?.id, clone.id);
      expect(app.activeVoiceLabel, 'My narrator');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lumen.v2.engine'), 'neutts_air');
      expect(prefs.getString('lumen.v2.neuttsVoice'), clone.id);
      expect(prefs.getString('lumen.v2.neuttsVoiceName'), 'My narrator');
      final rawSaved = prefs.getString('lumen.v2.neuttsClones')!;
      expect(rawSaved, contains('My narrator'));
      expect(rawSaved, contains('Hello from my own recording.'));

      // A fresh controller loads the clone back from prefs and the docs folder.
      final again = AppController();
      await again.load();
      expect(again.neuttsClones.length, 1);
      expect(again.neuttsClones.single.id, clone.id);
      expect(again.neuttsClones.single.name, 'My narrator');
      expect(again.neuttsClones.single.transcript, 'Hello from my own recording.');
      expect(again.neuttsClones.single.audioPath, clone.audioPath);
      expect(again.neuttsClones.single.durationMs, 6200);
      expect(again.engine, 'neutts_air');
      expect(again.neuttsVoice, clone.id);
      expect(again.neuttsVoiceName, 'My narrator');
      expect(again.activeNeuttsClone?.name, 'My narrator');

      // Deleting the only English clone leaves Air with no voices, so the
      // reader falls back to Mini 1 with Arthur.
      await again.removeNeuttsClone(clone.id);
      expect(again.neuttsClones, isEmpty);
      expect(again.engine, 'neutts');
      expect(again.activeEngineLabel, 'NeuTTS Mini 1');
      expect(again.neuttsVoice, 'arthur');
      expect(again.neuttsVoiceName, 'Arthur');
      expect(again.activeNeuttsClone, isNull);
      expect(File(clone.audioPath).existsSync(), isFalse);

      // Reloading after removal keeps Mini 1 and Arthur and drops the old entry.
      final third = AppController();
      await third.load();
      expect(third.neuttsClones, isEmpty);
      expect(third.engine, 'neutts');
      expect(third.neuttsVoice, 'arthur');
      expect(third.neuttsVoiceName, 'Arthur');

      app.dispose();
      again.dispose();
      third.dispose();
    });

    test('clone samples are validated before anything is saved', () async {
      SharedPreferences.setMockInitialValues({});
      final docs = tempDir('lumen_clone_bad_docs_');
      final srcDir = tempDir('lumen_clone_bad_src_');
      addTearDown(clearPathProvider);
      mockPathProvider(docs);
      final wav = File(srcDir.path + Platform.pathSeparator + 'ok.wav')..writeAsBytesSync(_wav(1000));
      final text = File(srcDir.path + Platform.pathSeparator + 'notes.txt')..writeAsStringSync('not audio');
      final empty = File(srcDir.path + Platform.pathSeparator + 'empty.wav')..writeAsBytesSync(const []);

      final app = AppController();
      await app.load();

      Future<void> refused({String name = 'Voice', String transcript = 'Words', String? path, int durationMs = 0, String? expectContains}) async {
        final res = await app.addNeuttsClone(
          name: name,
          transcript: transcript,
          languageCode: 'en',
          sourcePath: path ?? wav.path,
          durationMs: durationMs,
        );
        expect(res, isNull);
        expect(app.lastCloneError, isNotNull);
        if (expectContains != null) expect(app.lastCloneError, contains(expectContains));
      }

      await refused(name: '   ', expectContains: 'Give the cloned voice a name');
      await refused(transcript: ' ', expectContains: 'exactly what is said');
      await refused(path: srcDir.path + Platform.pathSeparator + 'missing.wav', expectContains: 'could not be read');
      await refused(path: text.path, expectContains: 'WAV, MP3 or M4A');
      await refused(path: empty.path, expectContains: 'empty');
      await refused(durationMs: 25000, expectContains: '25 seconds');
      expect(app.neuttsClones, isEmpty);
      expect(app.neuttsVoice, 'arthur');
      expect(app.engine, 'edge');

      // A later good call clears the previous error and opens the model that
      // speaks its language: French runs on Nano.
      final ok = await app.addNeuttsClone(name: 'Voice', transcript: 'Words', languageCode: 'fr', sourcePath: wav.path, durationMs: 0);
      expect(ok, isNotNull);
      expect(app.lastCloneError, isNull);
      expect(ok!.languageName, 'French');
      expect(app.engine, 'neutts_nano');
      expect(app.neuttsVoice, ok.id);
      expect(app.activeEngineLabel, 'NeuTTS Nano');
      // Unknown language codes fall back to English, which runs on Air.
      final fallback = await app.addNeuttsClone(name: 'Other', transcript: 'More', languageCode: 'xx', sourcePath: wav.path);
      expect(fallback!.languageCode, 'en');
      expect(app.engine, 'neutts_air');
      expect(app.neuttsVoice, fallback.id);
      expect(app.neuttsClones.length, 2);
      app.dispose();
    });

    test('a stored clone whose sample is gone is dropped on reload', () async {
      SharedPreferences.setMockInitialValues({});
      final docs = tempDir('lumen_clone_gone_docs_');
      final srcDir = tempDir('lumen_clone_gone_src_');
      addTearDown(clearPathProvider);
      mockPathProvider(docs);
      final wav = File(srcDir.path + Platform.pathSeparator + 'gone.wav')..writeAsBytesSync(_wav(1000));

      final app = AppController();
      await app.load();
      final clone = await app.addNeuttsClone(name: 'Gone', transcript: 'Bye', languageCode: 'en', sourcePath: wav.path, durationMs: 3000);
      expect(clone, isNotNull);
      expect(app.engine, 'neutts_air');
      File(clone!.audioPath).deleteSync();

      final again = AppController();
      await again.load();
      expect(again.neuttsClones, isEmpty);
      // The missing clone was selected on Air; with no English clone left,
      // Mini 1 takes over with Arthur instead of an empty Air voice.
      expect(again.engine, 'neutts');
      expect(again.neuttsVoice, 'arthur');
      expect(again.neuttsVoiceName, 'Arthur');
      expect(again.activeNeuttsClone, isNull);
      app.dispose();
      again.dispose();
    });

    testWidgets('voice picker lists cloned voices first, opens the clone sheet and deletes a clone', (tester) async {
      // A tall phone-sized window leaves room for the voice list and the sheet.
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'lumen.v2.engine': 'neutts',
        'lumen.v2.neuttsVoice': 'arthur',
        'lumen.v2.neuttsVoiceName': 'Arthur',
      });
      final docs = tempDir('lumen_clone_ui_docs_');
      final srcDir = tempDir('lumen_clone_ui_src_');
      addTearDown(clearPathProvider);
      mockPathProvider(docs);
      final source = File(srcDir.path + Platform.pathSeparator + 'me.wav')..writeAsBytesSync(_wav(24000));

      final app = AppController();
      await app.load();
      // Saving the clone copies a real file, so it runs outside fake async.
      final clone = await tester.runAsync(() => app.addNeuttsClone(name: 'My narrator', transcript: 'This is my voice.', languageCode: 'en', sourcePath: source.path, durationMs: 6000));
      expect(clone, isNotNull);
      final playback = PlaybackController(enableAudio: false);

      await tester.pumpWidget(MaterialApp(
        theme: buildLumenTheme(Brightness.dark, pureBlack: true),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showVoicePicker(context, app, playback),
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();

      // The English clone opens on NeuTTS Air, the fast clone-only model: the
      // picker explains that, lists the clone with its Cloned tag and delete
      // button, and offers no unrelated built-in voices.
      expect(app.engine, 'neutts_air');
      expect(find.textContaining('fast English voice-cloning model'), findsOneWidget);
      expect(find.textContaining('has no built-in voices'), findsOneWidget);
      expect(find.text('Clone a voice'), findsOneWidget);
      expect(find.text('My narrator'), findsOneWidget);
      expect(find.text('Cloned'), findsOneWidget);
      expect(find.byTooltip('Delete cloned voice'), findsOneWidget);
      expect(find.text('Arthur'), findsNothing);

      // The clone sheet opens with the rights note and the empty-sample guard.
      await tester.tap(find.text('Clone a voice'));
      await tester.pumpAndSettle();
      expect(find.text('Clone a voice for NeuTTS'), findsOneWidget);
      expect(find.textContaining('Only clone a voice you have the right to use.'), findsOneWidget);
      expect(find.textContaining('Recordings are saved as lossless 24 kHz WAV'), findsOneWidget);
      expect(find.text('Record sample'), findsOneWidget);
      expect(find.text('Import audio'), findsOneWidget);
      expect(find.text('English'), findsWidgets);
      await tester.ensureVisible(find.text('Save voice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save voice'));
      await tester.pumpAndSettle();
      expect(find.text('Record or import a voice sample first.'), findsOneWidget);
      expect(app.neuttsClones.length, 1);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(find.text('Clone a voice for NeuTTS'), findsNothing);

      // Deleting asks first, then removes the clone. With no English clone
      // left, Air falls back to Mini 1 with Arthur and its built-in voices.
      await tester.tap(find.byTooltip('Delete cloned voice'));
      await tester.pumpAndSettle();
      expect(find.text('Delete cloned voice?'), findsOneWidget);
      expect(find.textContaining('My narrator'), findsWidgets);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(app.neuttsClones, isEmpty);
      expect(app.engine, 'neutts');
      expect(app.neuttsVoice, 'arthur');
      expect(app.neuttsVoiceName, 'Arthur');
      expect(find.text('My narrator'), findsNothing);
      expect(find.byTooltip('Delete cloned voice'), findsNothing);
      expect(find.text('Cloned'), findsNothing);
      expect(find.textContaining('Arthur and Nora are the built-in English voices'), findsOneWidget);
      expect(find.textContaining('Italian, Japanese, Korean, Portuguese and Chinese clones stay on Mini 1'), findsOneWidget);
      expect(find.text('Arthur'), findsOneWidget);

      // The Mini 1 language filters still narrow the 20 built-in voices.
      await tester.tap(find.text('German'));
      await tester.pumpAndSettle();
      expect(find.text('Jonas'), findsOneWidget);
      expect(find.text('Arthur'), findsNothing);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('Arthur'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      playback.dispose();
      app.dispose();
    });
  });

}
