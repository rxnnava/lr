import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'gradio_tts.dart';
import 'wav_join.dart';

/// Keyless Kokoro-82M synthesis through the public Hugging Face CPU Space
/// "yakhyo/kokoro-onnx" (ONNX Runtime on CPU, no GPU quota). Text is sent to
/// that public Space for synthesis. The Space has a native speed parameter.
class KokoroTts {
  static const baseUrl = 'https://yakhyo-kokoro-onnx.hf.space';
  static const apiName = 'speak';
  static const label = 'Kokoro';

  static VoiceOption _v(String id, String name, String locale, String gender, String desc, List<String> tags, {bool callum = false}) =>
      VoiceOption(id: id, name: name, locale: locale, gender: gender, description: desc, tags: tags, callumLike: callum, engine: 'kokoro');

  static final List<VoiceOption> voices = [
    _v('bm_george', 'George', 'en-GB', 'Male', 'Deep, calm British male narrator. The Kokoro voice picked as the closest free match to Callum.', ['Callum-like', 'British', 'Narrator', 'Male'], callum: true),
    _v('bm_v0george', 'George v0', 'en-GB', 'Male', 'Earlier George checkpoint with a softer, slightly lighter British tone.', ['Callum-like', 'British', 'Male'], callum: true),
    _v('bm_fable', 'Fable', 'en-GB', 'Male', 'Expressive, characterful British male storyteller.', ['British', 'Male']),
    _v('bm_daniel', 'Daniel', 'en-GB', 'Male', 'Clear, measured British male voice.', ['British', 'Male']),
    _v('bm_lewis', 'Lewis', 'en-GB', 'Male', 'Rich, grounded British male voice.', ['British', 'Male']),
    _v('bm_v0lewis', 'Lewis v0', 'en-GB', 'Male', 'Earlier Lewis checkpoint with a mellow British sound.', ['British', 'Male']),
    _v('bf_emma', 'Emma', 'en-GB', 'Female', 'Polished, warm British female narrator. A top pick for fiction.', ['British', 'Female', 'Narrator', 'Top pick']),
    _v('bf_v0emma', 'Emma v0', 'en-GB', 'Female', 'Earlier Emma checkpoint with a gentler British delivery.', ['British', 'Female']),
    _v('bf_isabella', 'Isabella', 'en-GB', 'Female', 'Soft, elegant British female voice.', ['British', 'Female']),
    _v('bf_v0isabella', 'Isabella v0', 'en-GB', 'Female', 'Earlier Isabella checkpoint with a light British tone.', ['British', 'Female']),
    _v('bf_alice', 'Alice', 'en-GB', 'Female', 'Clear, friendly British female voice.', ['British', 'Female']),
    _v('bf_lily', 'Lily', 'en-GB', 'Female', 'Youthful, bright British female voice.', ['British', 'Female']),
    _v('af_heart', 'Heart', 'en-US', 'Female', 'Kokoro flagship American female voice: warm, natural and emotionally nuanced.', ['American', 'Female', 'Top pick', 'Narrator']),
    _v('af_bella', 'Bella', 'en-US', 'Female', 'Expressive American female voice with a bright, engaging tone.', ['American', 'Female', 'Top pick']),
    _v('af_nicole', 'Nicole', 'en-US', 'Female', 'Hushed, breathy American female voice, lovely for quiet scenes.', ['American', 'Female']),
    _v('af_aoede', 'Aoede', 'en-US', 'Female', 'Smooth, balanced American female narrator.', ['American', 'Female']),
    _v('af_kore', 'Kore', 'en-US', 'Female', 'Confident, mature American female voice.', ['American', 'Female']),
    _v('af_sarah', 'Sarah', 'en-US', 'Female', 'Easy-going, friendly American female voice.', ['American', 'Female']),
    _v('af_sky', 'Sky', 'en-US', 'Female', 'Light, youthful American female voice.', ['American', 'Female']),
    _v('af_alloy', 'Alloy', 'en-US', 'Neutral', 'Neutral, clean American voice with an even tone.', ['American', 'Neutral']),
    _v('af_jessica', 'Jessica', 'en-US', 'Female', 'Warm, conversational American female voice.', ['American', 'Female']),
    _v('af_nova', 'Nova', 'en-US', 'Female', 'Crisp, modern American female voice.', ['American', 'Female']),
    _v('af_river', 'River', 'en-US', 'Female', 'Calm, flowing American female voice.', ['American', 'Female']),
    _v('af_v0nicole', 'Nicole v0', 'en-US', 'Female', 'Earlier Nicole checkpoint with a softer whisper.', ['American', 'Female']),
    _v('af_v0sarah', 'Sarah v0', 'en-US', 'Female', 'Earlier Sarah checkpoint with a gentle tone.', ['American', 'Female']),
    _v('af_v0sky', 'Sky v0', 'en-US', 'Female', 'Earlier Sky checkpoint, light and airy.', ['American', 'Female']),
    _v('am_michael', 'Michael', 'en-US', 'Male', 'Warm, steady American male narrator. A top pick for long books.', ['American', 'Male', 'Narrator', 'Top pick']),
    _v('am_fenrir', 'Fenrir', 'en-US', 'Male', 'Confident, resonant American male voice.', ['American', 'Male', 'Top pick']),
    _v('am_onyx', 'Onyx', 'en-US', 'Male', 'Deep, cinematic American male voice.', ['American', 'Male']),
    _v('am_puck', 'Puck', 'en-US', 'Male', 'Lively, expressive American male voice.', ['American', 'Male']),
    _v('am_echo', 'Echo', 'en-US', 'Male', 'Clear, even American male voice.', ['American', 'Male']),
    _v('am_eric', 'Eric', 'en-US', 'Male', 'Friendly, conversational American male voice.', ['American', 'Male']),
    _v('am_liam', 'Liam', 'en-US', 'Male', 'Relaxed, youthful American male voice.', ['American', 'Male']),
    _v('am_adam', 'Adam', 'en-US', 'Male', 'Bright, energetic American male voice.', ['American', 'Male']),
    _v('am_santa', 'Santa', 'en-US', 'Male', 'Jovial, theatrical American male voice.', ['American', 'Male']),
    _v('am_v0adam', 'Adam v0', 'en-US', 'Male', 'Earlier Adam checkpoint with a lighter delivery.', ['American', 'Male']),
    _v('am_v0michael', 'Michael v0', 'en-US', 'Male', 'Earlier Michael checkpoint with a softer tone.', ['American', 'Male']),
    _v('am_v0gurney', 'Gurney', 'en-US', 'Male', 'Rugged, deliberate male voice.', ['American', 'Male']),
  ];

