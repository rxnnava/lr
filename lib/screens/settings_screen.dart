import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/elevenlabs_api.dart';
import '../core/scope.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/reading_controls.dart';
import '../widgets/voice_picker.dart';

const List<String> kAccentPresetNames = ['Indigo', 'Blue', 'Teal', 'Green', 'Amber', 'Orange', 'Pink', 'Purple', 'Red', 'Slate'];

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _key;
  late final TextEditingController _hfToken;
  bool _initialized = false;
  bool _showKey = false;
  bool _showHfToken = false;
  bool _elevenBusy = false;
  String? _elevenError;

  @override
  void initState() {
    super.initState();
    _key = TextEditingController();
    _hfToken = TextEditingController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final app = LumenScope.of(context).app;
      _key.text = app.elevenApiKey;
      _hfToken.text = app.hfToken;
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _hfToken.dispose();
    super.dispose();
  }

  Future<void> _loadElevenVoices({bool announce = true}) async {
    final app = LumenScope.of(context).app;
    final key = app.elevenApiKey;
    if (key.isEmpty) {
      setState(() => _elevenError = 'Paste your ElevenLabs API key first.');
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _elevenBusy = true;
      _elevenError = null;
    });
    try {
      final voices = await ElevenLabsApi.fetchVoices(key);
      if (!mounted) return;
      app.setElevenVoices(voices.map((v) => v.toMap()).toList());
      if (voices.isNotEmpty) {
        final currentValid = voices.any((v) => v.id == app.elevenVoiceId);
        final pick = voices.firstWhere((v) => v.isCallum, orElse: () => voices.first);
        if (app.elevenVoiceId.isEmpty || !currentValid) {
          app.selectElevenVoice(pick.id, pick.name);
        }
      }
      setState(() => _elevenBusy = false);
      if (announce) {
        final callum = app.callumVoice;
        messenger.showSnackBar(SnackBar(
          content: Text(callum != null ? 'Callum found in your account.' : 'Loaded ${voices.length} voices. Callum is not in this account.'),
          duration: const Duration(milliseconds: 2600),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _elevenBusy = false;
        _elevenError = e.toString();
      });
    }
  }

  void _saveKey() {
    final app = LumenScope.of(context).app;
    final key = _key.text.trim();
    FocusManager.instance.primaryFocus?.unfocus();
    app.setElevenApiKey(key);
    if (key.isEmpty) {
      app.setElevenVoices(const []);
      setState(() => _elevenError = null);
      return;
    }
    _loadElevenVoices();
  }

  void _clearKey() {
    final app = LumenScope.of(context).app;
    FocusManager.instance.primaryFocus?.unfocus();
    _key.clear();
    app.setElevenApiKey('');
    app.setElevenVoices(const []);
    setState(() {
      _elevenError = null;
      _showKey = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ElevenLabs key removed.')));
  }

  void _setTabVisible(String id, bool visible) {
    final app = LumenScope.of(context).app;
    final messenger = ScaffoldMessenger.of(context);
    final ok = app.toggleTab(id, visible);
    if (!ok) {
      messenger.showSnackBar(const SnackBar(content: Text('Keep at least one content tab visible.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = LumenScope.of(context);
    final app = scope.app;
    final c = context.lc;
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ScreenHeader(
              title: 'Settings',
              leading: canPop ? GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: () => Navigator.of(context).pop()) : null,
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 10, 16, canPop ? 36 : 128),
                children: [
                  _appearanceSection(context, app, c),
                  const SizedBox(height: 12),
                  _customisationSection(context, app, c),
                  const SizedBox(height: 12),
                  _tabsSection(context, app, c),
                  const SizedBox(height: 12),
                  _readingSection(context, app, c),
                  const SizedBox(height: 12),
                  _speechSection(context, app, c),
                  const SizedBox(height: 12),
                  _aboutSection(context, c),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(text.toUpperCase(), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.0, color: context.lc.subtext)),
    );
  }

  // ------------------------------------------------------------- Appearance
  Widget _appearanceSection(BuildContext context, AppController app, LumenColors c) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, 'Appearance'),
          Text('Theme', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text)),
          const SizedBox(height: 8),
          GlassSegmented<String>(
            values: const ['system', 'light', 'dark', 'black'],
            selected: app.themeMode,
            label: (v) => v == 'system' ? 'System' : (v == 'light' ? 'Light' : (v == 'dark' ? 'Dark' : 'Pure Black')),
            onChanged: app.setThemeMode,
          ),
          const SizedBox(height: 8),
          Text(
            app.themeMode == 'black'
                ? 'Pure Black uses a #000000 background with flat, glow-free surfaces.'
                : 'Dark mode uses a pure black background. Pure Black also removes the soft background glow.',
            style: TextStyle(fontSize: 12, height: 1.4, color: c.subtext),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: Text('Accent colour', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text))),
              if (app.accentColor != null)
                GestureDetector(
                  onTap: () => app.setAccentColor(null),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Text('Reset to default', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.accent)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var i = 0; i < kAccentPresets.length; i++)
                _accentSwatch(context, app, c, i, kAccentPresetNames[i], kAccentPresets[i]),
            ],
          ),
          const SizedBox(height: 8),
          Text('Tints buttons, highlights and the reader. Default is Indigo.', style: TextStyle(fontSize: 12, color: c.subtext)),
        ],
      ),
    );
  }

  // -------------------------------------------------------- Customisation
  Widget _customisationSection(BuildContext context, AppController app, LumenColors c) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, 'Customisation'),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Liquid Glass', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text)),
                    const SizedBox(height: 3),
                    Text(
                      app.liquidGlass
                          ? 'See-through glass on the tab bar and panels, with a refracting green and purple rim.'
                          : 'Off: flat, solid surfaces in place of the refracting glass.',
                      style: TextStyle(fontSize: 12, height: 1.4, color: c.subtext),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Switch(
                key: const ValueKey('liquid-glass-switch'),
                value: app.liquidGlass,
                onChanged: app.setLiquidGlass,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _accentSwatch(BuildContext context, AppController app, LumenColors c, int index, String name, Color color) {
    final selected = app.accentColor == null ? index == 0 : Color(app.accentColor!) == color;
    final checkColor = foregroundOn(color);
    return Semantics(
      button: true,
      selected: selected,
      label: '$name accent colour',
      child: Tooltip(
        message: name,
        child: GestureDetector(
          onTap: () => app.setAccentColor(index == 0 ? null : color),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            width: 36,
            height: 36,
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? color.withValues(alpha: 0.22) : Colors.transparent,
              border: Border.all(color: selected ? color : Colors.white.withValues(alpha: c.isDark ? 0.22 : 0.95), width: selected ? 2 : 1),
              boxShadow: selected ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.30 : 0.10), blurRadius: 10, offset: const Offset(0, 3))] : null,
            ),
            // A flat swatch of the real accent colour: no gloss, shading or
            // coloured glow, so what you pick is what you see.
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              child: selected ? Icon(Icons.check_rounded, size: 17, color: checkColor) : null,
            ),
          ),
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- Tabs
  Widget _tabsSection(BuildContext context, AppController app, LumenColors c) {
    final tabs = app.visibleTabs;
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, 'Tabs'),
          Text('Hide or reorder tabs. At least one content tab stays visible.', style: TextStyle(fontSize: 12, color: c.subtext)),
          const SizedBox(height: 6),
          for (final id in kAllTabs) _tabRow(context, app, c, id, tabs),
        ],
      ),
    );
  }

  Widget _tabRow(BuildContext context, AppController app, LumenColors c, String id, List<String> tabs) {
    final visible = tabs.contains(id);
    final pos = tabs.indexOf(id);
    final canUp = visible && pos > 0;
    final canDown = visible && pos >= 0 && pos < tabs.length - 1;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 34,
            child: Icon(tabIcon(id, selected: visible), size: 19, color: visible ? c.accent : c.subtext),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(tabLabel(id), style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: visible ? c.text : c.subtext)),
          ),
          if (visible) ...[
            _miniIcon(Icons.keyboard_arrow_up_rounded, 'Move ${tabLabel(id)} left', canUp ? () => app.moveTab(pos, -1) : null),
            _miniIcon(Icons.keyboard_arrow_down_rounded, 'Move ${tabLabel(id)} right', canDown ? () => app.moveTab(pos, 1) : null),
            const SizedBox(width: 2),
          ],
          Switch(value: visible, onChanged: (v) => _setTabVisible(id, v)),
        ],
      ),
    );
  }

  Widget _miniIcon(IconData icon, String tooltip, VoidCallback? onTap) {
    final c = context.lc;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onTap != null,
        label: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            width: 32,
            height: 36,
            child: Icon(icon, size: 22, color: onTap == null ? c.subtext.withValues(alpha: 0.3) : c.text),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------- Reading
  Widget _readingSection(BuildContext context, AppController app, LumenColors c) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, 'Reading'),
          ReadingControls(controller: app),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- Speech
  Widget _speechSection(BuildContext context, AppController app, LumenColors c) {
    final playback = LumenScope.of(context).playback;
    final callum = app.callumVoice;
    final speed = app.activeSpeed;
    final modelLabel = (ElevenLabsApi.models[app.elevenModel] ?? app.elevenModel).split(' · ').first;
    return Column(
      children: [
        GlassPanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle(context, 'Voice & speech'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _engineChip(context, 'edge', 'Edge Neural', 'Free', Icons.graphic_eq_rounded, app),
                  _engineChip(context, 'kokoro', 'Kokoro', 'Free · CPU', Icons.spa_rounded, app),
                  _engineChip(context, 'kitten', 'Kitten TTS 2', 'Free · CPU', Icons.pets_rounded, app),
                  _engineChip(context, 'supertonic', 'Supertonic 3', 'Free · CPU', Icons.bolt_rounded, app),
                  _engineChip(context, 'neutts', 'NeuTTS Mini 1', 'Free · CPU', Icons.waves_rounded, app),
                  _engineChip(context, 'neutts_nano', 'NeuTTS Nano', 'Free · GPU', Icons.language_rounded, app),
                  _engineChip(context, 'neutts_air', 'NeuTTS Air', 'Free · GPU', Icons.air_rounded, app),
                  _engineChip(context, 'neutts_2e', 'NeuTTS 2E', 'Free · GPU', Icons.theater_comedy_rounded, app),
                  _engineChip(context, 'chatterbox', 'Chatterbox Turbo', 'Free · GPU', Icons.record_voice_over_rounded, app),
                  _engineChip(context, 'device', 'On-device', 'Offline', Icons.phone_iphone_rounded, app),
                  _engineChip(context, 'eleven', 'ElevenLabs', 'Your key', Icons.vpn_key_rounded, app),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(app.activeVoiceLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
                        Text(app.activeEngineLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.subtext)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SoftButton(label: 'Change', icon: Icons.tune_rounded, onPressed: () => showVoicePicker(context, app, playback)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Text('Speed', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text))),
                  Text('${speed.toStringAsFixed(2)}×', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.accent)),
                ],
              ),
              Slider(
                value: speed.clamp(0.5, 2.0).toDouble(),
                min: 0.5,
                max: 2.0,
                divisions: 30,
                onChanged: app.setActiveSpeed,
              ),
              _pitchRow(context, app, c),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _hfTokenSection(context, app, c),
        const SizedBox(height: 12),
        _elevenSection(context, app, c, callum, modelLabel),
      ],
    );
  }

  Widget _hfTokenSection(BuildContext context, AppController app, LumenColors c) {
    final tokenSet = app.hfToken.isNotEmpty;
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.record_voice_over_rounded, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Expanded(child: Text('Chatterbox Turbo & NeuTTS GPU · optional Hugging Face token', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text))),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Kitten TTS 2, Supertonic 3, NeuTTS Mini 1, Kokoro and Edge need no token. Chatterbox Turbo, NeuTTS Air, NeuTTS Nano and NeuTTS 2E run on shared free GPUs; a free Hugging Face read token gives you your own quota. Stored only on this device and sent only to huggingface.co.',
            style: TextStyle(fontSize: 12, height: 1.4, color: c.subtext),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _hfToken,
            obscureText: !_showHfToken,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: tokenSet ? 'Token saved — paste a new one to replace it' : 'Paste a token that starts with hf_',
              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
              suffixIcon: IconButton(
                tooltip: _showHfToken ? 'Hide token' : 'Show token',
                icon: Icon(_showHfToken ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 19),
                onPressed: () => setState(() => _showHfToken = !_showHfToken),
              ),
              isDense: true,
            ),
            onSubmitted: (_) => _saveHfToken(),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            children: [
              SoftButton(label: tokenSet ? 'Replace token' : 'Save token', icon: Icons.save_outlined, onPressed: _saveHfToken),
              if (tokenSet)
                SoftButton(
                  label: 'Clear token',
                  icon: Icons.delete_outline_rounded,
                  onPressed: () {
                    app.setHfToken('');
                    _hfToken.clear();
                    setState(() => _showHfToken = false);
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _saveHfToken() {
    final app = LumenScope.of(context).app;
    final token = _hfToken.text.trim();
    if (token.isNotEmpty && !token.startsWith('hf_')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A Hugging Face token usually starts with hf_. Paste the full token and try again.')),
      );
      return;
    }
    app.setHfToken(token);
    _hfToken.text = token;
    setState(() => _showHfToken = false);
  }

  Widget _pitchRow(BuildContext context, AppController app, LumenColors c) {
    final supported = app.engineSupportsPitch;
    final level = app.pitchLevel.clamp(-1.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('Pitch', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text))),
            if (supported && level != 0)
              GestureDetector(
                onTap: () => app.setPitchLevel(0),
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Text('Reset', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.accent)),
                ),
              ),
            Text(app.pitchLabel, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: supported ? c.accent : c.subtext)),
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
            padding: const EdgeInsets.only(top: 3, bottom: 4),
            child: Text(app.pitchSupportNote, style: TextStyle(fontSize: 12, height: 1.4, color: c.subtext)),
          ),
      ],
    );
  }

  Widget _engineChip(BuildContext context, String id, String label, String badge, IconData icon, AppController app) {
    final c = context.lc;
    final active = app.engine == id;
    return Semantics(
      button: true,
      selected: active,
      label: '$label engine, $badge',
      child: GlassChip(
        selected: active,
        onTap: () => app.setEngine(id),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? c.onAccent : c.subtext),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: active ? c.onAccent : c.text)),
          ],
        ),
      ),
    );
  }

  Widget _elevenSection(BuildContext context, AppController app, LumenColors c, Map<String, String>? callum, String modelLabel) {
    final keySet = app.elevenApiKey.isNotEmpty;
    String statusTitle;
    String statusBody;
    Color tint = c.accent;
    IconData icon = Icons.info_outline_rounded;
    if (callum != null) {
      tint = c.success;
      icon = Icons.verified_rounded;
      statusTitle = 'Callum found in your account';
      statusBody = 'Pinned to the top of the ElevenLabs voice picker.';
    } else if (!keySet) {
      statusTitle = 'Callum is not bundled';
      statusBody = 'Free Callum-like voices: Edge → Ryan, Kokoro → George. Add your own key to detect Callum if it is in your account.';
    } else if (app.elevenVoices.isNotEmpty) {
      tint = c.subtext;
      icon = Icons.search_rounded;
      statusTitle = 'Callum not found in this account';
      statusBody = '${app.elevenVoices.length} voices loaded. The free Callum-like voices remain Edge → Ryan and Kokoro → George.';
    } else {
      tint = c.subtext;
      statusTitle = 'Key saved';
      statusBody = 'Tap “Save & load voices” to check your account.';
    }
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.key_rounded, size: 18, color: c.accent),
              const SizedBox(width: 8),
              Expanded(child: Text('ElevenLabs · optional', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text))),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Stored only on this device and sent only to api.elevenlabs.io.',
            style: TextStyle(fontSize: 12, color: c.subtext),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            obscureText: !_showKey,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: keySet ? 'Key saved — paste a new one to replace it' : 'Paste your ElevenLabs API key',
              prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
              suffixIcon: IconButton(
                tooltip: _showKey ? 'Hide key' : 'Show key',
                icon: Icon(_showKey ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 19),
                onPressed: () => setState(() => _showKey = !_showKey),
              ),
              isDense: true,
            ),
            onSubmitted: (_) => _saveKey(),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 9,
            runSpacing: 9,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              GradientButton(
                label: _elevenBusy ? 'Checking…' : 'Save & load voices',
                icon: Icons.cloud_download_outlined,
                compact: true,
                onPressed: _elevenBusy ? null : _saveKey,
              ),
              if (keySet)
                SoftButton(
                  label: 'Clear key',
                  icon: Icons.delete_outline_rounded,
                  onPressed: _elevenBusy ? null : _clearKey,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 16, color: tint)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(statusTitle, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.text)),
                    const SizedBox(height: 2),
                    Text(statusBody, style: TextStyle(fontSize: 12, height: 1.4, color: c.subtext)),
                  ],
                ),
              ),
            ],
          ),
          if (_elevenError != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
                  const SizedBox(width: 7),
                  Expanded(child: Text(_elevenError!, style: TextStyle(fontSize: 12.5, height: 1.4, color: c.danger))),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text('Model', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in ElevenLabsApi.models.entries)
                _modelChip(context, c, entry.key, entry.value.split(' · ').first, app.elevenModel == entry.key, () => app.setElevenModel(entry.key)),
            ],
          ),
          const SizedBox(height: 7),
          Text('Selected: $modelLabel', style: TextStyle(fontSize: 12, color: c.subtext)),
        ],
      ),
    );
  }

  Widget _modelChip(BuildContext context, LumenColors c, String id, String label, bool active, VoidCallback onTap) {
    return GlassChip(
      selected: active,
      onTap: onTap,
      radius: 10,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? c.onAccent : c.subtext)),
    );
  }

  // ------------------------------------------------------------------ About
  Widget _aboutSection(BuildContext context, LumenColors c) {
    Widget line(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 15, color: c.subtext)),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: TextStyle(fontSize: 12, height: 1.45, color: c.subtext))),
            ],
          ),
        );
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, 'About'),
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(11), color: c.accent),
                child: Icon(Icons.auto_stories_rounded, color: c.onAccent, size: 21),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Athena', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: c.text)),
                    Text('Version 1.8.0 (build 8)', style: TextStyle(fontSize: 12, color: c.subtext)),
                  ],
                ),
              ),
            ],
          ),
          line(Icons.cloud_outlined, 'Edge Neural, Kokoro, Kitten TTS 2, Supertonic 3 and NeuTTS Mini 1 are free and keyless; Chatterbox Turbo, NeuTTS Air, NeuTTS Nano and NeuTTS 2E are free with an optional Hugging Face token. Clones run automatically on Air (English), Nano (Spanish, German, French) or Mini 1 (other languages). All need internet access and depend on third-party services.'),
          line(Icons.vpn_key_outlined, 'ElevenLabs voices use your own API key and plan; Callum is never bundled or proxied.'),
          line(Icons.menu_book_outlined, 'Light novels and manga come from Atsumaru (atsu.moe), which may change or be blocked on some networks.'),
          line(Icons.offline_bolt_outlined, 'On-device speech works offline. Cloud clips are cached temporarily while you listen.'),
        ],
      ),
    );
  }
}
