import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'word_timing.dart';

/// Audio plus the word timings parsed from ElevenLabs character alignment.
class ElevenSpeech {
  final Uint8List audio;
  final List<WordTiming> words;
  const ElevenSpeech(this.audio, [this.words = const []]);
}

class ElevenVoice {
  final String id;
  final String name;
  final String description;
  final String category;
  final List<String> labels;

  const ElevenVoice({required this.id, required this.name, this.description = '', this.category = '', this.labels = const []});

  bool get isCallum => name.trim().toLowerCase() == 'callum';

  String get displayName => isCallum ? 'Callum · found in your account' : name;

  String get labelLine {
    if (labels.isEmpty) return category;
    return labels.take(4).join(' · ');
  }

  Map<String, String> toMap() => {
        'id': id,
        'name': name,
        'description': description,
        'category': category,
        'labels': labels.join(', '),
      };
}

class ElevenLabsApi {
  static const apiBase = 'https://api.elevenlabs.io';

  static const models = <String, String>{
    'eleven_multilingual_v2': 'Multilingual v2 · most lifelike',
    'eleven_flash_v2_5': 'Flash v2.5 · fastest',
    'eleven_turbo_v2_5': 'Turbo v2.5 · balanced',
    'eleven_v3': 'Eleven v3 · most expressive',
  };