  static VoiceOption voiceById(String id) => voices.firstWhere(
        (v) => v.id == id,
        orElse: () => voices.first,
      );

  /// Voices the CPU ONNX Space offers. The v0 checkpoints are mapped onto
  /// their base voice because that Space serves the current Kokoro weights.
  static const Map<String, String> cpuAliases = {
    'bm_v0george': 'bm_george',
    'bm_v0lewis': 'bm_lewis',
    'bf_v0emma': 'bf_emma',
    'bf_v0isabella': 'bf_isabella',
    'af_v0nicole': 'af_nicole',
    'af_v0sarah': 'af_sarah',
    'af_v0sky': 'af_sky',
    'am_v0adam': 'am_adam',
    'am_v0michael': 'am_michael',
    'am_v0gurney': 'am_onyx',
  };

  static String cpuVoice(String id) {
    final mapped = cpuAliases[id] ?? id;
    return voices.any((v) => v.id == mapped) ? mapped : 'bm_george';
  }

  static Future<Uint8List> synthesize({
    required String text,
    required String voice,
    double speed = 1.0,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final chunks = splitForTts(text, 300);
    if (chunks.isEmpty) throw const KokoroTtsException('There is no text to read.');
    final id = cpuVoice(voice);
    final clips = <Uint8List>[];
    try {
      for (final chunk in chunks) {
        final res = await GradioSpace.run(
          baseUrl: baseUrl,
          apiName: apiName,
          data: [chunk, id, speed.clamp(0.5, 2.0), 'wav'],
          label: label,
          timeout: timeout,
          client: client,
        );
        clips.add(res.bytes);
      }
    } on GradioTtsException catch (e) {
      throw KokoroTtsException(e.message);
    }
    if (clips.length == 1) return clips.first;
    final joined = joinWav(clips);
    if (joined == null) throw const KokoroTtsException('Kokoro returned audio in an unexpected format for a long passage.');
    return joined;
  }
}

class KokoroTtsException implements Exception {
  final String message;
  const KokoroTtsException(this.message);
  @override
  String toString() => message;
}
