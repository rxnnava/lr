import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// One audio clip returned by a Gradio speech Space.
class GradioAudio {
  final Uint8List bytes;
  final String message;
  const GradioAudio(this.bytes, {this.message = ''});
}

class GradioTtsException implements Exception {
  final String message;
  const GradioTtsException(this.message);
  @override
  String toString() => message;
}

/// The complete payload of a Gradio call, before a file is downloaded.
class GradioCallResult {
  final List<dynamic> data;
  final String message;
  const GradioCallResult(this.data, {this.message = ''});
}

/// Shared client for the public Hugging Face Gradio speech Spaces used by the
/// free cloud engines. Gradio's call API is a POST that returns an event id
/// followed by a Server-Sent Events stream that ends with the generated file.
class GradioSpace {
  /// Runs a Gradio call and returns the raw `complete` payload. Used for
  /// endpoints that return plain values instead of an audio file (such as
  /// NeuTTS Nano's default-reference lookup).
  static Future<GradioCallResult> call({
    required String baseUrl,
    required String apiName,
    required List<dynamic> data,
    required String label,
    bool freeGpu = false,
    String? token,
    /// Optional hook for streamed events (NeuTTS sends a growing feed while it
    /// speaks). Exceptions from it are ignored so a listener can never break a
    /// synthesis request.
    void Function(String event, dynamic decoded)? onEvent,
    Duration timeout = const Duration(seconds: 150),
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    final own = client == null;
    final tok = (token != null && token.trim().isNotEmpty) ? token.trim() : null;
    try {
      final start = await c
          .post(
            Uri.parse('$baseUrl/gradio_api/call/$apiName'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              if (tok != null) 'Authorization': 'Bearer $tok',
            },
            body: jsonEncode({'data': data}),
          )
          .timeout(const Duration(seconds: 30));
      if (start.statusCode != 200) {
        throw GradioTtsException(_friendlyStatus(label, start.statusCode, hasToken: tok != null));
      }
      final startJson = jsonDecode(start.body);
      final eventId = startJson is Map ? startJson['event_id']?.toString() : null;
      if (eventId == null || eventId.isEmpty) {
        throw GradioTtsException('$label did not accept the request. The free Space may be busy — try again shortly.');
      }

      final result = await c
          .get(
            Uri.parse('$baseUrl/gradio_api/call/$apiName/$eventId'),
            headers: {
              'Accept': 'text/event-stream',
              if (tok != null) 'Authorization': 'Bearer $tok',
            },
          )
          .timeout(timeout);
      if (result.statusCode != 200) {
        throw GradioTtsException(_friendlyStatus(label, result.statusCode, hasToken: tok != null));
      }

      String? event;
      List<dynamic>? complete;
      String? errorMessage;
      final messages = <String>[];
      for (final line in const LineSplitter().convert(result.body)) {
        if (line.startsWith('event:')) {
          event = line.substring(6).trim();
          continue;
        }
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (event == 'error') {
          errorMessage = _errorText(payload);
          break;
        }
        if (payload.isEmpty || payload == 'null') continue;
        dynamic decoded;
        try {
          decoded = jsonDecode(payload);
        } catch (_) {
          continue;
        }
        if (decoded is Map && decoded['error'] != null) {
          errorMessage = decoded['error'].toString();
          break;
        }
        if (onEvent != null) {
          try {
            onEvent(event ?? '', decoded);
          } catch (_) {}
        }
        if (event == 'complete' && decoded is List) {
          for (final item in decoded) {
            if (item is String && item.trim().isNotEmpty) messages.add(item.trim());
          }
          complete = decoded;
          break;
        }
      }
      if (complete == null) {
        if (errorMessage != null) {
          throw GradioTtsException(_quotaOrError(label, errorMessage, freeGpu: freeGpu, hasToken: tok != null));
        }
        final tail = messages.isNotEmpty ? ' ${messages.last}' : '';
        throw GradioTtsException('$label returned no audio.$tail The free Space may be busy — please try again.');
      }
      return GradioCallResult(complete, message: messages.join(' '));
    } on GradioTtsException {
      rethrow;
    } on TimeoutException {
      throw GradioTtsException('$label is taking too long. The free community server may be busy — try a shorter passage, another voice or Edge Neural.');
    } on http.ClientException catch (e) {
      throw GradioTtsException('Could not reach $label (${e.message}). Check your connection and try again.');
    } catch (e) {
      throw GradioTtsException('$label failed: $e');
    } finally {
      if (own) c.close();
    }
  }

  static Future<GradioAudio> run({
    required String baseUrl,
    required String apiName,
    required List<dynamic> data,
    required String label,
    bool freeGpu = false,
    String? token,
    void Function(String event, dynamic decoded)? onEvent,
    Duration timeout = const Duration(seconds: 150),
    Duration downloadTimeout = const Duration(seconds: 60),
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    final own = client == null;
    final tok = (token != null && token.trim().isNotEmpty) ? token.trim() : null;
    try {
      final res = await call(
        baseUrl: baseUrl,
        apiName: apiName,
        data: data,
        label: label,
        freeGpu: freeGpu,
        token: tok,
        onEvent: onEvent,
        timeout: timeout,
        client: c,
      );
      final fileUrl = _findFileUrl(res.data);
      if (fileUrl == null) {
        final tail = res.message.isNotEmpty ? ' ${res.message}' : '';
        throw GradioTtsException('$label returned no audio.$tail The free Space may be busy — please try again.');
      }
      final uri = Uri.parse(fileUrl);
      final baseHost = Uri.parse(baseUrl).host;
      if (uri.scheme != 'https' || (uri.host != baseHost && !uri.host.endsWith('.hf.space') && !uri.host.endsWith('.huggingface.co'))) {
        throw GradioTtsException('$label returned an unexpected audio address.');
      }
      final audio = await c.get(uri, headers: {if (tok != null) 'Authorization': 'Bearer $tok'}).timeout(downloadTimeout);
      if (audio.statusCode != 200 || audio.bodyBytes.isEmpty) {
        throw GradioTtsException('Could not download the $label audio.');
      }
      return GradioAudio(audio.bodyBytes, message: res.message);
    } on GradioTtsException {
      rethrow;
    } on TimeoutException {
      throw GradioTtsException('$label is taking too long. The free community server may be busy — try a shorter passage, another voice or Edge Neural.');
    } on http.ClientException catch (e) {
      throw GradioTtsException('Could not reach $label (${e.message}). Check your connection and try again.');
    } catch (e) {
      throw GradioTtsException('$label failed: $e');
    } finally {
      if (own) c.close();
    }
  }

  /// Uploads [bytes] to a Gradio Space and returns the server file path that
  /// a FileData input can reference (for example a cloned voice sample).
  /// Gradio's upload route takes one or more `files` parts and answers with a
  /// JSON list of stored paths.
  static Future<String> uploadFile({
    required String baseUrl,
    required Uint8List bytes,
    required String filename,
    required String label,
    String? token,
    Duration timeout = const Duration(seconds: 60),
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    final own = client == null;
    final tok = (token != null && token.trim().isNotEmpty) ? token.trim() : null;
    try {
      final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/gradio_api/upload'));
      request.headers['Accept'] = 'application/json';
      if (tok != null) request.headers['Authorization'] = 'Bearer $tok';
      request.files.add(http.MultipartFile.fromBytes('files', bytes, filename: filename));
      final streamed = await c.send(request).timeout(timeout);
      final response = await http.Response.fromStream(streamed).timeout(timeout);
      if (response.statusCode != 200) {
        throw GradioTtsException(_friendlyStatus(label, response.statusCode, hasToken: tok != null));
      }
      dynamic decoded;
      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        throw GradioTtsException('$label did not accept the voice sample (unexpected upload response).');
      }
      final path = _uploadedPath(decoded);
      if (path == null) {
        throw GradioTtsException('$label did not accept the voice sample. Try again in a moment.');
      }
      return path;
    } on GradioTtsException {
      rethrow;
    } on TimeoutException {
      throw GradioTtsException('$label took too long to receive the voice sample. Check your connection and try again.');
    } on http.ClientException catch (e) {
      throw GradioTtsException('Could not reach $label (${e.message}). Check your connection and try again.');
    } catch (e) {
      throw GradioTtsException('$label could not upload the voice sample: $e');
    } finally {
      if (own) c.close();
    }
  }

  static String? _uploadedPath(dynamic decoded) {
    if (decoded is String && decoded.trim().isNotEmpty) return decoded.trim();
    if (decoded is List) {
      for (final item in decoded) {
        final p = _uploadedPath(item);
        if (p != null) return p;
      }
    } else if (decoded is Map) {
      for (final key in const ['path', 'name', 'file']) {
        final v = decoded[key];
        if (v is String && v.trim().isNotEmpty) return v.trim();
      }
    }
    return null;
  }

  static String _errorText(String payload) {
    if (payload.isEmpty || payload == 'null') return '';
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map && decoded['error'] != null) return decoded['error'].toString();
      if (decoded is String) return decoded;
      if (decoded is Map) return decoded.toString();
    } catch (_) {}
    return payload;
  }

