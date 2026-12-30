import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'gradio_tts.dart';
import 'wav_join.dart';

/// Chatterbox Turbo (Resemble AI's open expressive TTS) through the public
/// Hugging Face Space "ResembleAI/chatterbox-turbo-demo". The Space runs on
/// shared ZeroGPU hardware: anonymous quota is small, so an optional free
/// Hugging Face token can be supplied for the user's own quota. The Space
/// accepts at most 300 characters per call, so long paragraphs are split at
/// sentence boundaries and the returned WAV clips are joined.
class ChatterboxTts {
  static const baseUrl = 'https://resembleai-chatterbox-turbo-demo.hf.space';
  static const apiName = 'generate';
  static const label = 'Chatterbox Turbo';
  static const maxChars = 280;

  static const List<VoiceOption> voices = [
    VoiceOption(
      id: 'turbo',
      name: 'Turbo',
      locale: 'en',
      description: "Resemble AI's open Chatterbox Turbo narrator: expressive, natural English. Runs on a free GPU Space; add a Hugging Face token in Settings for your own quota.",
      tags: ['Chatterbox Turbo', 'Expressive', 'Free GPU'],
      engine: 'chatterbox',
    ),
  ];

  /// Request body for /generate: text, reference audio prompt (none = built-in
  /// voice), temperature, seed, min_p, top_p, top_k, repetition penalty and
  /// loudness normalisation.
  static List<dynamic> payload(String text) => [text, null, 0.8, 0, 0.0, 0.95, 1000, 1.2, true];

  static Future<Uint8List> synthesize({
    required String text,
    String? token,
    http.Client? client,
    Duration timeout = const Duration(seconds: 180),
  }) async {
    final chunks = splitForTts(text, maxChars);
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
    final clips = <Uint8List>[];
    for (final chunk in chunks) {
      final res = await GradioSpace.run(
        baseUrl: baseUrl,
        apiName: apiName,
        data: payload(chunk),
        label: label,
        freeGpu: true,
        token: token,
        timeout: timeout,
        client: client,
      );
      clips.add(res.bytes);
    }
    if (clips.length == 1) return clips.first;
    final joined = joinWav(clips);
    if (joined == null) {
      throw const GradioTtsException('Chatterbox Turbo returned audio in an unexpected format for a long passage.');
    }
    return joined;
  }
}
