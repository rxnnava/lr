import 'dart:io';

import '../models.dart';

/// Languages NeuTTS Mini 1 speaks, mapped from the short code stored on a
/// clone to the language name the Space expects.
const Map<String, String> kNeuttsLanguageNames = {
  'en': 'English',
  'de': 'German',
  'es': 'Spanish',
  'fr': 'French',
  'it': 'Italian',
  'ja': 'Japanese',
  'ko': 'Korean',
  'pt': 'Portuguese',
  'zh': 'Chinese',
};

/// Sample formats the NeuTTS Mini 1 Space accepts for a cloned voice.
const List<String> kNeuttsSampleExtensions = ['wav', 'mp3', 'm4a'];

/// Prefix of every cloned voice id, so a clone can always be told apart from
/// the built-in voices (arthur, nora, ...).
const String kNeuttsCloneIdPrefix = 'clone-';

/// Sample limits applied by the free NeuTTS Mini 1 Space. A clear recording
/// of one person speaking for 5 to 8 seconds works best; anything longer than
/// [kNeuttsSampleMaxSeconds] is refused.
const int kNeuttsSampleMaxSeconds = 20;
const int kNeuttsSampleMaxBytes = 20 * 1024 * 1024;

/// One voice the user cloned for NeuTTS Mini 1 from a short sample.
///
/// Athena keeps the sample audio in its own documents folder along with the
/// exact transcript and language the Space needs. The free Space forgets
/// uploaded samples after about an hour, so the sample is uploaded again
/// whenever a request finds the Space no longer has it.
class NeuttsClone {
  final String id;
  final String name;
  final String languageCode;
  final String transcript;

  /// Absolute path of the stored sample on this device.
  final String audioPath;

  /// Length of the sample in milliseconds, or 0 when it was not measured.
  final int durationMs;

  const NeuttsClone({
    required this.id,
    required this.name,
    required this.languageCode,
    required this.transcript,
    required this.audioPath,
    this.durationMs = 0,
  });

  String get languageName => kNeuttsLanguageNames[languageCode] ?? 'English';

  /// The file name inside the clone folder.
  String get fileName {
    final normalized = audioPath.replaceAll('\\', '/');
    final cut = normalized.lastIndexOf('/');
    return cut < 0 ? normalized : normalized.substring(cut + 1);
  }

  /// The extension without the dot, lower case (wav, mp3 or m4a).
  String get extension {
    final file = fileName;
    final dot = file.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.substring(dot + 1).toLowerCase();
    return kNeuttsSampleExtensions.contains(ext) ? ext : 'wav';
  }

  String get durationLabel {
    if (durationMs <= 0) return '';
    final seconds = durationMs / 1000.0;
    return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0)} s';
  }

  /// The picker entry for this clone. The language tag comes before the
  /// "Cloned" tag so the NeuTTS voice helpers and language filters read it.
  VoiceOption toVoiceOption() => VoiceOption(
        id: id,
        name: name,
        locale: languageCode,
        description: 'Your cloned NeuTTS voice. Speaks $languageName from your own sample; English clones run on NeuTTS Air, Spanish, German and French on NeuTTS Nano, and other languages on Mini 1.',
        tags: ['NeuTTS', languageName, 'Cloned'],
        engine: 'neutts',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'language': languageCode,
        'transcript': transcript,
        'file': fileName,
        'durationMs': durationMs,
      };

  /// Rebuilds a clone saved with [toJson]; its audio file lives in [folder].
  static NeuttsClone? fromJson(dynamic raw, String folder) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString().trim();
    final name = (raw['name'] ?? '').toString().trim();
    final transcript = (raw['transcript'] ?? '').toString().trim();
    final file = (raw['file'] ?? '').toString().trim();
    if (id.isEmpty || name.isEmpty || transcript.isEmpty || file.isEmpty) return null;
    if (file.contains('/') || file.contains('\\') || file.contains('..')) return null;
    var language = (raw['language'] ?? 'en').toString().trim().toLowerCase();
    if (!kNeuttsLanguageNames.containsKey(language)) language = 'en';
    final rawMs = raw['durationMs'];
    final ms = rawMs is num ? rawMs.toInt() : 0;
    final sep = Platform.pathSeparator;
    return NeuttsClone(
      id: id,
      name: name,
      languageCode: language,
      transcript: transcript,
      audioPath: '$folder$sep$file',
      durationMs: ms < 0 ? 0 : ms,
    );
  }
}
