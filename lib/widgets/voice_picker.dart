import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../core/app_controller.dart';
import '../core/callum_tts.dart';
import '../core/chatterbox_tts.dart';
import '../core/edge_tts.dart';
import '../core/elevenlabs_api.dart';
import '../core/kitten_tts.dart';
import '../core/kokoro_tts.dart';
import '../core/neutts_clones.dart';
import '../core/neutts_tts.dart';
import '../core/playback.dart';
import '../core/supertonic_tts.dart';
import '../core/wav_join.dart';
import '../models.dart';
import '../theme.dart';
import 'glass.dart';

Future<void> showVoicePicker(BuildContext context, AppController app, PlaybackController playback) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _VoiceSheet(app: app, playback: playback),
  );
}

class _VoiceSheet extends StatefulWidget {
  final AppController app;
  final PlaybackController playback;
  const _VoiceSheet({required this.app, required this.playback});

  @override
  State<_VoiceSheet> createState() => _VoiceSheetState();
}

class _VoiceSheetState extends State<_VoiceSheet> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  String _filter = 'All';
  List<VoiceOption>? _deviceVoices;
  bool _loadingDevice = false;
  bool _elevenLoading = false;
  bool _elevenLoaded = false;
  String? _elevenError;

  AppController get app => widget.app;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureForEngine(app.engine));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _ensureForEngine(String engine) async {
    if (engine == 'device' && _deviceVoices == null && !_loadingDevice) {
      setState(() => _loadingDevice = true);
      final voices = await widget.playback.getDeviceVoices();
      if (!mounted) return;
      setState(() {
        _deviceVoices = voices;
        _loadingDevice = false;
      });
    }
    if (engine == 'eleven' && !_elevenLoaded && !_elevenLoading && app.elevenApiKey.isNotEmpty) {
      await _fetchEleven();
    }
  }

  Future<void> _fetchEleven() async {
    if (app.elevenApiKey.isEmpty) return;
    setState(() {
      _elevenLoading = true;
      _elevenError = null;
    });
    try {
      final voices = await ElevenLabsApi.fetchVoices(app.elevenApiKey);
      if (!mounted) return;
      app.setElevenVoices(voices.map((v) => v.toMap()).toList());
      if (voices.isNotEmpty && (app.elevenVoiceId.isEmpty || !voices.any((v) => v.id == app.elevenVoiceId))) {
        final pick = voices.firstWhere((v) => v.isCallum, orElse: () => voices.first);
        app.selectElevenVoice(pick.id, pick.name);
      }
      setState(() {
        _elevenLoading = false;
        _elevenLoaded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _elevenLoading = false;
        _elevenError = e.toString();
      });
    }
  }

  void _chooseEngine(String engine) {
    app.setEngine(engine);
    setState(() => _filter = 'All');
    _ensureForEngine(engine);
  }

  bool _isNeuTts(String engine) => const ['neutts', 'neutts_nano', 'neutts_air', 'neutts_2e'].contains(engine);

  String _neuttsNote(String engine) {
    switch (engine) {
      case 'neutts_nano':
        return 'NeuTTS Nano is a multilingual open model on a free community GPU. Jo, Mateo, Greta and Juliette are its built-in English, Spanish, German and French voices. Spanish, German and French clones use Nano too; English clones use NeuTTS Air. Add a free Hugging Face token in Settings › Speech for your own GPU quota.';
      case 'neutts_air':
        return 'NeuTTS Air is the fast English voice-cloning model on a free community GPU. It has no built-in voices: record or import a 5 to 8 second sample with “Clone a voice” below and it will speak as that voice. Add a free Hugging Face token in Settings › Speech for your own GPU quota.';
      case 'neutts_2e':
        return 'NeuTTS 2E is an expressive English model on a free community GPU: four speakers (Emily, Paul, Sophie, Steven), each with seven emotions. Pick a voice below; speed is applied by the player. Add a free Hugging Face token in Settings › Speech for your own GPU quota.';
      default:
        return 'NeuTTS Mini 1 is an open model on a free Hugging Face CPU Space. Arthur and Nora are the built-in English voices; the other 18 built-in voices speak other languages, listed below. You can also clone any voice you have the right to use from a 5 to 8 second recording: Italian, Japanese, Korean, Portuguese and Chinese clones stay on Mini 1, while English clones open on NeuTTS Air and Spanish, German and French clones on NeuTTS Nano. No key is needed for Mini 1.';
    }
  }

  List<String> _filtersFor(String engine) {
    switch (engine) {
      case 'edge':
        return const ['All', 'Callum-like', 'Flagship', 'British', 'American', 'More accents'];
      case 'callum':
        return const ['All'];
      case 'kokoro':
        return const ['All', 'Callum-like', 'Top pick', 'British', 'American', 'Male', 'Female'];
      case 'kitten':
      case 'chatterbox':
        return const ['All'];
      case 'supertonic':
        return const ['All', 'Male', 'Female'];
      case 'neutts':
        return const ['All', 'English', 'German', 'Spanish', 'French', 'Italian', 'Japanese', 'Korean', 'Portuguese', 'Chinese'];
      case 'neutts_nano':
        return const ['All', 'English', 'Spanish', 'German', 'French'];
      case 'neutts_air':
        return const ['All', 'English'];
      case 'neutts_2e':
        return const ['All', 'Emily', 'Paul', 'Sophie', 'Steven'];
      case 'device':
        return const ['All', 'English', 'Male', 'Female'];
      default:
        return app.hasCallum ? const ['All', 'Callum'] : const ['All'];
    }
  }

  List<VoiceOption> _voicesFor(String engine) {
    switch (engine) {
      case 'edge':
        return EdgeTts.edgeVoices;
      case 'callum':
        return CallumTts.voices;
      case 'kokoro':
        return KokoroTts.voices;
      case 'kitten':
        return KittenTts.voices;
      case 'supertonic':
        return SupertonicTts.voices;
      case 'neutts':
        // Clones routed to Mini 1 come first, then the 20 built-in voices.
        return [
          for (final clone in app.neuttsClones.where((c) => NeuttsModels.bestForClone(c.languageCode).id == 'neutts'))
            clone.toVoiceOption(),
          ...NeuttsTts.voices,
        ];
      case 'neutts_nano':
        return [
          for (final clone in app.neuttsClones.where((c) => NeuttsModels.bestForClone(c.languageCode).id == 'neutts_nano'))
            clone.toVoiceOption(),
          ...NeuttsTts.nanoVoices,
        ];
      case 'neutts_air':
        return [
          for (final clone in app.neuttsClones.where((c) => NeuttsModels.bestForClone(c.languageCode).id == 'neutts_air'))
            clone.toVoiceOption(),
        ];
      case 'neutts_2e':
        return NeuttsTts.twoEVoices;
      case 'chatterbox':
        return ChatterboxTts.voices;
      case 'device':
        return _deviceVoices ?? const [];
      default:
        return app.elevenVoices.map((m) {
          final name = m['name'] ?? '';
          final callum = name.trim().toLowerCase() == 'callum';
          final labelBits = [m['labels'] ?? '', m['category'] ?? ''].where((s) => s.trim().isNotEmpty).join(' · ');
          final desc = (m['description'] ?? '').trim();
          return VoiceOption(
            id: m['id'] ?? '',
            name: name,
            locale: '',
            description: callum
                ? 'Callum, detected in your own ElevenLabs account. ${desc.isNotEmpty ? desc : 'ElevenLabs stock voice.'}'
                : (desc.isNotEmpty ? desc : (labelBits.isNotEmpty ? labelBits : 'Voice from your ElevenLabs account.')),
            tags: ['ElevenLabs', if (callum) 'Callum', if (labelBits.isNotEmpty) labelBits],
            callumLike: callum,
            engine: 'eleven',
          );
        }).where((v) => v.id.isNotEmpty).toList();
    }
  }

  bool _matchesFilter(VoiceOption v, String engine, String filter) {
    if (filter == 'All') return true;
    if (filter == 'Callum-like') return v.callumLike;
    if (filter == 'Callum') return v.callumLike;
    if (filter == 'English') return v.locale.toLowerCase().startsWith('en');
    if (filter == 'Male' || filter == 'Female') return v.gender.toLowerCase() == filter.toLowerCase() || v.tags.any((t) => t.toLowerCase() == filter.toLowerCase());
    return v.tags.any((t) => t.toLowerCase() == filter.toLowerCase());
  }

  bool _matchesQuery(VoiceOption v, String q) {
    if (q.isEmpty) return true;
    final hay = '${v.name} ${v.id} ${v.locale} ${v.gender} ${v.description} ${v.tags.join(' ')}'.toLowerCase();
    return hay.contains(q);
  }

  bool _isSelected(VoiceOption v, String engine) {
    switch (engine) {
      case 'edge':
        return app.edgeVoice == v.id;
      case 'callum':
        return app.callumPresetId == v.id;
      case 'kokoro':
        return app.kokoroVoice == v.id;
      case 'kitten':
        return app.kittenVoice == v.id;
      case 'supertonic':
        return app.supertonicVoice == v.id;
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        return app.neuttsVoice == v.id;
      case 'chatterbox':
        return app.chatterboxVoice == v.id;
      case 'device':
        return app.deviceVoiceName == v.id && (app.deviceVoiceLocale.isEmpty || app.deviceVoiceLocale == v.locale);
      default:
        return app.elevenVoiceId == v.id;
    }
  }

  void _select(VoiceOption v, String engine) {
    switch (engine) {
      case 'edge':
        app.selectEdgeVoice(v);
        break;
      case 'callum':
        app.selectCallumVoice(v);
        break;
      case 'kokoro':
        app.selectKokoroVoice(v);
        break;
      case 'kitten':
        app.selectKittenVoice(v);
        break;
      case 'supertonic':
        app.selectSupertonicVoice(v);
        break;
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        app.selectNeuttsVoice(v);
        break;
      case 'chatterbox':
        app.selectChatterboxVoice(v);
        break;
      case 'device':
        app.selectDeviceVoice(v.id, v.locale);
        break;
      default:
        app.selectElevenVoice(v.id, v.name);
    }
    Navigator.of(context).pop();
  }

  /// Opens the sheet that records or imports a voice sample and saves it as a
  /// cloned NeuTTS voice. A saved clone is selected straight away on the model
  /// that best speaks its language.
  Future<void> _openCloneSheet() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CloneSheet(app: app),
    );
    if (!mounted) return;
    if (added == true) setState(() => _filter = 'All');
  }

  Future<void> _confirmDeleteClone(VoiceOption v) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete cloned voice?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Text('“${v.name}” and its saved sample will be removed from this device.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.lc.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await app.removeNeuttsClone(v.id);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final h = MediaQuery.sizeOf(context).height;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedBuilder(
      animation: Listenable.merge([app, widget.playback]),
      builder: (context, _) {
        final engine = app.engine;
        final filters = _filtersFor(engine);
        final activeFilter = filters.contains(_filter) ? _filter : 'All';
        final q = _query.trim().toLowerCase();
        final voices = _voicesFor(engine).where((v) => _matchesFilter(v, engine, activeFilter) && _matchesQuery(v, q)).toList();
        return Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SizedBox(
            height: h * 0.88,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Choose a voice', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.text, letterSpacing: -0.4)),
                      ),
                      if (engine == 'eleven' && app.elevenApiKey.isNotEmpty)
                        IconButton(
                          tooltip: 'Refresh ElevenLabs voices',
                          onPressed: _elevenLoading ? null : _fetchEleven,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _engineChip('edge', 'Edge', Icons.graphic_eq_rounded, 'Free'),
                        _engineChip('callum', 'Callum-like', Icons.auto_awesome_rounded, 'Free'),
                        _engineChip('kokoro', 'Kokoro', Icons.spa_rounded, 'Free · CPU'),
                        _engineChip('kitten', 'Kitten TTS 2', Icons.pets_rounded, 'Free · CPU'),
                        _engineChip('supertonic', 'Supertonic 3', Icons.bolt_rounded, 'Free · CPU'),
                        _engineChip('neutts', 'NeuTTS Mini 1', Icons.waves_rounded, 'Free · CPU'),
                        _engineChip('neutts_nano', 'NeuTTS Nano', Icons.language_rounded, 'Free · GPU'),
                        _engineChip('neutts_air', 'NeuTTS Air', Icons.air_rounded, 'Free · GPU'),
                        _engineChip('neutts_2e', 'NeuTTS 2E', Icons.theater_comedy_rounded, 'Free · GPU'),
                        _engineChip('chatterbox', 'Chatterbox Turbo', Icons.record_voice_over_rounded, 'Free · GPU'),
                        _engineChip('device', 'On-device', Icons.phone_iphone_rounded, 'Offline'),
                        _engineChip('eleven', 'ElevenLabs', Icons.vpn_key_rounded, 'Your key'),
                      ],
                    ),
                  ),
                ),
                if (engine == 'callum')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: c.isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        'The closest free match to ElevenReader’s Callum: Edge Neural’s warm British narrator, tuned lower and slower. Callum itself is a proprietary voice and is not included.',
                        style: TextStyle(fontSize: 12.2, height: 1.4, color: c.subtext),
                      ),
                    ),
                  ),
                if (_isNeuTts(engine))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: c.isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        _neuttsNote(engine),
                        style: TextStyle(fontSize: 12.2, height: 1.4, color: c.subtext),
                      ),
                    ),
                  ),
                if (_isNeuTts(engine) && engine != 'neutts_2e')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SoftButton(label: 'Clone a voice', icon: Icons.mic_rounded, onPressed: _openCloneSheet),
                    ),
                  ),
                if (engine == 'chatterbox' && app.hfToken.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
                      decoration: BoxDecoration(
                        color: c.accent.withValues(alpha: c.isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        'Chatterbox Turbo runs on a free community GPU. Without a Hugging Face token the shared GPU quota is often used up; add a free token in Settings › Speech for your own quota, or pick Kitten TTS 2 / Supertonic 3, which run on CPU with no token.',
                        style: TextStyle(fontSize: 12.2, height: 1.4, color: c.subtext),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: _pitchCard(),
                ),
                if (engine == 'eleven' && app.elevenApiKey.isEmpty)
                  Expanded(child: _elevenSetup(context))
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    child: TextField(
                      controller: _search,
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: engine == 'device' ? 'Search installed voices' : 'Search voices, accents or styles',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        isDense: true,
                      ),
                    ),
                  ),
                  if (filters.length > 1)
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: filters.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 7),
                        itemBuilder: (_, i) {
                          final f = filters[i];
                          final active = f == activeFilter;
                          return GlassChip(
                            selected: active,
                            onTap: () => setState(() => _filter = f),
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            child: Text(f, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: active ? c.onAccent : c.subtext)),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 6),
                  Expanded(child: _listBody(engine, voices, filters)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _engineChip(String id, String label, IconData icon, String badge) {
    final c = context.lc;
    final active = app.engine == id;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GlassChip(
        selected: active,
        onTap: () => _chooseEngine(id),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: active ? c.onAccent : c.subtext),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: active ? c.onAccent : c.text)),
                Text(badge, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: active ? c.onAccent.withValues(alpha: 0.85) : c.subtext)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _pitchCard() {
    final c = context.lc;
    final supported = app.engineSupportsPitch;
    final level = app.pitchLevel.clamp(-1.0, 1.0);
    return GlassPanel(
      width: double.infinity,
      radius: 14,
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 17, color: supported ? c.accent : c.subtext),
              const SizedBox(width: 7),
              Text('Voice pitch', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text)),
              const Spacer(),
              Text(app.pitchLabel, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: supported ? c.accent : c.subtext)),
              if (supported && level != 0)
                GestureDetector(
                  onTap: () => app.setPitchLevel(0),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: Text('Reset', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accent)),
                  ),
                ),
            ],
          ),
          if (supported)
            Slider(
              value: level,
              min: -1,
              max: 1,
              divisions: 20,
              onChanged: app.setPitchLevel,
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 8),
              child: Text(app.pitchSupportNote, style: TextStyle(fontSize: 12, height: 1.35, color: c.subtext)),
            ),
        ],
      ),
    );
  }

  Widget _elevenSetup(BuildContext context) {
    final c = context.lc;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: GlassPanel(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.key_rounded, color: c.accent, size: 22),
                const SizedBox(width: 8),
                Expanded(child: Text('Use your own ElevenLabs voices', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: c.text))),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              '1. Create an API key at elevenlabs.io (Profile › API Keys).\n'
              '2. Paste it in Settings › Speech › ElevenLabs.\n'
              '3. Reopen this picker. Voices in your account appear here; if Callum is one of them it is detected and pinned to the top automatically.\n\n'
              'Your key is stored only on this device and sent only to api.elevenlabs.io. ElevenLabs usage is billed or limited by your own plan. Callum cannot be supplied as a free standalone voice, so Athena never bundles it.',
              style: TextStyle(fontSize: 13.5, height: 1.5, color: c.subtext),
            ),
            const SizedBox(height: 14),
            SoftButton(label: 'Close and add key in Settings', icon: Icons.tune_rounded, onPressed: () => Navigator.of(context).pop()),
          ],
        ),
      ),
    );
  }

  Widget _listBody(String engine, List<VoiceOption> voices, List<String> filters) {
    final c = context.lc;
    if (engine == 'eleven' && _elevenLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2.5),
            const SizedBox(height: 12),
            Text('Looking for voices in your ElevenLabs account…', style: TextStyle(fontSize: 13, color: c.subtext)),
          ],
        ),
      );
    }
    if (engine == 'eleven' && _elevenError != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: GlassPanel(
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Icon(Icons.error_outline_rounded, color: c.danger, size: 30),
              const SizedBox(height: 8),
              Text('Could not load ElevenLabs voices', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: c.text)),
              const SizedBox(height: 6),
              Text(_elevenError!, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.4, color: c.subtext)),
              const SizedBox(height: 12),
              SoftButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _fetchEleven),
            ],
          ),
        ),
      );
    }
    if (engine == 'device' && _loadingDevice) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2.5),
            const SizedBox(height: 12),
            Text('Reading voices installed on this iPhone…', style: TextStyle(fontSize: 13, color: c.subtext)),
          ],
        ),
      );
    }
    if (voices.isEmpty) {
      String msg;
      if (engine == 'device') {
        msg = 'No on-device voices were returned. Make sure English voices are downloaded in iOS Settings › Accessibility › Spoken Content › Voices.';
      } else if (engine == 'neutts_air') {
        msg = 'No English cloned voice yet. Tap “Clone a voice” above to record or import a sample; NeuTTS Air runs English clones on a fast community GPU.';
      } else if (engine == 'eleven') {
        msg = app.elevenVoices.isEmpty ? 'No voices are available in this ElevenLabs account yet.' : 'No voices matched that search or filter.';
      } else {
        msg = 'No voices matched that search or filter.';
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(msg, textAlign: TextAlign.center, style: TextStyle(fontSize: 13.5, height: 1.45, color: c.subtext)),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      itemCount: voices.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final v = voices[i];
        final selected = _isSelected(v, engine);
        return _voiceTile(context, v, engine, selected);
      },
    );
  }

  Widget _voiceTile(BuildContext context, VoiceOption v, String engine, bool selected) {
    final c = context.lc;
    final initial = v.name.trim().isEmpty ? '?' : v.name.trim()[0].toUpperCase();
    // Each voice is a clear Liquid Glass card (no frost, so the list stays
    // cheap to scroll): the lens and hairline do the work, with no painted
    // specular or sheen layers.
    return GlassPanel(
      radius: 18,
      blur: 0,
      padding: const EdgeInsets.all(12),
      color: selected ? c.accent.withValues(alpha: c.isDark ? 0.24 : 0.11) : null,
      borderColor: selected ? c.accent.withValues(alpha: 0.70) : null,
      onTap: () => _select(v, engine),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: v.callumLike ? const Color(0xFF2F87AC) : c.accent,
            ),
            child: v.callumLike ? const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 19) : Text(initial, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 17)),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(v.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: c.text)),
                    if (v.locale.isNotEmpty) GlassTag(text: v.flag, color: c.subtext),
                    if (v.callumLike) const GlassTag(text: 'Callum-like', color: Color(0xFF2A8BB5), icon: Icons.auto_awesome_rounded),
                    if (v.tags.contains('Flagship')) GlassTag(text: 'Flagship', color: c.accent, icon: Icons.bolt_rounded),
                    if (v.tags.contains('Top pick')) GlassTag(text: 'Top pick', color: const Color(0xFF1D9B7A)),
                    if (v.tags.contains('Cloned')) GlassTag(text: 'Cloned', color: c.accent, icon: Icons.mic_rounded),
                  ],
                ),
                if (v.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(v.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.3, height: 1.35, color: c.subtext)),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isNeuTts(engine) && v.tags.contains('Cloned'))
                IconButton(
                  tooltip: 'Delete cloned voice',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                  onPressed: () => _confirmDeleteClone(v),
                  icon: Icon(Icons.delete_outline_rounded, size: 20, color: c.subtext),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 22, color: selected ? c.accent : c.subtext.withValues(alpha: 0.5)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Sheet that records or imports a short sample and saves it as a cloned
/// NeuTTS Mini 1 voice. The sample is copied into the app's clone folder by
/// [AppController.addNeuttsClone]; the free Space only receives a copy when a
/// paragraph is spoken with the clone.
class _CloneSheet extends StatefulWidget {
  final AppController app;
  const _CloneSheet({required this.app});

  @override
  State<_CloneSheet> createState() => _CloneSheetState();
}

class _CloneSheetState extends State<_CloneSheet> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _transcript = TextEditingController();
  String _language = 'en';
  String? _samplePath;
  String _sampleLabel = '';
  int _sampleMs = 0;

  // The recorder is created on first use so the sheet still opens (and can be
  // tested) on platforms without a microphone plugin.
  AudioRecorder? _recorder;
  bool _recording = false;
  bool _busy = false;
  String? _error;
  int _recordedMs = 0;
  Stopwatch? _watch;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    final rec = _recorder;
    if (rec != null) {
      if (_recording) unawaited(rec.cancel());
      unawaited(rec.dispose());
    }
    _name.dispose();
    _transcript.dispose();
    super.dispose();
  }

  String _formatMs(int ms) => '${(ms / 1000).toStringAsFixed(1)} s';

  Future<void> _startRecording() async {
    if (_busy || _recording) return;
    setState(() {
      _error = null;
    });
    try {
      final rec = _recorder ??= AudioRecorder();
      final ok = await rec.hasPermission();
      if (!ok) {
        if (!mounted) return;
        setState(() => _error = 'Microphone access is off. Allow it in Settings, or import an audio file instead.');
        return;
      }
      final tmp = await getTemporaryDirectory();
      // Lossless 24 kHz mono WAV matches the reference audio the NeuTTS models
      // were trained on, so the clone keeps the speaker's real timbre and
      // detail instead of AAC artefacts.
      final path = '${tmp.path}${Platform.pathSeparator}neutts_sample_${DateTime.now().millisecondsSinceEpoch}.wav';
      await rec.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 24000,
          numChannels: 1,
        ),
        path: path,
      );
      _watch = Stopwatch()..start();
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!mounted || !_recording) return;
        final ms = _watch!.elapsedMilliseconds;
        setState(() => _recordedMs = ms);
        if (ms >= kNeuttsSampleMaxSeconds * 1000) unawaited(_stopRecording());
      });
      if (!mounted) return;
      setState(() {
        _recording = true;
        _recordedMs = 0;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _recording = false;
        _error = 'Recording could not start on this device. Import an audio file instead.';
      });
    }
  }

  Future<void> _stopRecording() async {
    if (!_recording) return;
    _tick?.cancel();
    _tick = null;
    final ms = _watch?.elapsedMilliseconds ?? _recordedMs;
    _watch?.stop();
    String? path;
    try {
      path = await _recorder?.stop();
    } catch (_) {
      path = null;
    }
    if (!mounted) return;
    setState(() {
      _recording = false;
      if (path != null && path.isNotEmpty) {
        _samplePath = path;
        _sampleMs = ms;
        _sampleLabel = 'Recording - ${_formatMs(ms)}';
        _error = null;
      } else {
        _error = 'The recording could not be saved. Try again, or import an audio file.';
      }
    });
  }

  Future<void> _importSample() async {
    if (_busy || _recording) return;
    setState(() {
      _error = null;
    });
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: 'Choose a voice sample',
        type: FileType.custom,
        allowedExtensions: kNeuttsSampleExtensions,
      );
      if (picked == null) return;
      final path = picked.path;
      if (path == null || path.isEmpty) {
        if (!mounted) return;
        setState(() => _error = 'That file could not be opened on this device.');
        return;
      }
      final file = File(path);
      final size = await file.length();
      var ms = 0;
      if (path.toLowerCase().endsWith('.wav')) {
        try {
          ms = wavDurationMs(await file.readAsBytes());
        } catch (_) {
          ms = 0;
        }
      }
      if (!mounted) return;
      if (size > kNeuttsSampleMaxBytes) {
        setState(() => _error = 'That file is larger than 20 MB. Use 5 to 8 seconds of speech.');
        return;
      }
      if (ms > kNeuttsSampleMaxSeconds * 1000) {
        setState(() => _error = 'That sample is ${(ms / 1000).round()} seconds long. Use 5 to 8 seconds of speech (at most 20).');
        return;
      }
      setState(() {
        _samplePath = path;
        _sampleMs = ms;
        _sampleLabel = ms > 0 ? '${picked.name} - ${_formatMs(ms)}' : picked.name;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Importing audio is not available on this device, or the file could not be read.');
    }
  }

  Future<void> _save() async {
    if (_busy || _recording) return;
    final path = _samplePath;
    if (path == null || path.isEmpty) {
      setState(() => _error = 'Record or import a voice sample first.');
      return;
    }
    if (_sampleMs > 0 && _sampleMs < 1000) {
      setState(() => _error = 'That sample is very short. Use 5 to 8 seconds of clear speech.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final clone = await widget.app.addNeuttsClone(
      name: _name.text,
      transcript: _transcript.text,
      languageCode: _language,
      sourcePath: path,
      durationMs: _sampleMs,
    );
    if (!mounted) return;
    if (clone == null) {
      setState(() {
        _busy = false;
        _error = widget.app.lastCloneError ?? 'The cloned voice could not be saved.';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  Widget _label(String text) {
    final c = context.lc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: c.subtext, letterSpacing: 0.1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final h = MediaQuery.sizeOf(context).height;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: h * 0.9,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Clone a voice for NeuTTS', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.text, letterSpacing: -0.4)),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _busy || _recording ? null : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GlassPanel(
                      radius: 16,
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Text(
                        'Only clone a voice you have the right to use. Record one person speaking clearly for 5 to 8 seconds (at most 20) in the language you choose, then type exactly what they say. Recordings are saved as lossless 24 kHz WAV for the cleanest match. English clones run on NeuTTS Air, Spanish, German and French clones on NeuTTS Nano (both free community GPUs); other languages run on Mini 1. Athena uploads your sample once and reuses it for about an hour, so playback stays snappy.',
                        style: TextStyle(fontSize: 12.2, height: 1.4, color: c.subtext),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _label('Voice name'),
                    TextField(
                      controller: _name,
                      enabled: !_busy && !_recording,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(hintText: 'e.g. My narrator', isDense: true),
                    ),
                    const SizedBox(height: 14),
                    _label('Language spoken in the sample'),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: [
                        for (final entry in kNeuttsLanguageNames.entries)
                          GlassChip(
                            selected: _language == entry.key,
                            onTap: _busy || _recording ? null : () => setState(() => _language = entry.key),
                            padding: const EdgeInsets.symmetric(horizontal: 11),
                            child: Text(
                              entry.value,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _language == entry.key ? c.onAccent : c.subtext),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _label('Voice sample'),
                    GlassPanel(
                      radius: 16,
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _recording ? Icons.fiber_manual_record_rounded : Icons.graphic_eq_rounded,
                                size: 20,
                                color: _recording ? const Color(0xFFE0606B) : c.accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _recording
                                      ? 'Recording ${_formatMs(_recordedMs)} of $kNeuttsSampleMaxSeconds s'
                                      : (_samplePath == null ? 'No sample yet' : _sampleLabel),
                                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              SoftButton(
                                label: _recording ? 'Stop recording' : 'Record sample',
                                icon: _recording ? Icons.stop_rounded : Icons.mic_rounded,
                                onPressed: _busy ? null : (_recording ? _stopRecording : _startRecording),
                              ),
                              SoftButton(
                                label: 'Import audio',
                                icon: Icons.folder_open_rounded,
                                onPressed: _busy || _recording ? null : _importSample,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _label('What the sample says'),
                    TextField(
                      controller: _transcript,
                      enabled: !_busy && !_recording,
                      minLines: 2,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Type exactly the words spoken in the sample.', isDense: true),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!, style: TextStyle(fontSize: 12.8, height: 1.4, color: c.danger)),
                    ],
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        SoftButton(
                          label: _busy ? 'Saving…' : 'Save voice',
                          icon: Icons.check_rounded,
                          onPressed: _busy || _recording ? null : _save,
                        ),
                        SoftButton(
                          label: 'Cancel',
                          icon: Icons.close_rounded,
                          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
