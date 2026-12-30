import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'gradio_tts.dart';
import 'neutts_clones.dart';
import 'wav_join.dart';
import 'word_timing.dart';

/// Audio and word timings returned by NeuTTS Mini 1.
class NeuttsResult {
  final Uint8List audio;
  final List<WordTiming> words;
  const NeuttsResult(this.audio, [this.words = const []]);
}

/// Keyless NeuTTS Mini 1 synthesis through the public Hugging Face CPU Space
/// "neuphonic/neutts-mini-1". The Space streams audio together with the start
/// and end time of every word, so the reader gets measured word highlighting.
/// Playback speed is scaled by the player, so requests always run at 1.0.
///
/// Besides the 20 built-in voices, the Space can speak with a voice cloned
/// from a short recording. [NeuttsClone] holds the sample and its exact
/// transcript on the device; [synthesize] uploads the sample to the Space
/// before each run and sends the "Clone from a recording" request body.
class NeuttsTts {
  static const baseUrl = 'https://neuphonic-neutts-mini-1.hf.space';
  static const apiName = 'generate';
  static const model = 'neutts-mini-1';
  static const label = 'NeuTTS Mini 1';
  static const builtInSource = 'Built-in voice';
  static const cloneSource = 'Clone from a recording';

  /// The language labels the Space accepts, in its own wording.
  static const List<String> languageNames = [
    'English',
    'French',
    'German',
    'Spanish',
    'Portuguese',
    'Italian',
    'Chinese',
    'Japanese',
    'Korean',
  ];

  static VoiceOption _v(
    String id,
    String name,
    String languageCode,
    String languageName,
    int maxChars,
  ) =>
      VoiceOption(
        id: id,
        name: name,
        locale: languageCode,
        description: 'NeuTTS Mini 1 built-in $languageName voice. Small open model on the free CPU Space with real word-by-word highlighting.',
        tags: ['NeuTTS Mini 1', languageName, 'CPU'],
        engine: 'neutts',
      );

  // All 20 built-in voices offered by the Space, grouped by language. Only
  // Arthur and Nora are English: the Space has no other built-in English
  // voices, so more English voices come from the clone feature below.
  static final List<VoiceOption> voices = [
    _v('arthur', 'Arthur', 'en', 'English', 300),
    _v('nora', 'Nora', 'en', 'English', 300),
    _v('jonas', 'Jonas', 'de', 'German', 300),
    _v('lena', 'Lena', 'de', 'German', 300),
    _v('javier', 'Javier', 'es', 'Spanish', 300),
    _v('valeria', 'Valeria', 'es', 'Spanish', 300),
    _v('camille', 'Camille', 'fr', 'French', 300),
    _v('louis', 'Louis', 'fr', 'French', 300),
    _v('elise', 'Elise', 'fr', 'French', 300),
    _v('giulia', 'Giulia', 'it', 'Italian', 300),
    _v('luca', 'Luca', 'it', 'Italian', 300),
    _v('haruka', 'Haruka', 'ja', 'Japanese', 150),
    _v('ren', 'Ren', 'ja', 'Japanese', 150),
    _v('minji', 'Minji', 'ko', 'Korean', 200),
    _v('junho', 'Junho', 'ko', 'Korean', 200),
    _v('rafael', 'Rafael', 'pt', 'Portuguese', 300),
    _v('sofia', 'Sofia', 'pt', 'Portuguese', 300),
    _v('wei', 'Wei', 'zh', 'Chinese', 120),
    _v('lin', 'Lin', 'zh', 'Chinese', 120),
    _v('jun', 'Jun', 'zh', 'Chinese', 120),
  ];

  static bool isKnownVoice(String id) => voices.any((v) => v.id == id);

  static VoiceOption voiceById(String id) {
    for (final v in voices) {
      if (v.id == id) return v;
    }
    return voices.first;
  }

  static String languageNameFor(VoiceOption v) {
    for (final tag in v.tags) {
      if (languageNames.contains(tag)) return tag;
    }
    return 'English';
  }

  /// Request body for /generate: text, language, built-in voice source, voice
  /// name, no cloned reference audio or transcript, and an empty seed.
  static List<dynamic> payload(String text, VoiceOption v) => [
        text,
        languageNameFor(v),
        builtInSource,
        v.name,
        null,
        null,
        '',
      ];

  /// Request body for /generate with a cloned voice: text, language, the
  /// "Clone from a recording" source, the voice name, the sample as Gradio
  /// FileData pointing at the server path from [GradioSpace.uploadFile], the
  /// exact transcript of the sample, and an empty seed.
  static List<dynamic> clonePayload(
    String text, {
    required String languageName,
    required String voiceName,
    required String serverPath,
    required String transcript,
  }) =>
      [
        text,
        languageName,
        cloneSource,
        voiceName,
        <String, dynamic>{
          'path': serverPath,
          'meta': <String, dynamic>{'_type': 'gradio.FileData'},
        },
        transcript,
        '',
      ];

