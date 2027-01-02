import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'gradio_tts.dart';
import 'neutts_clones.dart';
import 'wav_join.dart';
import 'word_timing.dart';

/// Audio and word timings returned by a NeuTTS model.
class NeuttsResult {
  final Uint8List audio;
  final List<WordTiming> words;
  const NeuttsResult(this.audio, [this.words = const []]);
}

/// One free NeuTTS model hosted on a public Hugging Face Space.
class NeuttsModel {
  /// Engine id stored in preferences (`neutts`, `neutts_nano`, `neutts_2e`).
  final String id;
  final String label;
  final String baseUrl;
  final String apiName;

  /// Short badge shown in the voice picker.
  final String badge;

  /// True for the ZeroGPU Spaces (Air, Nano, 2E): these accept an optional
  /// Hugging Face token for the user's own GPU quota.
  final bool gpu;

  /// Language codes this model speaks.
  final List<String> languages;

  const NeuttsModel({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.apiName,
    required this.badge,
    required this.gpu,
    required this.languages,
  });

  bool supportsLanguage(String code) => languages.contains(code);
}

/// The free NeuTTS family wired into Athena.
///
/// * Mini 1 runs on the Space's CPU: 20 built-in voices in 9 languages, real
///   word-by-word highlighting, and cloned voices for languages Air and Nano
///   do not cover.
/// * Nano is a multilingual ZeroGPU model: 4 built-in reference voices
///   (English, Spanish, German, French) and voice cloning in those languages.
/// * Air is the English ZeroGPU cloning model. English clones are routed here
///   because it is fast and stays close to the original voice.
/// * 2E is an expressive English ZeroGPU model: 4 speakers x 7 emotions.
abstract final class NeuttsModels {
  static const mini = NeuttsModel(
    id: 'neutts',
    label: 'NeuTTS Mini 1',
    baseUrl: 'https://neuphonic-neutts-mini-1.hf.space',
    apiName: 'generate',
    badge: 'Free · CPU',
    gpu: false,
    languages: ['en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt', 'zh'],
  );

  static const nano = NeuttsModel(
    id: 'neutts_nano',
    label: 'NeuTTS Nano',
    baseUrl: 'https://neuphonic-neutts-nano-multilingual-collection.hf.space',
    apiName: 'infer',
    badge: 'Free · GPU',
    gpu: true,
    languages: ['en', 'es', 'de', 'fr'],
  );

  static const air = NeuttsModel(
    id: 'neutts_air',
    label: 'NeuTTS Air',
    baseUrl: 'https://neuphonic-neutts-air.hf.space',
    apiName: 'predict',
    badge: 'Free · GPU',
    gpu: true,
    languages: ['en'],
  );

  static const twoE = NeuttsModel(
    id: 'neutts_2e',
    label: 'NeuTTS 2E',
    baseUrl: 'https://neuphonic-neutts-2e.hf.space',
    apiName: 'infer',
    badge: 'Free · GPU',
    gpu: true,
    languages: ['en'],
  );

  static const all = [mini, nano, air, twoE];

  static NeuttsModel byId(String id) {
    for (final model in all) {
      if (model.id == id) return model;
    }
    return mini;
  }

  /// The fastest, most faithful backend for a cloned voice in [languageCode]:
  /// English clones use Air, Spanish/German/French use Nano, everything else
  /// stays on Mini 1.
  static NeuttsModel bestForClone(String languageCode) {
    if (languageCode == 'en') return air;
    if (languageCode == 'es' || languageCode == 'de' || languageCode == 'fr') return nano;
    return mini;
  }
}

/// A built-in reference voice on the Nano Space.
class NeuttsNanoVoice {
  final String id;
  final String name;
  final String locale;
  final String languageName;
  final String refText;
  final String refAudioPath;

  const NeuttsNanoVoice({
    required this.id,
    required this.name,
    required this.locale,
    required this.languageName,
    required this.refText,
    required this.refAudioPath,
  });

  String get fileName {
    final cut = refAudioPath.lastIndexOf('/');
    return cut < 0 ? refAudioPath : refAudioPath.substring(cut + 1);
  }
}

class _NanoReference {
  final String refText;
  final Map<String, dynamic> audio;
  const _NanoReference(this.refText, this.audio);
}

class _CachedUpload {
  final String path;
  final DateTime expiresAt;
  const _CachedUpload(this.path, this.expiresAt);
  bool get expired => DateTime.now().isAfter(expiresAt);
}

