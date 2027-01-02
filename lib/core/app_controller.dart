import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models.dart';
import 'epub.dart';
import 'neutts_clones.dart';
import 'neutts_tts.dart';
import 'pronunciation.dart';

const List<String> kAllTabs = ['home', 'library', 'web', 'atsu', 'settings'];

String tabLabel(String id) {
  switch (id) {
    case 'home':
      return 'Home';
    case 'library':
      return 'Library';
    case 'web':
      return 'Web';
    case 'atsu':
      return 'Atsu';
    default:
      return 'Settings';
  }
}

IconData tabIcon(String id, {bool selected = false}) {
  switch (id) {
    case 'home':
      return selected ? Icons.auto_awesome_rounded : Icons.auto_awesome_outlined;
    case 'library':
      return selected ? Icons.collections_bookmark_rounded : Icons.collections_bookmark_outlined;
    case 'web':
      return selected ? Icons.public_rounded : Icons.public_outlined;
    case 'atsu':
      return selected ? Icons.menu_book_rounded : Icons.menu_book_outlined;
    default:
      return selected ? Icons.tune_rounded : Icons.tune_outlined;
  }
}

class AppController extends ChangeNotifier {
  SharedPreferences? _prefs;
  Timer? _bookSaveTimer;

  // App-wide appearance
  String themeMode = 'system'; // system | light | dark | black (Pure Black)
  int? accentColor; // ARGB override, null = default indigo

  // Liquid Glass on the tab bar and panels (Settings > Customisation). Off
  // swaps every glass surface for a flat, solid one.
  bool liquidGlass = true;

  // Reading defaults / live reader appearance
  String readerTheme = 'auto';
  String fontId = 'newsreader';
  double fontSize = 19;
  double lineHeight = 1.65;
  double horizontalMargin = 24;
  bool justify = false;
  bool boldText = false;
  bool autoScroll = true;
  int? readerTextColor; // ARGB override, null = palette text
  bool readerTextColorCustom = false;

  // Navigation
  List<String> visibleTabs = List.of(kAllTabs);

  // Speech
  String engine = 'edge'; // edge | callum | kokoro | kitten | supertonic | neutts | neutts_nano | neutts_air | neutts_2e | chatterbox | device | eleven

  /// Every NeuTTS engine shares the cloned-voice library and the Cloud speed.
  static const List<String> neuTtsEngines = ['neutts', 'neutts_nano', 'neutts_air', 'neutts_2e'];

  static const List<String> allEngines = [
    'edge',
    'callum',
    'kokoro',
    'kitten',
    'supertonic',
    'neutts',
    'neutts_nano',
    'neutts_air',
    'neutts_2e',
    'chatterbox',
    'device',
    'eleven',
  ];
  String edgeVoice = 'en-GB-RyanNeural';
  String edgeVoiceName = 'Ryan';
  int edgeRatePercent = 0;
  int edgePitchHz = 0; // -50..+50, Edge Neural SSML prosody pitch
  String kokoroVoice = 'bm_george';
  String kokoroVoiceName = 'George';
  double kokoroSpeed = 1.0;
  String deviceVoiceName = '';
  String deviceVoiceLocale = '';
  double deviceRate = 0.5;
  double devicePitch = 1.0;
  double elevenSpeed = 1.0;
  String elevenApiKey = '';
  String elevenModel = 'eleven_multilingual_v2';
  String elevenVoiceId = '';
  String elevenVoiceName = '';
  List<Map<String, String>> elevenVoices = [];
  String kittenVoice = 'henry_en';
  String kittenVoiceName = 'Henry';
  String supertonicVoice = 'M1';
  String supertonicVoiceName = 'Male 1';
  String chatterboxVoice = 'turbo';
  String chatterboxVoiceName = 'Turbo';
  String neuttsVoice = 'arthur';
  String neuttsVoiceName = 'Arthur';
  // Voices the user cloned for NeuTTS from their own recordings. The metadata
  // and transcript live in prefs, each sample in the app documents folder
  // (neutts_clones/<id>.<ext>). Each clone is routed to Air, Nano or Mini 1
  // according to its language.
  List<NeuttsClone> neuttsClones = [];
  // Written word -> respelling sent to the voice (e.g. "read" -> "red").
  // Highlighting and progress always stay on the written text.
  Pronunciations pronunciations = {};
  // Free Callum-like narrator (Edge Neural's warm British voice, tuned). The
  // ElevenLabs Callum voice found in the user's own account is `callumVoice`.
  String callumPresetId = 'warm';
  String callumPresetName = 'Warm Narrator';
  // Playback speed for the free engines that have no speed parameter
  // (Kitten, Supertonic 3, Chatterbox Turbo, Callum-like); applied by the player.
  double cloudSpeed = 1.0;
  // Optional free Hugging Face token, used for the GPU quota of Chatterbox
  // Turbo and the ZeroGPU NeuTTS models (Air, Nano and 2E).
  String hfToken = '';

  // Content
  final Map<String, Book> _books = {};

  AppController();

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    _prefs = p;
    themeMode = _oneOf(p.getString('lumen.v2.themeMode'), ['system', 'light', 'dark', 'black'], 'system');
    accentColor = p.getInt('lumen.v2.accentColor');
    liquidGlass = p.getBool('lumen.v2.liquidGlass') ?? true;
    readerTheme = _oneOf(
      p.getString('lumen.v2.readerTheme'),
      ReaderThemeIds.all,
      'auto',
    );
    fontId = _oneOf(p.getString('lumen.v2.fontId'), ['newsreader', 'newyork', 'system', 'georgia', 'palatino', 'menlo'], 'newsreader');
    fontSize = (p.getDouble('lumen.v2.fontSize') ?? 19).clamp(13.0, 34.0);
    lineHeight = (p.getDouble('lumen.v2.lineHeight') ?? 1.65).clamp(1.2, 2.4);
    horizontalMargin = (p.getDouble('lumen.v2.horizontalMargin') ?? 24).clamp(10.0, 56.0);
    justify = p.getBool('lumen.v2.justify') ?? false;
    boldText = p.getBool('lumen.v2.boldText') ?? false;
    autoScroll = p.getBool('lumen.v2.autoScroll') ?? true;
    final color = p.getInt('lumen.v2.readerTextColor');
    readerTextColor = color;
    readerTextColorCustom = p.getBool('lumen.v2.readerTextColorCustom') ?? false;