  /// Parses one streamed feed update. The feed is cumulative, so items are
  /// de-duplicated by `k`; each new item carries the word timings for the
  /// audio it added. Returns the words in order when [decoded] held a feed.
  static List<WordTiming> wordsFromFeed(dynamic decoded, Map<int, List<WordTiming>> seen) {
    if (decoded is! List || decoded.isEmpty) return const [];
    final feed = decoded.first;
    if (feed is! List) return const [];
    for (final rawItem in feed) {
      if (rawItem is! Map) continue;
      final rawKey = rawItem['k'];
      if (rawKey is! num) continue;
      final key = rawKey.toInt();
      if (seen.containsKey(key)) continue;
      final out = <WordTiming>[];
      final rawWords = rawItem['w'];
      if (rawWords is List) {
        for (final rawWord in rawWords) {
          if (rawWord is! List || rawWord.length < 3) continue;
          final text = rawWord[0]?.toString().trim() ?? '';
          final startSec = rawWord[1];
          final endSec = rawWord[2];
          if (text.isEmpty || startSec is! num || endSec is! num) continue;
          final startMs = (startSec.toDouble() * 1000).round();
          var endMs = (endSec.toDouble() * 1000).round();
          if (startMs < 0) continue;
          if (endMs < startMs) endMs = startMs;
          out.add(WordTiming(startMs: startMs, endMs: endMs, text: text));
        }
      }
      seen[key] = out;
    }
    return _orderedWords(seen);
  }

  static List<WordTiming> _orderedWords(Map<int, List<WordTiming>> seen) {
    final keys = seen.keys.toList()..sort();
    return [for (final k in keys) ...seen[k]!];
  }

  static Future<NeuttsResult> synthesize({
    required String text,
    required String voice,
    NeuttsClone? clone,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    if (clone == null) {
      final info = voiceById(voice);
      final chunks = splitForTts(text, _charCapFor(info.locale));
      if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
      return _synthesizeChunks(
        chunks,
        [for (final chunk in chunks) payload(chunk, info)],
        client: client,
        timeout: timeout,
      );
    }

    final chunks = splitForTts(text, _charCapFor(clone.languageCode));
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');

    // Cloned voice: upload the stored sample once per call, then reuse the
    // server path for every chunk. The Space drops uploads after about an
    // hour; when it reports the sample gone, upload it again and retry once
    // so a clone keeps working for as long as its entry is kept on device.
    String? serverPath;
    for (var attempt = 0; ; attempt++) {
      try {
        serverPath ??= await _uploadSample(clone, client: client);
        final path = serverPath;
        return await _synthesizeChunks(
          chunks,
          [
            for (final chunk in chunks)
              clonePayload(
                chunk,
                languageName: clone.languageName,
                voiceName: clone.name,
                serverPath: path,
                transcript: clone.transcript,
              ),
          ],
          client: client,
          timeout: timeout,
        );
      } on GradioTtsException catch (e) {
        final gone = _sampleGone(e.message);
        if (gone && attempt == 0) {
          serverPath = null;
          continue;
        }
        if (gone) {
          throw GradioTtsException(
            'NeuTTS Mini 1 could not keep the sample for the cloned voice "${clone.name}" on its server. Try again in a moment.',
          );
        }
        rethrow;
      }
    }
  }

  static Future<String> _uploadSample(NeuttsClone clone, {http.Client? client}) async {
    final file = File(clone.audioPath);
    if (!file.existsSync()) {
      throw GradioTtsException(
        'The sample for the cloned voice "${clone.name}" is missing from this device. Remove the voice and add it again in the voice picker.',
      );
    }
    final size = file.lengthSync();
    if (size <= 0) {
      throw GradioTtsException(
        'The sample for the cloned voice "${clone.name}" is empty. Remove the voice and record or import it again.',
      );
    }
    if (size > kNeuttsSampleMaxBytes) {
      throw GradioTtsException(
        'The sample for the cloned voice "${clone.name}" is larger than 20 MB. Use a shorter recording (5 to 8 seconds works best).',
      );
    }
    final bytes = await file.readAsBytes();
    return GradioSpace.uploadFile(
      baseUrl: baseUrl,
      bytes: bytes,
      filename: '${clone.id}.${clone.extension}',
      label: label,
      client: client,
    );
  }

  /// True when the Space says the uploaded sample is no longer on its server
  /// (uploads are deleted after about an hour), so the sample must be sent
  /// again before the clone can be used.
  static bool _sampleGone(String message) {
    final low = message.toLowerCase();
    return low.contains('voice sample has been deleted') ||
        low.contains('upload or record a voice sample first') ||
        low.contains('upload or record it again');
  }

  static Future<NeuttsResult> _synthesizeChunks(
    List<String> chunks,
    List<List<dynamic>> payloads, {
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final clips = <Uint8List>[];
    final words = <WordTiming>[];
    var offsetMs = 0;
    for (var i = 0; i < chunks.length; i++) {
      // Each request streams its own cumulative feed, so the feed is tracked
      // per chunk and item keys only have to be unique within that request.
      final seen = <int, List<WordTiming>>{};
      final res = await GradioSpace.run(
        baseUrl: baseUrl,
        apiName: apiName,
        data: payloads[i],
        label: label,
        timeout: timeout,
        client: client,
        onEvent: (event, decoded) {
          if (event == 'generating') wordsFromFeed(decoded, seen);
        },
      );
      final clipWords = _orderedWords(seen);
      for (final w in clipWords) {
        words.add(WordTiming(startMs: offsetMs + w.startMs, endMs: offsetMs + w.endMs, text: w.text));
      }
      clips.add(res.bytes);
      var clipMs = wavDurationMs(res.bytes);
      if (clipMs <= 0 && clipWords.isNotEmpty) clipMs = clipWords.last.endMs;
      offsetMs += clipMs;
    }
    if (clips.length == 1) return NeuttsResult(clips.first, words);
    final joined = joinWav(clips);
    if (joined == null) {
      throw const GradioTtsException('NeuTTS Mini 1 returned audio in an unexpected format for a long passage.');
    }
    return NeuttsResult(joined, words);
  }

  static int _charCapFor(String code) {
    switch (code) {
      case 'zh':
        return 120;
      case 'ja':
        return 150;
      case 'ko':
        return 200;
      default:
        return 300;
    }
  }
}