  static String _quotaOrError(String label, String msg, {required bool freeGpu, required bool hasToken}) {
    final low = msg.toLowerCase();
    final quota = msg.trim().isEmpty
        ? freeGpu
        : low.contains('quota') || low.contains('zerogpu') || low.contains('runs limit') || low.contains('authenticate with a hugging face token');
    if (quota) {
      if (freeGpu && !hasToken) {
        return '$label is a free GPU voice, and this network has no anonymous GPU quota left right now. Add a free Hugging Face token in Settings › Speech to use your own quota, or choose Kitten TTS 2 / Supertonic 3, which run on CPU without a token.';
      }
      if (freeGpu) {
        return '$label is out of GPU quota for now, even with your Hugging Face token. Try again later, or choose an on-device, Edge or CPU voice.';
      }
      return '$label is out of free server quota right now. Try again shortly or choose another voice.';
    }
    // The Space explains voice-sample and transcript problems in plain
    // language ("The voice sample is 24 seconds long...", "This looks like
    // German, but the language is English..."); pass those through instead of
    // wrapping them as a synthesis failure.
    if (low.contains('voice sample') || low.contains('transcript') || low.startsWith('this looks like ')) {
      return msg.length > 260 ? '${msg.substring(0, 260)}…' : msg;
    }
    final short = msg.length > 220 ? '${msg.substring(0, 220)}…' : msg;
    return '$label could not synthesize that passage: $short';
  }

