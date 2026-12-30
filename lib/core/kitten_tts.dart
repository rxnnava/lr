import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'gradio_tts.dart';
import 'wav_join.dart';

/// Keyless Kitten TTS 2 synthesis through the public Hugging Face CPU Space
/// "KittenML/KittenTTS-Demo". The Space caps speed at 0.7-1.5; playback speed
/// is applied by the player instead, so requests always ask for 1.0.
class KittenTts {
  static const baseUrl = 'https://kittenml-kittentts-demo.hf.space';
  static const apiName = 'synthesize';
  static const model = 'kitten-tts-2';
  static const label = 'Kitten TTS 2';
  static const maxChars = 320;

  static VoiceOption _v(String name) => VoiceOption(
        id: '${name.toLowerCase()}_en',
        name: name,
        locale: 'en',
        description: 'Kitten TTS 2 open English voice. Lightweight 25M-parameter model on the free CPU Space; highlight timing is estimated.',
        tags: const ['Kitten TTS 2', 'English', 'CPU'],
        engine: 'kitten',
      );

  // The 100 English voices offered by kitten-tts-2 on the Space.
  static final List<VoiceOption> voices = [
    _v('Henry'), _v('Victoria'), _v('Sable'), _v('Martha'),
    _v('Vincent'), _v('Otis'), _v('Eleanor'), _v('Julian'),
    _v('Serena'), _v('Marcus'), _v('Iris'), _v('Reginald'),
    _v('Grace'), _v('Miles'), _v('Edith'), _v('Walter'),
    _v('Maeve'), _v('Laurence'), _v('Diana'), _v('Herbert'),
    _v('Frank'), _v('Leo'), _v('Kiki'), _v('Hugo'),
    _v('Rosie'), _v('Bruno'), _v('Luna'), _v('Jasper'),
    _v('Bella'), _v('Raven'), _v('Claire'), _v('Saoirse'),
    _v('Alfred'), _v('Dante'), _v('Victor'), _v('Dolores'),
    _v('Willow'), _v('Matthew'), _v('Zane'), _v('Megan'),
    _v('Mason'), _v('Denise'), _v('Dorothy'), _v('Rocco'),
    _v('Maya'), _v('Neil'), _v('Kate'), _v('Frances'),
    _v('Dex'), _v('Reid'), _v('Molly'), _v('Silas'),
    _v('Tessa'), _v('Percival'), _v('Hank'), _v('Elise'),
    _v('Jake'), _v('Duncan'), _v('Axel'), _v('June'),
    _v('Theo'), _v('Noah'), _v('Morris'), _v('Lucien'),
    _v('Freya'), _v('Ambrose'), _v('Rex'), _v('Beatrice'),
    _v('Margot'), _v('Vera'), _v('Milo'), _v('Chuck'),
    _v('Hazel'), _v('Conrad'), _v('Ted'), _v('Daisy'),
    _v('Mick'), _v('Paige'), _v('Gus'), _v('Lydia'),
    _v('Eddie'), _v('Boyd'), _v('Helen'), _v('Dale'),
    _v('Jonah'), _v('Owen'), _v('Edmund'), _v('Harold'),
    _v('Wade'), _v('Nolan'), _v('Toby'), _v('Kyle'),
    _v('Zoe'), _v('Felix'), _v('Audrey'), _v('Mabel'),
    _v('Grant'), _v('Chloe'), _v('Nora'), _v('Harper'),
  ];

  static bool isKnownVoice(String id) => voices.any((v) => v.id == id);

  static Future<Uint8List> synthesize({
    required String text,
    required String voice,
    http.Client? client,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final chunks = splitForTts(text, maxChars);
    if (chunks.isEmpty) throw const GradioTtsException('There is no text to read.');
    final id = isKnownVoice(voice) ? voice : 'henry_en';
    final clips = <Uint8List>[];
    for (final chunk in chunks) {
      final res = await GradioSpace.run(
        baseUrl: baseUrl,
        apiName: apiName,
        data: [chunk, model, id, 1.0, 'en'],
        label: label,
        timeout: timeout,
        client: client,
      );
      clips.add(res.bytes);
    }
    if (clips.length == 1) return clips.first;
    final joined = joinWav(clips);
    if (joined == null) {
      throw const GradioTtsException('Kitten TTS 2 returned audio in an unexpected format for a long passage.');
    }
    return joined;
  }
}