/// Synthesis through the free NeuTTS Spaces:
///
/// * `neutts` - NeuTTS Mini 1 (CPU, 20 built-in voices, word timings).
/// * `neutts_nano` - NeuTTS Nano Multilingual (GPU, 4 built-in voices and
///   cloning in English, Spanish, German and French).
/// * `neutts_2e` - NeuTTS 2E (GPU, 4 speakers x 7 emotions, English).
/// * `neutts_air` - NeuTTS Air (GPU, English voice cloning).
///
/// Cloned voices are routed automatically to the best backend for their
/// language. An uploaded sample is cached per clone and Space for just under
/// the hour the Spaces keep uploads, so a clone is uploaded once and then
/// reused across chunks, paragraphs and prefetching instead of being sent
/// again for every request. If the Space forgets the sample it is uploaded
/// once more and the request is retried.
class NeuttsTts {
  static const baseUrl = 'https://neuphonic-neutts-mini-1.hf.space';
  static const apiName = 'generate';
  static const model = 'neutts-mini-1';
  static const label = 'NeuTTS Mini 1';
  static const builtInSource = 'Built-in voice';
  static const cloneSource = 'Clone from a recording';

  /// How long an uploaded sample is reused before uploading it again. Spaces
  /// delete uploads after about an hour (Mini 1 keeps them up to 3600 s).
  static const Duration uploadTtl = Duration(minutes: 55);

  /// The language labels Mini 1 accepts, in its own wording.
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

  // All 20 built-in voices offered by Mini 1, grouped by language. Only
  // Arthur and Nora are English: the Space has no other built-in English
  // voices, so more English voices come from Nano, 2E and voice cloning.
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

  /// The four reference voices bundled with NeuTTS Nano.
  static const List<NeuttsNanoVoice> nanoReferences = [
    NeuttsNanoVoice(
      id: 'nano-jo',
      name: 'Jo',
      locale: 'en',
      languageName: 'English',
      refText:
          "So I just tried Neuphonic and I'm genuinely impressed. It's super responsive, it sounds clean, supports voice cloning, and the agent feature is fun to play with too. Highly recommend it for podcasts, conversations, or even just messing around with voiceovers.",
      refAudioPath: '/tmp/gradio/d2981d5c788406bf2861e1cf4ad604ca276fe3e51099902f245f386688aa910a/jo.wav',
    ),
    NeuttsNanoVoice(
      id: 'nano-mateo',
      name: 'Mateo',
      locale: 'es',
      languageName: 'Spanish',
      refText: 'Además su eficiencia depende del clima. En días nublados o durante la noche producen menos energía.',
      refAudioPath: '/tmp/gradio/2d6585d9f5f56bb9a424089fd79e419d79bdf03971374b4694db48e2fe2a0326/mateo.wav',
    ),
    NeuttsNanoVoice(
      id: 'nano-greta',
      name: 'Greta',
      locale: 'de',
      languageName: 'German',
      refText: 'Es wurde eine Untersuchung zur Aufklärung des Unfalls eingeleitet.',
      refAudioPath: '/tmp/gradio/97504c087535f53f4a6ff91f347303cb568d628d6865d3a7c9e2eda255f073e2/greta.wav',
    ),
    NeuttsNanoVoice(
      id: 'nano-juliette',
      name: 'Juliette',
      locale: 'fr',
      languageName: 'French',
      refText:
          "Dans les zones rurales où de nombreuses communautés n'ont pas accès à l'électricité, l'énergie solaire peut faire une énorme différence.",
      refAudioPath: '/tmp/gradio/a401ba3d301f18a1260690eb5dfc404191ac70023246d2ef98fcab12f082575e/juliette.wav',
    ),
  ];

  static final List<VoiceOption> nanoVoices = [
    for (final v in nanoReferences)
      VoiceOption(
        id: v.id,
        name: v.name,
        locale: v.locale,
        description: 'NeuTTS Nano built-in ${v.languageName} voice. Higher-fidelity multilingual model on a free community GPU.',
        tags: ['NeuTTS Nano', v.languageName, 'GPU'],
        engine: 'neutts_nano',
      ),
  ];

  static const List<String> twoESpeakers = ['emily', 'paul', 'sophie', 'steven'];
  static const List<String> twoEEmotions = ['neutral', 'angry', 'sad', 'happy', 'surprised', 'disgusted', 'fearful'];