  static String _friendlyStatus(String label, int code, {required bool hasToken}) {
    if (code == 401 || code == 403) {
      return hasToken
          ? '$label rejected the Hugging Face token. Check it in Settings › Speech.'
          : '$label refused the request (HTTP $code).';
    }
    if (code == 429) return 'The free $label Space is rate-limiting requests right now. Wait a moment and try again.';
    if (code == 503) return 'The free $label Space is waking up or busy. Try again in a few seconds.';
    return '$label is unavailable right now (HTTP $code). Try again shortly or switch to Edge Neural.';
  }

  static String? _findFileUrl(dynamic value) {
    if (value is Map) {
      final url = value['url'];
      if (url is String && url.startsWith('http') && (value.containsKey('path') || value.containsKey('meta') || value['orig_name'] != null)) {
        return url;
      }
      for (final v in value.values) {
        final f = _findFileUrl(v);
        if (f != null) return f;
      }
    } else if (value is List) {
      for (final v in value) {
        final f = _findFileUrl(v);
        if (f != null) return f;
      }
    }
    return null;
  }
}

/// Splits [text] into pieces no longer than [maxChars], preferring sentence
/// boundaries and never cutting inside a word. Used for the Spaces that cap
/// how much text one request may carry.
List<String> splitForTts(String text, int maxChars) {
  final clean = text.trim();
  if (clean.isEmpty) return const [];
  final limit = maxChars < 20 ? 20 : maxChars;
  if (clean.length <= limit) return [clean];
  final sentences = clean.split(RegExp(r'(?<=[.!?…])\s+'));
  final pieces = <String>[];
  final buf = StringBuffer();
  void flush() {
    final s = buf.toString().trim();
    if (s.isNotEmpty) pieces.add(s);
    buf.clear();
  }

  void addWords(String sentence) {
    for (final raw in sentence.split(RegExp(r'\s+'))) {
      var w = raw;
      while (w.length > limit) {
        flush();
        pieces.add(w.substring(0, limit));
        w = w.substring(limit);
      }
      if (w.isEmpty) continue;
      if (buf.isEmpty) {
        buf.write(w);
      } else if (buf.length + 1 + w.length <= limit) {
        buf.write(' ');
        buf.write(w);
      } else {
        flush();
        buf.write(w);
      }
    }
  }

  for (final sentence in sentences) {
    final s = sentence.trim();
    if (s.isEmpty) continue;
    if (s.length > limit) {
      addWords(s);
      flush();
    } else if (buf.isEmpty) {
      buf.write(s);
    } else if (buf.length + 1 + s.length <= limit) {
      buf.write(' ');
      buf.write(s);
    } else {
      flush();
      buf.write(s);
    }
  }
  flush();
  return pieces;
}
