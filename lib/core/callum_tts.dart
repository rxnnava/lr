import '../models.dart';
import 'edge_tts.dart';

/// One tuned delivery of the free Callum-like narrator.
class CallumPreset {
  final String id;
  final String name;
  final String description;

  /// SSML rate adjustment in percent (negative is slower).
  final int ratePercent;

  /// SSML pitch adjustment in Hz (negative is lower).
  final int pitchHz;

  const CallumPreset({
    required this.id,
    required this.name,
    required this.description,
    required this.ratePercent,
    required this.pitchHz,
  });
}

/// Free Callum-like narrator.
///
/// ElevenReader's Callum is a proprietary ElevenLabs voice, so it cannot be
/// bundled or offered for free. The closest free match is Microsoft Edge
/// Neural's warm British male narrator [voiceId] (the same keyless Edge Read
/// Aloud service the Edge engine uses), tuned per preset with a lower pitch
/// and a slower, more relaxed pace to sit close to Callum's grounded,
/// unhurried reading style. Word boundaries come from the same service, so the
/// reader highlight stays word-synced.
class CallumTts {
  static const String voiceId = 'en-GB-RyanNeural';

  static const presets = <CallumPreset>[
    CallumPreset(
      id: 'warm',
      name: 'Warm Narrator',
      description: 'Warm British storyteller, pitched slightly lower and read at a relaxed pace: the closest free match to Callum for everyday reading.',
      ratePercent: -7,
      pitchHz: -8,
    ),
    CallumPreset(
      id: 'deep',
      name: 'Deep Narrator',
      description: 'Lower and slower with a fuller, calmer delivery, for long-form fiction and history.',
      ratePercent: -12,
      pitchHz: -16,
    ),
    CallumPreset(
      id: 'calm',
      name: 'Calm Narrator',
      description: 'Soft, unhurried and gentle: the same voice eased right down for late-night reading.',
      ratePercent: -16,
      pitchHz: -5,
    ),
  ];

  static CallumPreset presetById(String id) => presets.firstWhere((p) => p.id == id, orElse: () => presets.first);

  static final List<VoiceOption> voices = [
    for (final p in presets)
      VoiceOption(
        id: p.id,
        name: p.name,
        locale: 'en-GB',
        gender: 'Male',
        description: p.description,
        tags: const ['Callum-like', 'British', 'Narrator', 'Male'],
        callumLike: true,
        engine: 'callum',
      ),
  ];

  /// SSML the Edge Read Aloud service receives for [text] spoken with [preset].
  static String buildSsml(String text, CallumPreset preset) => EdgeTts.buildSsml(
        text: text,
        voice: voiceId,
        ratePercent: preset.ratePercent,
        pitchHz: preset.pitchHz,
      );
}
