import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../models.dart';
import 'edge_drm.dart';
import 'word_timing.dart';

/// Keyless Microsoft Edge Read Aloud (online neural TTS) client.
/// This speaks the same WebSocket protocol as the Edge browser feature.
class EdgeTts {
  static const _wssBase =
      'wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1';
  static const _trustedToken = edgeTrustedClientToken;
  static const _gecVersion = '2-143.0.3650.75';
  static const _origin = 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold';
  static const _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0';
  static const outputFormat = 'audio-24khz-96kbitrate-mono-mp3';

  static const edgeVoices = <VoiceOption>[
    VoiceOption(id: 'en-GB-RyanNeural', name: 'Ryan', locale: 'en-GB', gender: 'Male', description: 'Warm, grounded British narrator with a relaxed delivery. The free voice hand-picked as the closest match to Callum.', tags: ['Callum-like', 'British', 'Narrator', 'Male'], callumLike: true),
    VoiceOption(id: 'en-GB-ThomasNeural', name: 'Thomas', locale: 'en-GB', gender: 'Male', description: 'Composed, articulate British male voice for long-form reading.', tags: ['British', 'Male']),
    VoiceOption(id: 'en-GB-OliverNeural', name: 'Oliver', locale: 'en-GB', gender: 'Male', description: 'Crisp, youthful British male with a bright tone.', tags: ['British', 'Male']),
    VoiceOption(id: 'en-US-AndrewMultilingualNeural', name: 'Andrew', locale: 'en-US', gender: 'Male', description: 'Flagship multilingual male voice: natural, warm and expressive.', tags: ['Flagship', 'American', 'Male']),
    VoiceOption(id: 'en-US-BrianMultilingualNeural', name: 'Brian', locale: 'en-US', gender: 'Male', description: 'Flagship multilingual male with an easy, conversational sound.', tags: ['Flagship', 'American', 'Male']),
    VoiceOption(id: 'en-US-AvaMultilingualNeural', name: 'Ava', locale: 'en-US', gender: 'Female', description: 'Flagship multilingual female voice with lifelike pacing and emotion.', tags: ['Flagship', 'American', 'Female']),
    VoiceOption(id: 'en-US-EmmaMultilingualNeural', name: 'Emma', locale: 'en-US', gender: 'Female', description: 'Flagship multilingual female voice: clear, friendly and fluent.', tags: ['Flagship', 'American', 'Female']),
    VoiceOption(id: 'en-US-AvaNeural', name: 'Ava (Standard)', locale: 'en-US', gender: 'Female', description: 'Natural, upbeat American female voice.', tags: ['American', 'Female']),
    VoiceOption(id: 'en-US-EmmaNeural', name: 'Emma (Standard)', locale: 'en-US', gender: 'Female', description: 'Cheerful, polished American female voice.', tags: ['American', 'Female']),
    VoiceOption(id: 'en-US-AriaNeural', name: 'Aria', locale: 'en-US', gender: 'Female', description: 'Expressive, confident American female narrator.', tags: ['American', 'Female', 'Narrator']),
    VoiceOption(id: 'en-US-JennyNeural', name: 'Jenny', locale: 'en-US', gender: 'Female', description: 'Friendly, approachable American female voice.', tags: ['American', 'Female']),
    VoiceOption(id: 'en-US-GuyNeural', name: 'Guy', locale: 'en-US', gender: 'Male', description: 'Passionate, resonant American male news and story voice.', tags: ['American', 'Male', 'Narrator']),
    VoiceOption(id: 'en-US-ChristopherNeural', name: 'Christopher', locale: 'en-US', gender: 'Male', description: 'Deep, authoritative American male narrator.', tags: ['American', 'Male', 'Narrator']),
    VoiceOption(id: 'en-US-EricNeural', name: 'Eric', locale: 'en-US', gender: 'Male', description: 'Logical, steady American male voice.', tags: ['American', 'Male']),
    VoiceOption(id: 'en-US-RogerNeural', name: 'Roger', locale: 'en-US', gender: 'Male', description: 'Warm, lively American male voice.', tags: ['American', 'Male']),
    VoiceOption(id: 'en-US-SteffanNeural', name: 'Steffan', locale: 'en-US', gender: 'Male', description: 'Clear, rational American male narrator.', tags: ['American', 'Male', 'Narrator']),
    VoiceOption(id: 'en-US-BrianNeural', name: 'Brian (Standard)', locale: 'en-US', gender: 'Male', description: 'Relaxed, approachable American male voice.', tags: ['American', 'Male']),
    VoiceOption(id: 'en-GB-SoniaNeural', name: 'Sonia', locale: 'en-GB', gender: 'Female', description: 'Elegant, natural British female narrator.', tags: ['British', 'Female', 'Narrator']),
    VoiceOption(id: 'en-GB-LibbyNeural', name: 'Libby', locale: 'en-GB', gender: 'Female', description: 'Bright, friendly British female voice.', tags: ['British', 'Female']),
    VoiceOption(id: 'en-GB-MaisieNeural', name: 'Maisie', locale: 'en-GB', gender: 'Female', description: 'Warm, youthful British female voice.', tags: ['British', 'Female']),
    VoiceOption(id: 'en-GB-HollieNeural', name: 'Hollie', locale: 'en-GB', gender: 'Female', description: 'Smooth, natural British female voice.', tags: ['British', 'Female']),
    VoiceOption(id: 'en-AU-NatashaNeural', name: 'Natasha', locale: 'en-AU', gender: 'Female', description: 'Warm, natural Australian female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-AU-WilliamNeural', name: 'William', locale: 'en-AU', gender: 'Male', description: 'Friendly, grounded Australian male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-CA-ClaraNeural', name: 'Clara', locale: 'en-CA', gender: 'Female', description: 'Clear, natural Canadian female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-CA-LiamNeural', name: 'Liam', locale: 'en-CA', gender: 'Male', description: 'Calm, pleasant Canadian male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-IE-EmilyNeural', name: 'Emily', locale: 'en-IE', gender: 'Female', description: 'Soft, melodic Irish English female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-IE-ConnorNeural', name: 'Connor', locale: 'en-IE', gender: 'Male', description: 'Warm, engaging Irish English male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-NZ-MollyNeural', name: 'Molly', locale: 'en-NZ', gender: 'Female', description: 'Fresh, friendly New Zealand female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-NZ-MitchellNeural', name: 'Mitchell', locale: 'en-NZ', gender: 'Male', description: 'Relaxed New Zealand male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-IN-NeerjaNeural', name: 'Neerja', locale: 'en-IN', gender: 'Female', description: 'Expressive Indian English female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-IN-PrabhatNeural', name: 'Prabhat', locale: 'en-IN', gender: 'Male', description: 'Clear, confident Indian English male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-ZA-LeahNeural', name: 'Leah', locale: 'en-ZA', gender: 'Female', description: 'Natural South African English female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-ZA-LukeNeural', name: 'Luke', locale: 'en-ZA', gender: 'Male', description: 'Easy-going South African English male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-SG-LunaNeural', name: 'Luna', locale: 'en-SG', gender: 'Female', description: 'Gentle Singapore English female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-PH-JamesNeural', name: 'James', locale: 'en-PH', gender: 'Male', description: 'Friendly Philippine English male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-KE-AseyeNeural', name: 'Aseye', locale: 'en-KE', gender: 'Female', description: 'Warm Kenyan English female voice.', tags: ['More accents', 'Female']),
    VoiceOption(id: 'en-NG-AbeoNeural', name: 'Abeo', locale: 'en-NG', gender: 'Male', description: 'Confident Nigerian English male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-TZ-ElimuNeural', name: 'Elimu', locale: 'en-TZ', gender: 'Male', description: 'Friendly Tanzanian English male voice.', tags: ['More accents', 'Male']),
    VoiceOption(id: 'en-HK-SamNeural', name: 'Sam', locale: 'en-HK', gender: 'Male', description: 'Calm Hong Kong English male voice.', tags: ['More accents', 'Male']),
  ];