  static Future<List<ElevenVoice>> fetchVoices(String apiKey) async {
    final key = apiKey.trim();
    if (key.isEmpty) throw const ElevenLabsException('Add your ElevenLabs API key in Settings first.');
    final client = http.Client();
    try {
      final r = await client.get(
        Uri.parse('$apiBase/v1/voices'),
        headers: {'xi-api-key': key, 'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw ElevenLabsException(_errorFrom(r));
      final json = jsonDecode(r.body);
      final raw = (json is Map ? json['voices'] : null) as List? ?? const [];
      final out = <ElevenVoice>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final id = item['voice_id']?.toString() ?? '';
        final name = item['name']?.toString() ?? '';
        if (id.isEmpty || name.isEmpty) continue;
        final labelsRaw = item['labels'];
        final labels = <String>[];
        if (labelsRaw is Map) {
          for (final v in labelsRaw.values) {
            final s = v?.toString().trim() ?? '';
            if (s.isNotEmpty) labels.add(s[0].toUpperCase() + s.substring(1));
          }
        }
        out.add(ElevenVoice(
          id: id,
          name: name,
          description: item['description']?.toString() ?? '',
          category: item['category']?.toString() ?? '',
          labels: labels,
        ));
      }
      out.sort((a, b) {
        if (a.isCallum != b.isCallum) return a.isCallum ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return out;
    } on ElevenLabsException {
      rethrow;
    } on TimeoutException {
      throw const ElevenLabsException('ElevenLabs took too long to respond.');
    } on http.ClientException catch (e) {
      throw ElevenLabsException('Could not reach ElevenLabs (${e.message}).');
    } catch (e) {
      throw ElevenLabsException('Could not load your ElevenLabs voices: $e');
    } finally {
      client.close();
    }
  }

  static Future<Uint8List> synthesize({
    required String apiKey,
    required String voiceId,
    required String text,
    String modelId = 'eleven_multilingual_v2',
    double speed = 1.0,
    Duration timeout = const Duration(seconds: 90),
    http.Client? client,
  }) async {
    final speech = await synthesizeWithTimings(
      apiKey: apiKey,
      voiceId: voiceId,
      text: text,
      modelId: modelId,
      speed: speed,
      timeout: timeout,
      client: client,
    );
    return speech.audio;
  }

  /// Synthesizes through /with-timestamps so the audio comes back together
  /// with character-level timing. [wordsFromAlignment] turns those character
  /// times into word timings for measured highlight sync; if an account or
  /// proxy returns plain audio the clip still plays, with estimated timing.
  static Future<ElevenSpeech> synthesizeWithTimings({
    required String apiKey,
    required String voiceId,
    required String text,
    String modelId = 'eleven_multilingual_v2',
    double speed = 1.0,
    Duration timeout = const Duration(seconds: 90),
    http.Client? client,
  }) async {
    final key = apiKey.trim();
    final clean = text.trim();
    if (key.isEmpty) throw const ElevenLabsException('Add your ElevenLabs API key in Settings first.');
    if (voiceId.isEmpty) throw const ElevenLabsException('Choose an ElevenLabs voice first.');
    if (clean.isEmpty) throw const ElevenLabsException('There is no text to read.');
    final c = client ?? http.Client();
    final own = client == null;
    try {
      final r = await c
          .post(
            Uri.parse('$apiBase/v1/text-to-speech/${Uri.encodeComponent(voiceId)}/with-timestamps?output_format=mp3_44100_128'),
            headers: {
              'xi-api-key': key,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({
              'text': clean,
              'model_id': modelId,
              'voice_settings': {
                'stability': 0.5,
                'similarity_boost': 0.8,
                'style': 0.15,
                'use_speaker_boost': true,
                'speed': speed.clamp(0.7, 1.2),
              },
            }),
          )
          .timeout(timeout);
      if (r.statusCode != 200) throw ElevenLabsException(_errorFrom(r));
      if (r.bodyBytes.isEmpty) throw const ElevenLabsException('ElevenLabs returned no audio.');
      final ct = r.headers['content-type'] ?? '';
      if (ct.contains('audio/')) return ElevenSpeech(r.bodyBytes);
      dynamic decoded;
      try {
        decoded = jsonDecode(r.body);
      } catch (_) {
        throw const ElevenLabsException('ElevenLabs returned an unexpected response.');
      }
      if (decoded is! Map) throw ElevenLabsException(_errorFrom(r));
      final b64 = decoded['audio_base64']?.toString() ?? '';
      if (b64.isEmpty) throw const ElevenLabsException('ElevenLabs returned no audio.');
      Uint8List audio;
      try {
        audio = base64Decode(b64);
      } catch (_) {
        throw const ElevenLabsException('ElevenLabs returned audio in an unexpected format.');
      }
      if (audio.isEmpty) throw const ElevenLabsException('ElevenLabs returned no audio.');
      final words = wordsFromAlignment(decoded['alignment'] ?? decoded['normalized_alignment']);
      return ElevenSpeech(audio, words);
    } on ElevenLabsException {
      rethrow;
    } on TimeoutException {
      throw const ElevenLabsException('ElevenLabs took too long to synthesize this passage.');
    } on http.ClientException catch (e) {
      throw ElevenLabsException('Could not reach ElevenLabs (${e.message}).');
    } catch (e) {
      throw ElevenLabsException('ElevenLabs failed: $e');
    } finally {
      if (own) c.close();
    }
  }

  /// Converts ElevenLabs character alignment (characters plus start/end times
  /// in seconds) into whole-word timings in milliseconds. Words are separated
  /// by whitespace; punctuation stays attached to its word.
  static List<WordTiming> wordsFromAlignment(dynamic alignment) {
    if (alignment is! Map) return const [];
    final rawChars = alignment['characters'];
    final rawStarts = alignment['character_start_times_seconds'];
    final rawEnds = alignment['character_end_times_seconds'];
    if (rawChars is! List || rawStarts is! List || rawEnds is! List) return const [];
    final n = rawChars.length;
    final out = <WordTiming>[];
    var word = StringBuffer();
    var startSec = 0.0;
    var endSec = 0.0;

    void flush() {
      final text = word.toString().trim();
      if (text.isNotEmpty) {
        final startMs = (startSec * 1000).round();
        var endMs = (endSec * 1000).round();
        if (startMs >= 0) {
          if (endMs < startMs) endMs = startMs;
          out.add(WordTiming(startMs: startMs, endMs: endMs, text: text));
        }
      }
      word = StringBuffer();
    }

    for (var i = 0; i < n; i++) {
      if (i >= rawStarts.length || i >= rawEnds.length) break;
      final chunk = rawChars[i]?.toString() ?? '';
      final s = rawStarts[i];
      final e = rawEnds[i];
      if (chunk.isEmpty || s is! num || e is! num) continue;
      final st = s.toDouble();
      final en = e.toDouble();
      final chars = chunk.runes.toList();
      for (final rune in chars) {
        final ch = String.fromCharCode(rune);
        if (ch.trim().isEmpty) {
          flush();
        } else {
          if (word.isEmpty) startSec = st;
          word.write(ch);
          endSec = en;
        }
      }
    }
    flush();
    return out;
  }

  static String _errorFrom(http.Response r) {
    try {
      final j = jsonDecode(r.body);
      if (j is Map) {
        final detail = j['detail'];
        if (detail is Map && detail['message'] != null) return 'ElevenLabs: ${detail['message']}';
        if (detail is String) return 'ElevenLabs: $detail';
        if (j['message'] != null) return 'ElevenLabs: ${j['message']}';
      }
    } catch (_) {}
    if (r.statusCode == 401) return 'ElevenLabs rejected the API key (401). Check that the key is copied in full.';
    if (r.statusCode == 429) return 'ElevenLabs rate limit or quota reached (429). Try again later or use a free voice.';
    if (r.statusCode == 422) return 'ElevenLabs could not use that voice with the selected model (422).';
    return 'ElevenLabs request failed (HTTP ${r.statusCode}).';
  }
}

class ElevenLabsException implements Exception {
  final String message;
  const ElevenLabsException(this.message);
  @override
  String toString() => message;
}