  static String _cap(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  /// NeuTTS 2E: every speaker with every emotion as a ready-to-pick voice.
  static final List<VoiceOption> twoEVoices = [
    for (final speaker in twoESpeakers)
      for (final emotion in twoEEmotions)
        VoiceOption(
          id: '2e-$speaker-$emotion',
          name: '${_cap(speaker)} · ${_cap(emotion)}',
          locale: 'en',
          description: 'NeuTTS 2E expressive English voice: ${_cap(speaker)} speaking ${_cap(emotion).toLowerCase()} on a free community GPU.',
          tags: ['NeuTTS 2E', 'English', 'GPU', _cap(speaker), _cap(emotion)],
          engine: 'neutts_2e',
        ),
  ];

  static List<VoiceOption> builtInVoicesFor(String engine) {
    switch (engine) {
      case 'neutts_nano':
        return nanoVoices;
      case 'neutts_2e':
        return twoEVoices;
      case 'neutts_air':
        return const [];
      default:
        return voices;
    }
  }

  static bool isKnownVoice(String id) =>
      voices.any((v) => v.id == id) || nanoVoices.any((v) => v.id == id) || twoEVoices.any((v) => v.id == id);

  /// Mini 1 lookup kept for compatibility; falls back to Arthur.
  static VoiceOption voiceById(String id) {
    for (final v in voices) {
      if (v.id == id) return v;
    }
    return voices.first;
  }

  static VoiceOption nanoVoiceById(String id) {
    for (final v in nanoVoices) {
      if (v.id == id) return v;
    }
    return nanoVoices.first;
  }

  static VoiceOption twoEVoiceById(String id) {
    for (final v in twoEVoices) {
      if (v.id == id) return v;
    }
    return twoEVoices.first;
  }

  static NeuttsNanoVoice nanoReferenceById(String voiceId) {
    for (final v in nanoReferences) {
      if (v.id == voiceId) return v;
    }
    return nanoReferences.first;
  }

  static String languageNameFor(VoiceOption v) {
    for (final tag in v.tags) {
      if (languageNames.contains(tag)) return tag;
    }
    return 'English';
  }

  /// Request body for Mini 1 `/generate`: text, language, built-in voice
  /// source, voice name, no cloned reference audio or transcript, empty seed.
  static List<dynamic> payload(String text, VoiceOption v) => [
        text,
        languageNameFor(v),
        builtInSource,
        v.name,
        null,
        null,
        '',
      ];

  /// Request body for Mini 1 `/generate` with a cloned voice: text, language,
  /// the "Clone from a recording" source, the voice name, the sample as
  /// Gradio FileData pointing at the server path from [GradioSpace.uploadFile],
  /// the exact transcript of the sample, and an empty seed.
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

  /// Request body for Air `/predict`: reference transcript, reference audio
  /// FileData and the text to speak.
  static List<dynamic> airPayload(
    String text, {
    required String refText,
    required String serverPath,
  }) =>
      [
        refText,
        <String, dynamic>{
          'path': serverPath,
          'meta': <String, dynamic>{'_type': 'gradio.FileData'},
        },
        text,
      ];

  /// Request body for Nano `/infer`: reference transcript, reference audio
  /// (FileData or the Space's own default file), text to speak, language.
  static List<dynamic> nanoPayload(
    String text, {
    required String refText,
    required dynamic refAudio,
    required String languageName,
  }) =>
      [refText, refAudio, text, languageName];

  /// Request body for 2E `/infer`: text, speaker, emotion, temperature, top_k.
  static List<dynamic> twoEPayload(
    String text, {
    required String speaker,
    required String emotion,
  }) =>
      [text, speaker, emotion, 1.0, 50];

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
    String engine = 'neutts',
    String? token,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final tok = (token != null && token.trim().isNotEmpty) ? token.trim() : null;
    if (clone == null) {
      switch (engine) {
        case 'neutts_air':
          throw const GradioTtsException('NeuTTS Air only speaks cloned voices. Add one with Clone a voice in the voice picker, or choose another voice.');
        case 'neutts_nano':
          return _synthesizeNanoBuiltIn(text, voice, token: tok, client: client, timeout: timeout);
        case 'neutts_2e':
          return _synthesizeTwoE(text, voice, token: tok, client: client, timeout: timeout);
        default:
          final info = voiceById(voice);
          final chunks = splitForTts(text, _charCapFor(info.locale));
          if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
          return _synthesizeMiniChunks(
            chunks,
            [for (final chunk in chunks) payload(chunk, info)],
            client: client,
            timeout: timeout,
          );
      }
    }
    return _synthesizeClone(text, clone, token: tok, client: client, timeout: timeout);
  }