  static VoiceOption voiceById(String id) => edgeVoices.firstWhere(
        (v) => v.id == id,
        orElse: () => edgeVoices.first,
      );

  /// Request signature required by the Read Aloud endpoint (Sec-MS-GEC v2).
  static String computeGec([DateTime? now]) => generateSecMsGecV2(now);

  static String buildUrl({DateTime? now, String? connectionId}) {
    final id = connectionId ?? const Uuid().v4().replaceAll('-', '');
    final gec = computeGec(now);
    return '$_wssBase?TrustedClientToken=$_trustedToken&Sec-MS-GEC=$gec'
        '&Sec-MS-GEC-Version=$_gecVersion&ConnectionId=$id';
  }

  static String _timestamp([DateTime? now]) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final d = (now ?? DateTime.now()).toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${days[d.weekday - 1]} ${months[d.month - 1]} ${d.day} ${d.year} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)} GMT+0000 (Coordinated Universal Time)';
  }

  static String _escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _langFor(String voice) {
    final parts = voice.split('-');
    return parts.length >= 2 ? '${parts[0]}-${parts[1]}' : 'en-US';
  }

  static String buildSsml({required String text, required String voice, int ratePercent = 0, int pitchHz = 0}) {
    final pct = ratePercent.clamp(-50, 100);
    final rate = '${pct >= 0 ? '+' : ''}$pct%';
    final hz = pitchHz.clamp(-50, 50);
    final pitch = '${hz >= 0 ? '+' : ''}${hz}Hz';
    final lang = _langFor(voice);
    return '<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" '
        'xmlns:mstts="https://www.w3.org/2001/mstts" xml:lang="$lang">'
        '<voice name="$voice"><prosody pitch="$pitch" rate="$rate" volume="+0%">'
        '${_escapeXml(text)}</prosody></voice></speak>';
  }

  /// Opens the Read Aloud WebSocket with a hand-built upgrade request.
  ///
  /// Dart's [WebSocket.connect] always prefixes its own "Dart/..." token to the
  /// User-Agent, and Microsoft's endpoint rejects any request that mentions
  /// Dart. Doing the upgrade with our own [HttpClient] lets us send the Edge
  /// User-Agent only; [WebSocket.fromUpgradedSocket] then handles the framing.
  static Future<WebSocket> _openSocket(String wssUrl) async {
    final uri = Uri.parse(wssUrl).replace(scheme: 'https');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    var detached = false;
    try {
      final request = await client.openUrl('GET', uri).timeout(const Duration(seconds: 15));
      final key = base64.encode(List<int>.generate(16, (_) => Random().nextInt(256)));
      request.headers
        ..set('user-agent', _userAgent)
        ..set('origin', _origin)
        ..set('pragma', 'no-cache')
        ..set('cache-control', 'no-cache')
        ..set(HttpHeaders.connectionHeader, 'Upgrade')
        ..set(HttpHeaders.upgradeHeader, 'websocket')
        ..set('Sec-WebSocket-Version', '13')
        ..set('Sec-WebSocket-Key', key);
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != HttpStatus.switchingProtocols) {
        var detail = '';
        try {
          detail = (await response.transform(utf8.decoder).join().timeout(const Duration(seconds: 2))).trim();
          if (detail.length > 120) detail = detail.substring(0, 120);
        } catch (_) {}
        throw EdgeTtsException(
          'Edge Neural refused the connection (HTTP ${response.statusCode}${detail.isEmpty ? '' : ': $detail'}). '
          'Check your connection and try again, or pick another voice.',
        );
      }
      final socket = await response.detachSocket();
      detached = true;
      return WebSocket.fromUpgradedSocket(
        socket,
        serverSide: false,
        compression: CompressionOptions.compressionOff,
      );
    } finally {
      if (detached) {
        client.close();
      } else {
        client.close(force: true);
      }
    }
  }

  /// Parses a `Path:audio.metadata` payload. Edge reports word starts and
  /// lengths in 100-nanosecond ticks relative to the start of the audio clip.
  static List<WordTiming> parseMetadata(String payload) {
    final out = <WordTiming>[];
    dynamic decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return out;
    }
    final meta = decoded is Map ? decoded['Metadata'] : null;
    if (meta is! List) return out;
    for (final item in meta) {
      if (item is! Map) continue;
      final type = (item['Type'] ?? '').toString();
      if (type != 'WordBoundary') continue;
      final data = item['Data'];
      if (data is! Map) continue;
      final offset = (data['Offset'] as num?)?.toDouble();
      final duration = (data['Duration'] as num?)?.toDouble() ?? 0;
      final textObj = data['text'];
      final word = textObj is Map ? (textObj['Text'] ?? '').toString() : '';
      if (offset == null || word.trim().isEmpty) continue;
      // 100 ns ticks -> milliseconds.
      final startMs = (offset / 10000).round();
      final endMs = ((offset + duration) / 10000).round();
      out.add(WordTiming(startMs: startMs < 0 ? 0 : startMs, endMs: endMs < startMs ? startMs : endMs, text: word));
    }
    out.sort((a, b) => a.startMs.compareTo(b.startMs));
    return out;
  }

  static Future<EdgeTtsResult> synthesize({
    required String text,
    required String voice,
    int ratePercent = 0,
    int pitchHz = 0,
    bool wordBoundaries = true,
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) throw const EdgeTtsException('There is no text to read.');
    final requestId = const Uuid().v4().replaceAll('-', '');
    final url = buildUrl();
    WebSocket? ws;
    Timer? timer;
    try {
      ws = await _openSocket(url).timeout(const Duration(seconds: 15));

      final audio = BytesBuilder(copy: false);
      final words = <WordTiming>[];
      final done = Completer<void>();
      final stamp = _timestamp();

      void finish([Object? error]) {
        if (done.isCompleted) return;
        if (error != null) {
          done.completeError(error);
        } else {
          done.complete();
        }
      }

      ws.listen(
        (dynamic frame) {
          if (frame is String) {
            if (frame.contains('Path:turn.end')) {
              finish();
            } else if (frame.contains('Path:error')) {
              finish(const EdgeTtsException('Edge Neural could not synthesize this passage.'));
            } else if (frame.contains('Path:audio.metadata')) {
              // Some Edge endpoints deliver word timings as text frames.
              final sep = frame.indexOf('\r\n\r\n');
              if (sep >= 0) {
                try {
                  words.addAll(parseMetadata(frame.substring(sep + 4)));
                } catch (_) {}
              }
            }
            return;
          }
          if (frame is List<int>) {
            final bytes = Uint8List.fromList(frame);
            if (bytes.length < 2) return;
            final headerLen = (bytes[0] << 8) | bytes[1];
            final headerStart = 2;
            final headerEnd = headerStart + headerLen;
            if (headerEnd > bytes.length) return;
            final header = latin1.decode(bytes.sublist(headerStart, headerEnd), allowInvalid: true);
            if (header.contains('Path:audio.metadata')) {
              // Word timings, not audio: parse and keep them out of the MP3.
              final payload = utf8.decode(bytes.sublist(headerEnd), allowMalformed: true);
              try {
                words.addAll(parseMetadata(payload));
              } catch (_) {}
            } else if (header.contains('Path:audio') && headerEnd < bytes.length) {
              audio.add(bytes.sublist(headerEnd));
            }
          }
        },
        onError: (Object e) => finish(e),
        onDone: () {
          if (!done.isCompleted) {
            if (audio.isNotEmpty) {
              finish();
            } else {
              finish(const EdgeTtsException('The Edge Neural connection closed before audio arrived.'));
            }
          }
        },
        cancelOnError: false,
      );

      final config = jsonEncode({
        'context': {
          'synthesis': {
            'audio': {
              'metadataoptions': {
                'sentenceBoundaryEnabled': 'false',
                'wordBoundaryEnabled': wordBoundaries ? 'true' : 'false',
              },
              'outputFormat': outputFormat,
            }
          }
        }
      });
      ws.add('X-Timestamp:$stamp\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n$config');
      final ssml = buildSsml(text: clean, voice: voice, ratePercent: ratePercent, pitchHz: pitchHz);
      ws.add('X-RequestId:$requestId\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:$stamp\r\nPath:ssml\r\n\r\n$ssml');

      timer = Timer(timeout, () {
        finish(const EdgeTtsException('Edge Neural took too long to respond. Check your connection and try again.'));
      });
      await done.future;
      timer.cancel();
      if (audio.isEmpty) {
        throw const EdgeTtsException('Edge Neural returned no audio for this passage.');
      }
      words.sort((a, b) => a.startMs.compareTo(b.startMs));
      return EdgeTtsResult(audio: audio.takeBytes(), words: words);
    } on EdgeTtsException {
      rethrow;
    } on TimeoutException {
      throw const EdgeTtsException('Edge Neural timed out. Please try again.');
    } on SocketException catch (e) {
      throw EdgeTtsException('Could not reach Edge Neural (${e.message}).');
    } on HandshakeException catch (e) {
      throw EdgeTtsException('Could not make a secure connection to Edge Neural (${e.message}).');
    } on HttpException catch (e) {
      throw EdgeTtsException('Edge Neural connection failed (${e.message}).');
    } on WebSocketException catch (e) {
      throw EdgeTtsException('Edge Neural refused the connection. Check your connection and try again, or pick another voice. (${e.message})');
    } catch (e) {
      throw EdgeTtsException('Edge Neural failed: $e');
    } finally {
      timer?.cancel();
      try {
        await ws?.close();
      } catch (_) {}
    }
  }
}

/// Audio plus the word timings Edge reported for it.
class EdgeTtsResult {
  final Uint8List audio;
  final List<WordTiming> words;
  const EdgeTtsResult({required this.audio, this.words = const []});
}

class EdgeTtsException implements Exception {
  final String message;
  const EdgeTtsException(this.message);
  @override
  String toString() => message;
}
