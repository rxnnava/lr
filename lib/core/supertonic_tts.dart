import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'gradio_tts.dart';
import 'wav_join.dart';

/// Keyless Supertonic 3 synthesis through the public Hugging Face CPU Space
/// "arjunbroepic/supertonic-3-cpu". The Space has no speed control, so the
/// player scales playback speed instead.
class SupertonicTts {
  static const baseUrl = 'https://arjunbroepic-supertonic-3-cpu.hf.space';
  static const apiName = 'generate_speech';
  static const label = 'Supertonic 3';
  static const language = 'English';
  static const maxChars = 300;

  static VoiceOption _v(String id, String gender, int n) => VoiceOption(
        id: id,
        name: '$gender $n',
        locale: 'en',
        gender: gender,
        description: 'Supertonic 3 expressive $gender voice (preset $id). 66M-parameter open model on the free CPU Space; highlight timing is estimated.',
        tags: ['Supertonic 3', gender, 'CPU'],
        engine: 'supertonic',
      );

  static final List<VoiceOption> voices = [
    _v('M1', 'Male', 1),
    _v('M2', 'Male', 2),
    _v('M3', 'Male', 3),
    _v('M4', 'Male', 4),
    _v('M5', 'Male', 5),
    _v('F1', 'Female', 1),
    _v('F2', 'Female', 2),
    _v('F3', 'Female', 3),
    _v('F4', 'Female', 4),
    _v('F5', 'Female', 5),
  ];

  static bool isKnownVoice(String id) => voices.any((v) => v.id == id);

  static Future<Uint8List> synthesize({
    required String text,
    required String voice,
    http.Client? client,
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final chunks = splitForTts(text, maxChars);
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
    final id = isKnownVoice(voice) ? voice : 'M1';
    final clips = <Uint8List>[];
    for (final chunk in chunks) {
      final res = await GradioSpace.run(
        baseUrl: baseUrl,
        apiName: apiName,
        data: [chunk, id, language],
        label: label,
        timeout: timeout,
        client: client,
      );
      clips.add(res.bytes);
    }
    if (clips.length == 1) return clips.first;
    final joined = joinWav(clips);
    if (joined == null) {
      throw const GradioTtsException('Supertonic 3 returned audio in an unexpected format for a long passage.');
    }
    return joined;
  }
}