    final savedTabs = p.getStringList('lumen.v2.visibleTabs');
    if (savedTabs != null && savedTabs.isNotEmpty) {
      final clean = <String>[];
      for (final id in savedTabs) {
        if (kAllTabs.contains(id) && !clean.contains(id)) clean.add(id);
      }
      if (clean.isNotEmpty) visibleTabs = clean;
    }
    if (!visibleTabs.contains('home') && !visibleTabs.contains('library') && !visibleTabs.contains('web') && !visibleTabs.contains('atsu')) {
      visibleTabs = List.of(kAllTabs);
    }

    engine = _oneOf(p.getString('lumen.v2.engine'), allEngines, 'edge');
    edgeVoice = p.getString('lumen.v2.edgeVoice') ?? 'en-GB-RyanNeural';
    edgeVoiceName = p.getString('lumen.v2.edgeVoiceName') ?? 'Ryan';
    edgeRatePercent = (p.getInt('lumen.v2.edgeRatePercent') ?? 0).clamp(-50, 100);
    edgePitchHz = (p.getInt('lumen.v2.edgePitchHz') ?? 0).clamp(-50, 50);
    callumPresetId = p.getString('lumen.v2.callumVoice') ?? 'warm';
    callumPresetName = p.getString('lumen.v2.callumVoiceName') ?? 'Warm Narrator';
    kokoroVoice = p.getString('lumen.v2.kokoroVoice') ?? 'bm_george';
    kokoroVoiceName = p.getString('lumen.v2.kokoroVoiceName') ?? 'George';
    kokoroSpeed = (p.getDouble('lumen.v2.kokoroSpeed') ?? 1.0).clamp(0.5, 2.0);
    deviceVoiceName = p.getString('lumen.v2.deviceVoiceName') ?? '';
    deviceVoiceLocale = p.getString('lumen.v2.deviceVoiceLocale') ?? '';
    deviceRate = (p.getDouble('lumen.v2.deviceRate') ?? 0.5).clamp(0.1, 1.0);
    devicePitch = (p.getDouble('lumen.v2.devicePitch') ?? 1.0).clamp(0.5, 2.0);
    elevenSpeed = (p.getDouble('lumen.v2.elevenSpeed') ?? 1.0).clamp(0.5, 2.0);
    elevenApiKey = p.getString('lumen.v2.elevenApiKey') ?? '';
    elevenModel = _oneOf(
      p.getString('lumen.v2.elevenModel'),
      ['eleven_multilingual_v2', 'eleven_flash_v2_5', 'eleven_turbo_v2_5', 'eleven_v3'],
      'eleven_multilingual_v2',
    );
    elevenVoiceId = p.getString('lumen.v2.elevenVoiceId') ?? '';
    elevenVoiceName = p.getString('lumen.v2.elevenVoiceName') ?? '';
    try {
      final raw = p.getString('lumen.v2.elevenVoices');
      if (raw != null) {
        elevenVoices = (jsonDecode(raw) as List)
            .whereType<Map>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v.toString())))
            .toList();
      }
    } catch (_) {
      elevenVoices = [];
    }
    kittenVoice = p.getString('lumen.v2.kittenVoice') ?? 'henry_en';
    kittenVoiceName = p.getString('lumen.v2.kittenVoiceName') ?? 'Henry';
    supertonicVoice = p.getString('lumen.v2.supertonicVoice') ?? 'M1';
    supertonicVoiceName = p.getString('lumen.v2.supertonicVoiceName') ?? 'Male 1';
    chatterboxVoice = p.getString('lumen.v2.chatterboxVoice') ?? 'turbo';
    chatterboxVoiceName = p.getString('lumen.v2.chatterboxVoiceName') ?? 'Turbo';
    neuttsVoice = p.getString('lumen.v2.neuttsVoice') ?? 'arthur';
    neuttsVoiceName = p.getString('lumen.v2.neuttsVoiceName') ?? 'Arthur';
    neuttsClones = [];
    try {
      final rawClones = p.getString('lumen.v2.neuttsClones');
      if (rawClones != null && rawClones.trim().isNotEmpty) {
        final dir = await _neuttsCloneDir();
        if (dir != null) {
          for (final item in (jsonDecode(rawClones) as List)) {
            final c = NeuttsClone.fromJson(item, dir.path);
            // A clone whose sample file has gone is dropped from the list.
            if (c != null && File(c.audioPath).existsSync() && !neuttsClones.any((x) => x.id == c.id)) {
              neuttsClones.add(c);
            }
          }
        }
      }
    } catch (_) {
      // A corrupt clone list should never prevent the app from opening.
    }
    if (neuttsVoice.startsWith(kNeuttsCloneIdPrefix)) {
      final selected = neuttsClones.where((c) => c.id == neuttsVoice).toList();
      if (selected.isEmpty) {
        neuttsVoice = 'arthur';
        neuttsVoiceName = 'Arthur';
        _prefs?.setString('lumen.v2.neuttsVoice', neuttsVoice);
        _prefs?.setString('lumen.v2.neuttsVoiceName', neuttsVoiceName);
      } else {
        final active = selected.first;
        neuttsVoiceName = active.name;
        // Old versions kept every clone on Mini 1; follow the model that now
        // speaks this clone's language so the saved selection keeps working.
        if (neuTtsEngines.contains(engine)) {
          final backend = NeuttsModels.bestForClone(active.languageCode).id;
          if (engine != backend) {
            engine = backend;
            _prefs?.setString('lumen.v2.engine', engine);
          }
        }
      }
    }
    // Air only speaks English clones. If the saved selection was a clone that
    // has since gone and Air has no other English clone, fall back to Mini 1
    // (with Arthur) instead of an empty Air picker.
    if (engine == 'neutts_air' && !neuttsClones.any((c) => c.languageCode == 'en')) {
      engine = 'neutts';
      _prefs?.setString('lumen.v2.engine', engine);
      if (!NeuttsTts.voices.any((v) => v.id == neuttsVoice)) {
        neuttsVoice = 'arthur';
        neuttsVoiceName = 'Arthur';
        _prefs?.setString('lumen.v2.neuttsVoice', neuttsVoice);
        _prefs?.setString('lumen.v2.neuttsVoiceName', neuttsVoiceName);
      }
    }
    if (neuTtsEngines.contains(engine)) _ensureNeuTtsVoiceFor(engine);
    pronunciations = {};
    try {
      final rawPron = p.getString('lumen.v2.pronunciations');
      if (rawPron != null) {
        final decoded = jsonDecode(rawPron);
        if (decoded is Map) {
          pronunciations = normalizePronunciations(decoded.map((k, v) => MapEntry(k.toString(), v.toString())));
        }
      }
    } catch (_) {
      pronunciations = {};
    }
    cloudSpeed = (p.getDouble('lumen.v2.cloudSpeed') ?? 1.0).clamp(0.5, 2.0);
    hfToken = p.getString('lumen.v2.hfToken') ?? '';

    _books.clear();
    try {
      final raw = p.getString('lumen.v2.books');
      if (raw != null) {
        for (final item in (jsonDecode(raw) as List)) {
          if (item is Map) {
            final b = Book.fromJson(Map<String, dynamic>.from(item));
            if (b.id.isNotEmpty) _books[b.id] = b;
          }
        }
      }
    } catch (_) {
      // A corrupt old cache should never prevent the app from opening.
    }
    notifyListeners();
  }

  String _oneOf(String? value, List<String> allowed, String fallback) =>
      value != null && allowed.contains(value) ? value : fallback;

  // ---------------------------------------------------------------- appearance
  void setThemeMode(String value) {
    if (!['system', 'light', 'dark', 'black'].contains(value) || themeMode == value) return;
    themeMode = value;
    _prefs?.setString('lumen.v2.themeMode', value);
    notifyListeners();
  }

  /// Turns Liquid Glass (the refracting, see-through tab bar and panels) on or
  /// off. Persisted so the choice survives restarts.
  void setLiquidGlass(bool enabled) {
    if (liquidGlass == enabled) return;
    liquidGlass = enabled;
    _prefs?.setBool('lumen.v2.liquidGlass', enabled);
    notifyListeners();
  }

  /// Sets the app accent colour; null restores the default indigo.
  void setAccentColor(Color? color) {
    final value = color?.toARGB32();
    if (accentColor == value) return;
    accentColor = value;
    if (value == null) {
      _prefs?.remove('lumen.v2.accentColor');
    } else {
      _prefs?.setInt('lumen.v2.accentColor', value);
    }
    notifyListeners();
  }

  Color? get accentColorValue => accentColor == null ? null : Color(accentColor!);

  ThemeMode get materialThemeMode {
    switch (themeMode) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
      case 'black':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  void setReaderTheme(String id) {
    if (readerTheme == id) return;
    readerTheme = id;
    _prefs?.setString('lumen.v2.readerTheme', id);
    notifyListeners();
  }

  static const allowedFontIds = ['newsreader', 'newyork', 'system', 'georgia', 'palatino', 'menlo'];

  void setFont(String id) {
    if (!allowedFontIds.contains(id)) return;
    fontId = id;
    _prefs?.setString('lumen.v2.fontId', id);
    notifyListeners();
  }

  void setFontSize(double v) {
    fontSize = v.clamp(13.0, 34.0);
    _prefs?.setDouble('lumen.v2.fontSize', fontSize);
    notifyListeners();
  }

  void setLineHeight(double v) {
    lineHeight = v.clamp(1.2, 2.4);
    _prefs?.setDouble('lumen.v2.lineHeight', lineHeight);
    notifyListeners();
  }

  void setHorizontalMargin(double v) {
    horizontalMargin = v.clamp(10.0, 56.0);
    _prefs?.setDouble('lumen.v2.horizontalMargin', horizontalMargin);
    notifyListeners();
  }

  void setJustify(bool v) {
    justify = v;
    _prefs?.setBool('lumen.v2.justify', v);
    notifyListeners();
  }

  void setBoldText(bool v) {
    boldText = v;
    _prefs?.setBool('lumen.v2.boldText', v);
    notifyListeners();
  }

  void setAutoScroll(bool v) {
    autoScroll = v;
    _prefs?.setBool('lumen.v2.autoScroll', v);
    notifyListeners();
  }

  void setReaderTextColor(int? color, {bool custom = false}) {
    readerTextColor = color;
    readerTextColorCustom = custom;
    if (color == null) {
      _prefs?.remove('lumen.v2.readerTextColor');
    } else {
      _prefs?.setInt('lumen.v2.readerTextColor', color);
    }
    _prefs?.setBool('lumen.v2.readerTextColorCustom', custom);
    notifyListeners();
  }

  // ---------------------------------------------------------------- navigation
  void moveTab(int from, int delta) {
    final to = from + delta;
    if (from < 0 || from >= visibleTabs.length || to < 0 || to >= visibleTabs.length) return;
    final item = visibleTabs.removeAt(from);
    visibleTabs.insert(to, item);
    _prefs?.setStringList('lumen.v2.visibleTabs', visibleTabs);
    notifyListeners();
  }

  /// Returns false when hiding this tab would leave no content tabs visible.
  bool toggleTab(String id, bool visible) {
    if (visible) {
      if (!visibleTabs.contains(id)) {
        // Insert settings-related tabs before Settings so Settings stays last when present.
        final insertAt = id == 'settings' ? visibleTabs.length : (visibleTabs.contains('settings') ? visibleTabs.indexOf('settings') : visibleTabs.length);
        visibleTabs.insert(insertAt, id);
      }
    } else {
      final remaining = visibleTabs.where((t) => t != id).toList();
      final hasContent = remaining.any((t) => t != 'settings');
      if (!hasContent) return false;
      visibleTabs.remove(id);
    }
    _prefs?.setStringList('lumen.v2.visibleTabs', visibleTabs);
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------- speech
  void setEngine(String value) {
    if (engine == value) return;
    engine = value;
    _prefs?.setString('lumen.v2.engine', value);
    if (neuTtsEngines.contains(value)) _ensureNeuTtsVoiceFor(value);
    notifyListeners();
  }

  /// The clone with [id] when its language is spoken by [target], else null.
  /// Clones are routed automatically: English uses Air, Spanish/German/French
  /// use Nano, everything else stays on Mini 1.
  NeuttsClone? _cloneForEngine(String id, String target) {
    for (final c in neuttsClones) {
      if (c.id == id && NeuttsModels.bestForClone(c.languageCode).id == target) return c;
    }
    return null;
  }

  /// Makes sure the selected NeuTTS voice belongs to [target]. Switching model
  /// chips keeps a clone routed to that model and otherwise picks its default.
  void _ensureNeuTtsVoiceFor(String target) {
    bool ok;
    switch (target) {
      case 'neutts_nano':
        ok = NeuttsTts.nanoVoices.any((v) => v.id == neuttsVoice) || _cloneForEngine(neuttsVoice, target) != null;
        break;
      case 'neutts_air':
        ok = _cloneForEngine(neuttsVoice, target) != null;
        break;
      case 'neutts_2e':
        ok = NeuttsTts.twoEVoices.any((v) => v.id == neuttsVoice);
        break;
      default:
        ok = NeuttsTts.voices.any((v) => v.id == neuttsVoice) || _cloneForEngine(neuttsVoice, target) != null;
    }
    if (ok) {
      // Keep the display name in step with the stored clone.
      final clone = activeNeuttsClone;
      if (clone != null) neuttsVoiceName = clone.name;
      return;
    }
    String id;
    String name;
    switch (target) {
      case 'neutts_nano':
        id = 'nano-jo';
        name = 'Jo';
        break;
      case 'neutts_air':
        final first = neuttsClones.where((c) => c.languageCode == 'en').toList();
        id = first.isEmpty ? '' : first.first.id;
        name = first.isEmpty ? 'Clone a voice' : first.first.name;
        break;
      case 'neutts_2e':
        id = '2e-emily-neutral';
        name = 'Emily · Neutral';
        break;
      default:
        id = 'arthur';
        name = 'Arthur';
    }
    neuttsVoice = id;
    neuttsVoiceName = name;
    _prefs?.setString('lumen.v2.neuttsVoice', neuttsVoice);
    _prefs?.setString('lumen.v2.neuttsVoiceName', neuttsVoiceName);
  }

  String get edgeVoiceLabel {
    final isCallumLike = edgeVoice == 'en-GB-RyanNeural';
    return isCallumLike ? 'Ryan · Callum-like' : edgeVoiceName;
  }

  String get kokoroVoiceLabel {
    final isCallumLike = kokoroVoice == 'bm_george' || kokoroVoice == 'bm_v0george';
    return isCallumLike ? '$kokoroVoiceName · Callum-like' : kokoroVoiceName;
  }

  String get activeVoiceLabel {
    switch (engine) {
      case 'callum':
        return callumPresetName;
      case 'kokoro':
        return kokoroVoiceLabel;
      case 'kitten':
        return kittenVoiceName;
      case 'supertonic':
        return supertonicVoiceName;
      case 'chatterbox':
        return chatterboxVoiceName;
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        return neuttsVoiceName.isEmpty ? 'Clone a voice' : neuttsVoiceName;
      case 'device':
        return deviceVoiceName.isEmpty ? 'System voice' : deviceVoiceName;
      case 'eleven':
        return elevenVoiceName.isEmpty ? 'ElevenLabs voice' : elevenVoiceName;
      default:
        return edgeVoiceLabel;
    }
  }

  String get activeEngineLabel {
    switch (engine) {
      case 'callum':
        return 'Callum-like';
      case 'kokoro':
        return 'Kokoro';
      case 'kitten':
        return 'Kitten TTS 2';
      case 'supertonic':
        return 'Supertonic 3';
      case 'chatterbox':
        return 'Chatterbox Turbo';
      case 'neutts':
        return 'NeuTTS Mini 1';
      case 'neutts_nano':
        return 'NeuTTS Nano';
      case 'neutts_air':
        return 'NeuTTS Air';
      case 'neutts_2e':
        return 'NeuTTS 2E';
      case 'device':
        return 'On-device';
      case 'eleven':
        return 'ElevenLabs';
      default:
        return 'Edge Neural';
    }
  }

  void selectEdgeVoice(VoiceOption v) {
    edgeVoice = v.id;
    edgeVoiceName = v.name;
    engine = 'edge';
    _prefs?.setString('lumen.v2.edgeVoice', v.id);
    _prefs?.setString('lumen.v2.edgeVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectCallumVoice(VoiceOption v) {
    callumPresetId = v.id;
    callumPresetName = v.name;
    engine = 'callum';
    _prefs?.setString('lumen.v2.callumVoice', v.id);
    _prefs?.setString('lumen.v2.callumVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectKokoroVoice(VoiceOption v) {
    kokoroVoice = v.id;
    kokoroVoiceName = v.name;
    engine = 'kokoro';
    _prefs?.setString('lumen.v2.kokoroVoice', v.id);
    _prefs?.setString('lumen.v2.kokoroVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectKittenVoice(VoiceOption v) {
    kittenVoice = v.id;
    kittenVoiceName = v.name;
    engine = 'kitten';
    _prefs?.setString('lumen.v2.kittenVoice', v.id);
    _prefs?.setString('lumen.v2.kittenVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectSupertonicVoice(VoiceOption v) {
    supertonicVoice = v.id;
    supertonicVoiceName = v.name;
    engine = 'supertonic';
    _prefs?.setString('lumen.v2.supertonicVoice', v.id);
    _prefs?.setString('lumen.v2.supertonicVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectChatterboxVoice(VoiceOption v) {
    chatterboxVoice = v.id;
    chatterboxVoiceName = v.name;
    engine = 'chatterbox';
    _prefs?.setString('lumen.v2.chatterboxVoice', v.id);
    _prefs?.setString('lumen.v2.chatterboxVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectNeuttsVoice(VoiceOption v) {
    neuttsVoice = v.id;
    neuttsVoiceName = v.name;
    final isClone = v.tags.contains('Cloned');
    if (isClone) {
      // A cloned voice always opens the model that actually speaks it.
      engine = NeuttsModels.bestForClone(v.locale).id;
    } else if (v.engine != null && neuTtsEngines.contains(v.engine)) {
      engine = v.engine!;
    } else if (!neuTtsEngines.contains(engine)) {
      // A voice picked from outside the NeuTTS family opens its own model.
      engine = NeuttsModels.mini.id;
    }
    _prefs?.setString('lumen.v2.neuttsVoice', v.id);
    _prefs?.setString('lumen.v2.neuttsVoiceName', v.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  /// The cloned NeuTTS voice selected right now, or null for a built-in one.
  NeuttsClone? get activeNeuttsClone {
    for (final c in neuttsClones) {
      if (c.id == neuttsVoice) return c;
    }
    return null;
  }

  /// Why the last [addNeuttsClone] call was refused, in words for the sheet.
  String? lastCloneError;

  Future<Directory?> _neuttsCloneDir() async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}${Platform.pathSeparator}neutts_clones');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir;
    } catch (_) {
      return null;
    }
  }

  void _saveNeuttsClones() {
    _prefs?.setString('lumen.v2.neuttsClones', jsonEncode(neuttsClones.map((c) => c.toJson()).toList()));
  }

  /// Copies the sample at [sourcePath] into the app's clone folder, stores a
  /// new NeuTTS clone and makes it the active voice. Returns null and sets
  /// [lastCloneError] when the sample cannot be used: empty name or
  /// transcript, unsupported format, empty or over-20-second audio, a file
  /// over 20 MB, or no app documents folder on this device.
  Future<NeuttsClone?> addNeuttsClone({
    required String name,
    required String transcript,
    required String languageCode,
    required String sourcePath,
    int durationMs = 0,
  }) async {
    lastCloneError = null;
    final cleanName = name.trim();
    final cleanTranscript = transcript.trim();
    final code = kNeuttsLanguageNames.containsKey(languageCode) ? languageCode : 'en';
    if (cleanName.isEmpty) {
      lastCloneError = 'Give the cloned voice a name.';
      return null;
    }
    if (cleanTranscript.isEmpty) {
      lastCloneError = 'Type exactly what is said in the voice sample.';
      return null;
    }
    final source = File(sourcePath);
    if (!source.existsSync()) {
      lastCloneError = 'The voice sample could not be read.';
      return null;
    }
    final normalized = sourcePath.replaceAll('\\', '/');
    final dot = normalized.lastIndexOf('.');
    final ext = dot < 0 ? '' : normalized.substring(dot + 1).toLowerCase();
    if (!kNeuttsSampleExtensions.contains(ext)) {
      lastCloneError = 'Use a WAV, MP3 or M4A file for the voice sample.';
      return null;
    }
    final size = source.lengthSync();
    if (size <= 0) {
      lastCloneError = 'The voice sample is empty.';
      return null;
    }
    if (size > kNeuttsSampleMaxBytes) {
      lastCloneError = 'The voice sample is larger than 20 MB. Use 5 to 8 seconds of speech.';
      return null;
    }
    if (durationMs > kNeuttsSampleMaxSeconds * 1000) {
      lastCloneError =
          'The voice sample is ${(durationMs / 1000).round()} seconds long. Use 5 to 8 seconds of speech (at most 20).';
      return null;
    }
    final dir = await _neuttsCloneDir();
    if (dir == null) {
      lastCloneError = 'The app storage is not available on this device.';
      return null;
    }
    final id = '$kNeuttsCloneIdPrefix${const Uuid().v4()}';
    final target = File('${dir.path}${Platform.pathSeparator}$id.$ext');
    try {
      await source.copy(target.path);
    } catch (_) {
      lastCloneError = 'The voice sample could not be saved.';
      return null;
    }
    final clone = NeuttsClone(
      id: id,
      name: cleanName,
      languageCode: code,
      transcript: cleanTranscript,
      audioPath: target.path,
      durationMs: durationMs < 0 ? 0 : durationMs,
    );
    neuttsClones.add(clone);
    _saveNeuttsClones();
    // A new clone becomes the active voice right away. Its engine chip follows
    // the model that actually speaks that language (Air for English, Nano for
    // Spanish/German/French, Mini 1 for the rest).
    neuttsVoice = clone.id;
    neuttsVoiceName = clone.name;
    engine = NeuttsModels.bestForClone(clone.languageCode).id;
    _prefs?.setString('lumen.v2.neuttsVoice', clone.id);
    _prefs?.setString('lumen.v2.neuttsVoiceName', clone.name);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
    return clone;
  }

  /// Removes a cloned NeuTTS voice and its stored sample. When it was the
  /// active voice, the chosen engine falls back to another suitable voice.
  Future<void> removeNeuttsClone(String id) async {
    final index = neuttsClones.indexWhere((c) => c.id == id);
    if (index < 0) return;
    final removed = neuttsClones.removeAt(index);
    try {
      final file = File(removed.audioPath);
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // The entry is gone even if the old sample file cannot be deleted.
    }
    _saveNeuttsClones();
    if (neuttsVoice == id) {
      if (engine == 'neutts_air') {
        // Air only speaks English clones; without one left, Mini 1 takes over.
        final left = neuttsClones.where((c) => c.languageCode == 'en').toList();
        if (left.isEmpty) {
          engine = 'neutts';
          _prefs?.setString('lumen.v2.engine', engine);
        }
      }
      _ensureNeuTtsVoiceFor(neuTtsEngines.contains(engine) ? engine : 'neutts');
    }
    notifyListeners();
  }

  void selectDeviceVoice(String name, String locale) {
    deviceVoiceName = name;
    deviceVoiceLocale = locale;
    engine = 'device';
    _prefs?.setString('lumen.v2.deviceVoiceName', name);
    _prefs?.setString('lumen.v2.deviceVoiceLocale', locale);
    _prefs?.setString('lumen.v2.engine', engine);
    notifyListeners();
  }

  void selectElevenVoice(String id, String name, {String? model}) {
    elevenVoiceId = id;
    elevenVoiceName = name;
    if (model != null) elevenModel = model;
    engine = 'eleven';
    _prefs?.setString('lumen.v2.elevenVoiceId', id);
    _prefs?.setString('lumen.v2.elevenVoiceName', name);
    _prefs?.setString('lumen.v2.engine', engine);
    if (model != null) _prefs?.setString('lumen.v2.elevenModel', model);
    notifyListeners();
  }

  void setEdgeRate(double speed) {
    edgeRatePercent = ((speed - 1.0) * 100).round().clamp(-50, 100);
    _prefs?.setInt('lumen.v2.edgeRatePercent', edgeRatePercent);
    notifyListeners();
  }

  void setKokoroSpeed(double v) {
    kokoroSpeed = v.clamp(0.5, 2.0);
    _prefs?.setDouble('lumen.v2.kokoroSpeed', kokoroSpeed);
    notifyListeners();
  }

  void setDeviceRate(double rate) {
    deviceRate = rate.clamp(0.1, 1.0);
    _prefs?.setDouble('lumen.v2.deviceRate', deviceRate);
    notifyListeners();
  }

  void setDevicePitch(double pitch) {
    devicePitch = pitch.clamp(0.5, 2.0);
    _prefs?.setDouble('lumen.v2.devicePitch', devicePitch);
    notifyListeners();
  }

  static const edgePitchMaxHz = 50;

  /// Pitch is only available where the engine/API accepts it: Edge Neural
  /// (SSML prosody pitch) and the on-device system voice (setPitch).
  bool get engineSupportsPitch => engine == 'edge' || engine == 'device';

  /// Normalized pitch in [-1, 1]; 0 means the voice's natural pitch.
  double get pitchLevel {
    switch (engine) {
      case 'edge':
        return (edgePitchHz / edgePitchMaxHz).clamp(-1.0, 1.0);
      case 'device':
        return ((devicePitch - 1.0) / 0.5).clamp(-1.0, 1.0);
      default:
        return 0;
    }
  }

  String get pitchLabel {
    switch (engine) {
      case 'edge':
        return '${edgePitchHz > 0 ? '+' : ''}$edgePitchHz Hz';
      case 'device':
        return '${devicePitch.toStringAsFixed(2)}×';
      default:
        return 'Not supported';
    }
  }

  String get pitchSupportNote {
    switch (engine) {
      case 'edge':
        return 'Neural pitch shift, -50 Hz to +50 Hz.';
      case 'device':
        return 'System voice pitch, 0.50× to 1.50×.';
      case 'callum':
        return 'Callum-like presets have their own pitch and pace — pick Warm, Deep or Calm, or use speed.';
      case 'kokoro':
        return 'Kokoro voices have no pitch control — use speed instead.';
      case 'kitten':
        return 'Kitten TTS 2 has no pitch control — use speed instead.';
      case 'supertonic':
        return 'Supertonic 3 has no pitch control — use speed instead.';
      case 'chatterbox':
        return 'Chatterbox Turbo has no pitch control — use speed instead.';
      case 'neutts':
        return 'NeuTTS Mini 1 has no pitch control — use speed instead.';
      case 'neutts_nano':
        return 'NeuTTS Nano has no pitch control — use speed instead.';
      case 'neutts_air':
        return 'NeuTTS Air has no pitch control — use speed instead.';
      case 'neutts_2e':
        return 'NeuTTS 2E expresses emotion instead — pick another emotion or use speed.';
      default:
        return 'ElevenLabs voices have no pitch control — use speed instead.';
    }
  }

  /// Sets the active engine's pitch from a normalized [-1, 1] level.
  /// No-op for engines that do not support pitch (Kokoro, ElevenLabs).
  void setPitchLevel(double level) {
    final n = level.clamp(-1.0, 1.0).toDouble();
    if (engine == 'edge') {
      edgePitchHz = (n * edgePitchMaxHz).round().clamp(-edgePitchMaxHz, edgePitchMaxHz);
      _prefs?.setInt('lumen.v2.edgePitchHz', edgePitchHz);
      notifyListeners();
    } else if (engine == 'device') {
      setDevicePitch(1.0 + n * 0.5);
    }
  }

  void setElevenSpeed(double v) {
    elevenSpeed = v.clamp(0.5, 2.0);
    _prefs?.setDouble('lumen.v2.elevenSpeed', elevenSpeed);
    notifyListeners();
  }

  /// True when the engine applies [activeSpeed] itself (SSML rate, native
  /// speed parameter or speech rate). The other engines keep 1.0 in the
  /// synthesised audio and the player scales playback speed instead.
  bool get engineUsesNativeSpeed => engine == 'edge' || engine == 'kokoro' || engine == 'device' || engine == 'eleven';

  double get activeSpeed {
    switch (engine) {
      case 'edge':
        return (1.0 + edgeRatePercent / 100.0).clamp(0.5, 2.0);
      case 'kokoro':
        return kokoroSpeed;
      case 'callum':
      case 'kitten':
      case 'supertonic':
      case 'chatterbox':
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        return cloudSpeed;
      case 'device':
        return (deviceRate * 2.0).clamp(0.5, 2.0);
      default:
        return elevenSpeed;
    }
  }

  void setActiveSpeed(double v) {
    final speed = v.clamp(0.5, 2.0);
    switch (engine) {
      case 'edge':
        setEdgeRate(speed);
        break;
      case 'kokoro':
        setKokoroSpeed(speed);
        break;
      case 'callum':
      case 'kitten':
      case 'supertonic':
      case 'chatterbox':
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        setCloudSpeed(speed);
        break;
      case 'device':
        setDeviceRate(speed / 2.0);
        break;
      default:
        setElevenSpeed(speed);
    }
  }

  void setCloudSpeed(double v) {
    cloudSpeed = v.clamp(0.5, 2.0);
    _prefs?.setDouble('lumen.v2.cloudSpeed', cloudSpeed);
    notifyListeners();
  }

  /// Adds or replaces a pronunciation: every whole word matching [word]
  /// (ignoring case and punctuation, keeping letters from any script) is sent
  /// to the voice as [respelling]. Special characters in [respelling] (IPA
  /// symbols, stress marks, hyphens, "&", "%" and so on) are kept as written.
  /// Returns false when the word is not a single word or the respelling has
  /// nothing a voice can say.
  bool setPronunciation(String word, String respelling) {
    if (!isValidPronunciationWord(word)) return false;
    final value = cleanPronunciation(respelling);
    if (!isValidRespelling(value)) return false;
    final key = normalizePronunciationKey(word);
    pronunciations = {...pronunciations, key: value};
    _savePronunciations();
    notifyListeners();
    return true;
  }

  /// Removes the pronunciation for [word] if one exists.
  void removePronunciation(String word) {
    final key = normalizePronunciationKey(word);
    if (!pronunciations.containsKey(key)) return;
    final next = Map<String, String>.from(pronunciations)..remove(key);
    pronunciations = next;
    _savePronunciations();
    notifyListeners();
  }

  void clearPronunciations() {
    if (pronunciations.isEmpty) return;
    pronunciations = {};
    _prefs?.remove('lumen.v2.pronunciations');
    notifyListeners();
  }

  void _savePronunciations() {
    if (pronunciations.isEmpty) {
      _prefs?.remove('lumen.v2.pronunciations');
    } else {
      _prefs?.setString('lumen.v2.pronunciations', jsonEncode(pronunciations));
    }
  }

  /// Stores an optional Hugging Face token (hf_…) used only for Chatterbox
  /// Turbo's ZeroGPU quota. Empty clears it.
  void setHfToken(String token) {
    final next = token.trim();
    if (hfToken == next) return;
    hfToken = next;
    if (next.isEmpty) {
      _prefs?.remove('lumen.v2.hfToken');
    } else {
      _prefs?.setString('lumen.v2.hfToken', next);
    }
    notifyListeners();
  }

  void setElevenApiKey(String key) {
    elevenApiKey = key.trim();
    _prefs?.setString('lumen.v2.elevenApiKey', elevenApiKey);
    notifyListeners();
  }

  void setElevenModel(String model) {
    elevenModel = model;
    _prefs?.setString('lumen.v2.elevenModel', model);
    notifyListeners();
  }

  void setElevenVoices(List<Map<String, String>> voices) {
    elevenVoices = voices;
    _prefs?.setString('lumen.v2.elevenVoices', jsonEncode(voices));
    notifyListeners();
  }

  bool get hasCallum => callumVoice != null;

  Map<String, String>? get callumVoice {
    for (final v in elevenVoices) {
      if ((v['name'] ?? '').trim().toLowerCase() == 'callum') return v;
    }
    return null;
  }

  // ---------------------------------------------------------------- books
  Iterable<Book> get allBooks => _books.values;

  Book? bookById(String id) => _books[id];

  List<Book> get libraryBooks {
    final list = _books.values.where((b) => b.inLibrary).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  List<Book> get recentBooks {
    final list = _books.values.toList()..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    return list.take(24).toList();
  }

  int get libraryCount => _books.values.where((b) => b.inLibrary).length;

  /// Inserts a newly opened/imported book or refreshes the existing record,
  /// keeping its Library membership, then marks it as recently opened.
  Book putBook(Book book, {bool makeRecent = true}) {
    final now = DateTime.now();
    final existing = _books[book.id];
    if (existing != null) {
      final chapterChanged = book.currentChapterId != null && book.currentChapterId != existing.currentChapterId;
      existing.title = book.title;
      if (book.author.trim().isNotEmpty) existing.author = book.author;
      if (book.siteName.isNotEmpty) existing.siteName = book.siteName;
      existing.sourceUrl = book.sourceUrl ?? existing.sourceUrl;
      existing.coverUrl = book.coverUrl ?? existing.coverUrl;
      existing.atsuMangaId = book.atsuMangaId ?? existing.atsuMangaId;
      existing.currentChapterId = book.currentChapterId ?? existing.currentChapterId;
      existing.currentChapterTitle = book.currentChapterTitle ?? existing.currentChapterTitle;
      existing.currentChapterNumber = book.currentChapterNumber ?? existing.currentChapterNumber;
      if (book.paragraphs.isNotEmpty) {
        existing.paragraphs = book.paragraphs;
        // A new chapter starts with nothing read aloud yet.
        if (chapterChanged) existing.listenedIndex = book.listenedIndex;
      }
      if (book.chapters.isNotEmpty) existing.chapters = book.chapters;
      if (makeRecent) {
        existing.paragraphIndex = book.paragraphIndex.clamp(0, existing.paragraphs.isEmpty ? 0 : existing.paragraphs.length - 1);
        existing.characterOffset = book.characterOffset;
      }
      existing.updatedAt = now;
      if (makeRecent) existing.openedAt = now;
      _saveBooksNow();
      notifyListeners();
      return existing;
    }
    _books[book.id] = book;
    book.updatedAt = now;
    if (makeRecent) book.openedAt = now;
    _pruneRecents();
    _saveBooksNow();
    notifyListeners();
    return book;
  }

  /// Adds a freshly imported/opened document (not yet in Library by default).
  Book addAndOpen(Book book) {
    return putBook(book, makeRecent: true);
  }

  /// Saves an imported EPUB as a book and keeps it in the Library straight
  /// away, so the reader can find it again after closing the reader.
  Book addEpubBook(EpubBook epub) {
    final title = epub.title.trim().isEmpty ? 'Imported EPUB' : epub.title.trim();
    final book = Book(
      id: 'epub-${DateTime.now().microsecondsSinceEpoch}',
      title: title,
      author: epub.author.trim(),
      source: BookSource.epub,
      paragraphs: List<String>.from(epub.paragraphs),
      inLibrary: true,
    );
    return putBook(book, makeRecent: true);
  }

  void touchBook(String id) {
    final b = _books[id];
    if (b == null) return;
    b.openedAt = DateTime.now();
    _saveBooksDeferred();
    notifyListeners();
  }

  /// Updates reading progress. When [fromSpeech] is true the paragraph also
  /// counts as read aloud, extending the book's [Book.listenedIndex].
  void updateProgress(String id, int paragraphIndex, {int characterOffset = 0, bool fromSpeech = false}) {
    final b = _books[id];
    if (b == null) return;
    final max = b.paragraphs.isEmpty ? 0 : b.paragraphs.length - 1;
    final idx = paragraphIndex.clamp(0, max);
    final listened = fromSpeech && idx > b.listenedIndex ? idx : b.listenedIndex;
    if (b.paragraphIndex == idx && b.characterOffset == characterOffset && b.listenedIndex == listened) return;
    b.paragraphIndex = idx;
    b.characterOffset = characterOffset;
    b.listenedIndex = listened;
    b.updatedAt = DateTime.now();
    _saveBooksDeferred();
    notifyListeners();
  }

  void toggleLibrary(String id) {
    final b = _books[id];
    if (b == null) return;
    b.inLibrary = !b.inLibrary;
    b.updatedAt = DateTime.now();
    _saveBooksNow();
    notifyListeners();
  }

  void removeFromLibrary(String id) {
    final b = _books[id];
    if (b == null || !b.inLibrary) return;
    b.inLibrary = false;
    _saveBooksNow();
    notifyListeners();
  }

  /// Permanently removes a book. Keep the returned object to undo with [restoreBook].
  Book? deleteBook(String id) {
    final b = _books.remove(id);
    if (b != null) {
      _saveBooksNow();
      notifyListeners();
    }
    return b;
  }

  void restoreBook(Book book) {
    _books[book.id] = book;
    _saveBooksNow();
    notifyListeners();
  }

  void _pruneRecents() {
    final nonLibrary = _books.values.where((b) => !b.inLibrary).toList()
      ..sort((a, b) => b.openedAt.compareTo(a.openedAt));
    if (nonLibrary.length > 40) {
      for (final b in nonLibrary.skip(40)) {
        _books.remove(b.id);
      }
    }
  }

  void _saveBooksDeferred() {
    _bookSaveTimer?.cancel();
    _bookSaveTimer = Timer(const Duration(milliseconds: 500), _saveBooksNow);
  }

  void _saveBooksNow() {
    _bookSaveTimer?.cancel();
    _bookSaveTimer = null;
    try {
      _prefs?.setString('lumen.v2.books', jsonEncode(_books.values.map((b) => b.toJson()).toList()));
    } catch (_) {
      // Ignore storage failures; this must not crash reading.
    }
  }

  void flush() => _saveBooksNow();

  @override
  void dispose() {
    _bookSaveTimer?.cancel();
    super.dispose();
  }
}

class ReaderThemeIds {
  static const all = ['auto', 'paper', 'sepia', 'softDark', 'pureDark', 'midnight'];
}