  // ------------------------------------------------------------- Mini 1

  static Future<NeuttsResult> _synthesizeMiniChunks(
    List<String> chunks,
    List<List<dynamic>> payloads, {
    bool freeGpu = false,
    String? token,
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
        baseUrl: NeuttsModels.mini.baseUrl,
        apiName: NeuttsModels.mini.apiName,
        data: payloads[i],
        label: NeuttsModels.mini.label,
        freeGpu: freeGpu,
        token: token,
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

  // --------------------------------------------------------------- Nano

  static Map<String, _NanoReference> _bundledNanoDefaults() => {
        for (final v in nanoReferences)
          v.locale: _NanoReference(
            v.refText,
            <String, dynamic>{
              'path': v.refAudioPath,
              'meta': <String, dynamic>{'_type': 'gradio.FileData'},
            },
          ),
      };

  static final Map<String, _NanoReference> _nanoDefaults = _bundledNanoDefaults();

  /// Restores the bundled Nano reference samples; used by tests.
  static void debugResetNanoDefaults() {
    _nanoDefaults
      ..clear()
      ..addAll(_bundledNanoDefaults());
  }

  static Future<_NanoReference> _nanoReference(
    NeuttsNanoVoice info, {
    String? token,
    http.Client? client,
  }) async {
    final cached = _nanoDefaults[info.locale];
    if (cached != null) return cached;
    // Ask the Space for its current default reference; the bundled sample
    // paths change whenever the Space is rebuilt.
    final res = await GradioSpace.call(
      baseUrl: NeuttsModels.nano.baseUrl,
      apiName: 'update_defaults',
      data: [info.languageName],
      label: NeuttsModels.nano.label,
      token: token,
      client: client,
    );
    final data = res.data;
    if (data.length < 2 || data[0] is! String || data[1] is! Map) {
      throw const GradioTtsException('NeuTTS Nano returned an unexpected reference voice. Try again in a moment.');
    }
    final ref = _NanoReference(
      (data[0] as String).trim(),
      Map<String, dynamic>.from(data[1] as Map),
    );
    _nanoDefaults[info.locale] = ref;
    return ref;
  }

  static Future<NeuttsResult> _synthesizeNanoBuiltIn(
    String text,
    String voice, {
    String? token,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final info = nanoReferenceById(voice);
    final chunks = splitForTts(text, _charCapFor(info.locale));
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
    for (var attempt = 0; ; attempt++) {
      try {
        final ref = await _nanoReference(info, token: token, client: client);
        final payloads = [
          for (final chunk in chunks)
            nanoPayload(chunk, refText: ref.refText, refAudio: ref.audio, languageName: info.languageName),
        ];
        return await _synthesizePlainChunks(
          model: NeuttsModels.nano,
          chunks: chunks,
          payloads: payloads,
          token: token,
          client: client,
          timeout: timeout,
        );
      } on GradioTtsException catch (e) {
        // The bundled default sample may have moved to a new server path.
        if (attempt == 0 && _isMissingSampleError(e.message)) {
          _nanoDefaults.remove(info.locale);
          continue;
        }
        rethrow;
      }
    }
  }

  // ---------------------------------------------------------------- 2E

  static Future<NeuttsResult> _synthesizeTwoE(
    String text,
    String voice, {
    String? token,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final info = twoEVoiceById(voice);
    final parts = info.id.split('-');
    final speaker = parts.length >= 3 ? parts[1] : 'emily';
    final emotion = parts.length >= 3 ? parts[2] : 'neutral';
    final chunks = splitForTts(text, 300);
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
    final payloads = [
      for (final chunk in chunks) twoEPayload(chunk, speaker: speaker, emotion: emotion),
    ];
    return _synthesizePlainChunks(
      model: NeuttsModels.twoE,
      chunks: chunks,
      payloads: payloads,
      token: token,
      client: client,
      timeout: timeout,
    );
  }

  // ---------------------------------------------------------------- Air/Nano/2E

  static Future<NeuttsResult> _synthesizePlainChunks({
    required NeuttsModel model,
    required List<String> chunks,
    required List<List<dynamic>> payloads,
    String? token,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final clips = <Uint8List>[];
    for (var i = 0; i < chunks.length; i++) {
      final res = await GradioSpace.run(
        baseUrl: model.baseUrl,
        apiName: model.apiName,
        data: payloads[i],
        label: model.label,
        freeGpu: model.gpu,
        token: token,
        timeout: timeout,
        client: client,
      );
      clips.add(res.bytes);
    }
    if (clips.length == 1) return NeuttsResult(clips.first);
    final joined = joinWav(clips);
    if (joined == null) {
      throw GradioTtsException('${model.label} returned audio in an unexpected format for a long passage.');
    }
    return NeuttsResult(joined);
  }

  // -------------------------------------------------------- cloned voices

  static final Map<String, _CachedUpload> _uploadCache = {};

  /// Clears cached server paths; used by tests.
  static void debugClearUploadCache() => _uploadCache.clear();

  static String _uploadKey(NeuttsModel model, NeuttsClone clone) {
    final file = File(clone.audioPath);
    final size = file.existsSync() ? file.lengthSync() : -1;
    final mtime = file.existsSync() ? file.lastModifiedSync().millisecondsSinceEpoch : 0;
    return '${model.baseUrl}|${clone.id}|${clone.audioPath}|$size|$mtime';
  }

  static Future<NeuttsResult> _synthesizeClone(
    String text,
    NeuttsClone clone, {
    String? token,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final model = NeuttsModels.bestForClone(clone.languageCode);
    final chunks = splitForTts(text, _charCapFor(clone.languageCode));
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
    for (var attempt = 0; ; attempt++) {
      final key = _uploadKey(model, clone);
      try {
        final path = await _cachedUpload(model, clone, key, token: token, client: client);
        if (model.id == NeuttsModels.mini.id) {
          return await _synthesizeMiniChunks(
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
            token: token,
            client: client,
            timeout: timeout,
          );
        }
        final payloads = <List<dynamic>>[];
        for (final chunk in chunks) {
          if (model.id == NeuttsModels.air.id) {
            payloads.add(airPayload(chunk, refText: clone.transcript, serverPath: path));
          } else {
            payloads.add(nanoPayload(
              chunk,
              refText: clone.transcript,
              refAudio: <String, dynamic>{
                'path': path,
                'meta': <String, dynamic>{'_type': 'gradio.FileData'},
              },
              languageName: clone.languageName,
            ));
          }
        }
        return await _synthesizePlainChunks(
          model: model,
          chunks: chunks,
          payloads: payloads,
          token: token,
          client: client,
          timeout: timeout,
        );
      } on GradioTtsException catch (e) {
        final gone = _sampleGone(e.message);
        if (gone) {
          _uploadCache.remove(key);
          if (attempt == 0) continue;
          throw GradioTtsException(
            '${model.label} could not keep the sample for the cloned voice "${clone.name}" on its server. Try again in a moment.',
          );
        }
        rethrow;
      }
    }
  }

  static Future<String> _cachedUpload(
    NeuttsModel model,
    NeuttsClone clone,
    String key, {
    String? token,
    http.Client? client,
  }) async {
    final cached = _uploadCache[key];
    if (cached != null && !cached.expired) return cached.path;
    final path = await _uploadSample(model, clone, token: token, client: client);
    _uploadCache[key] = _CachedUpload(path, DateTime.now().add(uploadTtl));
    return path;
  }

  static Future<String> _uploadSample(
    NeuttsModel model,
    NeuttsClone clone, {
    String? token,
    http.Client? client,
  }) async {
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
      baseUrl: model.baseUrl,
      bytes: bytes,
      filename: '${clone.id}.${clone.extension}',
      label: model.label,
      token: token,
      client: client,
    );
  }

  /// True when the Space says the uploaded sample is no longer on its server
  /// (uploads are deleted after about an hour), so the sample must be sent
  /// again before the clone can be used.
  static bool _sampleGone(String message) => _isMissingSampleError(message);

  static bool _isMissingSampleError(String message) {
    final low = message.toLowerCase();
    return low.contains('voice sample has been deleted') ||
        low.contains('upload or record a voice sample first') ||
        low.contains('upload or record it again') ||
        low.contains('no such file') ||
        low.contains('filenotfound') ||
        low.contains('file not found') ||
        low.contains('does not exist') ||
        low.contains('not found');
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
