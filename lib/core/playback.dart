import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models.dart';
import 'app_controller.dart';
import 'callum_tts.dart';
import 'chatterbox_tts.dart';
import 'edge_tts.dart';
import 'elevenlabs_api.dart';
import 'kitten_tts.dart';
import 'kokoro_tts.dart';
import 'supertonic_tts.dart';
import 'word_timing.dart';

/// Paragraph-by-paragraph audiobook player. Cloud voices are synthesized to a
/// cache file and played with just_audio; on-device voices use flutter_tts.
class PlaybackController extends ChangeNotifier {
  final bool enableAudio;

  AudioPlayer? _player;
  FlutterTts? _tts;
  Future<void>? _ready;

  AppController? _app;
  String? _bookId;
  int _index = -1;
  static const int _highlightLeadMs = 40;

  int _spokenChars = 0; // characters of the full paragraph already spoken
  int _currentLength = 0; // length of the full paragraph text
  int _baseChar = 0; // word offset in the paragraph where the current clip starts
  String _currentText = ''; // full paragraph text
  String _speakText = ''; // text sent to the voice: the paragraph from _baseChar
  List<WordSpan> _speakSpans = const []; // words of _speakText
  WordTimeline _timeline = WordTimeline.empty;
  bool _loading = false;
  bool _playing = false;
  bool _hasPrepared = false;
  bool _usingPlayer = false;
  bool _deviceDone = false;
  bool _completing = false;
  bool _completed = false;
  bool _disposed = false;
  String? _error;
  int _generation = 0;
  Future<void> Function()? _onBookEnd;
  Timer? _sleepTimer;
  DateTime? _sleepEndsAt;
  int? _sleepMinutes;
  bool _sleepAtParagraphEnd = false;

  final Map<String, Future<_Clip>> _inFlight = {};

  /// Clips already synthesised or loaded, so moving on to a prepared
  /// paragraph never waits on the disk or the network again.
  final Map<String, _Clip> _clips = {};

  /// Paragraphs queued for background preparation ahead of the one playing.
  final List<int> _prefetchQueue = [];
  int _prefetchWindow = 0;
  bool _prefetchBusy = false;

  /// How many paragraphs after the one being spoken are prepared ahead of
  /// time. Every cloud engine returns one clip per paragraph, so this buffer
  /// is what lets playback run paragraph to paragraph without waiting.
  static const int _prefetchAhead = 6;

  PlaybackController({this.enableAudio = true}) {
    _ready = _init();
  }

  String? get bookId => _bookId;
  int get index => _index;

  /// Characters of the current paragraph speech has already spoken. Used by the
  /// reader to turn the text white as it is read, like Apple Books read-aloud.
  int get spokenChars => _spokenChars;
  bool get isLoading => _loading;
  bool get isPlaying => _playing;
  String? get error => _error;

  /// True after the last paragraph of the loaded book/chapter finished playing.
  bool get isCompleted => _completed;
  bool isActiveFor(String id) => _bookId == id;

  // ---------------------------------------------------------------- sleep timer
  /// When the minute-based sleep timer will pause playback; null when it is
  /// off or when "end of paragraph" mode is set instead.
  DateTime? get sleepTimerEndsAt => _sleepTimer != null ? _sleepEndsAt : null;

  /// The duration the active sleep timer was started with, in minutes.
  int? get sleepTimerMinutes => _sleepTimer != null ? _sleepMinutes : null;

  /// True when playback will pause after the current paragraph instead of
  /// moving on to the next one.
  bool get sleepAtParagraphEnd => _sleepAtParagraphEnd;

  bool get hasSleepTimer => _sleepTimer != null || _sleepAtParagraphEnd;

  /// Remaining time on a minute-based sleep timer, or null when off.
  Duration? get sleepTimerRemaining {
    final end = _sleepEndsAt;
    if (_sleepTimer == null || end == null) return null;
    final left = end.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// Starts a sleep timer that pauses playback after [duration]. Passing null
  /// switches the sleep timer off (both timed and end-of-paragraph modes).
  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepMinutes = null;
    _sleepAtParagraphEnd = false;
    if (duration != null && duration > Duration.zero) {
      _sleepMinutes = (duration.inSeconds / 60).ceil();
      _sleepEndsAt = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, _onSleepTimer);
    }
    if (!_disposed) _notify();
  }

  /// When enabled, the player finishes the paragraph being read and then
  /// pauses at the start of the next one. Enabling it cancels a timed sleep
  /// timer and the other way round.
  void setSleepAtParagraphEnd(bool enabled) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepMinutes = null;
    _sleepAtParagraphEnd = enabled;
    if (!_disposed) _notify();
  }

  void _onSleepTimer() {
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepMinutes = null;
    if (!_disposed) unawaited(pause());
  }

  Future<void> _init() async {
    if (!enableAudio) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.speech());
    } catch (_) {}
    try {
      _player = AudioPlayer();
      _player!.playerStateStream.listen((state) {
        if (!_usingPlayer || _completing) return;
        if (state.processingState == ProcessingState.completed) {
          unawaited(_handleComplete());
        }
      });
      // Map the audio clock to the paragraph's word timeline. Edge clips use
      // the service's real word boundaries; the other cloud engines use a
      // word-length weighted estimate over the clip duration. Either way the
      // highlight only ever lands on whole words.
      _player!.positionStream.listen((pos) {
        if (!_usingPlayer || !_playing || _currentLength <= 0) return;
        final tl = _timeline;
        if (tl.isEmpty) return;
        _setSpokenChars(tl.charsAtMs(pos.inMilliseconds, leadMs: _highlightLeadMs));
      });
    } catch (_) {}
    try {
      _tts = FlutterTts();
      await _tts!.setSharedInstance(true);
      await _tts!.awaitSpeakCompletion(false);
      // On-device speech reports exact word ranges. The platform reports the
      // end of the word itself, so map it onto the cut that carries the word's
      // trailing punctuation.
      _tts!.setProgressHandler((text, start, end, word) {
        if (_usingPlayer || _app?.engine != 'device' || !_playing) return;
        _setSpokenChars(wordCutAtEnd(_speakText, end, spans: _speakSpans));
      });
      _tts!.setCompletionHandler(() {
        if (_usingPlayer || _deviceDone || _app?.engine != 'device') return;
        _deviceDone = true;
        if (!_completing) unawaited(_handleComplete());
      });
      _tts!.setErrorHandler((dynamic message) {
        if (_app?.engine == 'device') {
          _loading = false;
          _playing = false;
          _error = 'On-device speech failed: $message';
          _notify();
        }
      });
    } catch (_) {}
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Updates read-aloud progress from an offset relative to the text being
  /// spoken ([_speakText]). The cut is always snapped to a whole-word boundary
  /// (trailing punctuation included) and stored relative to the full paragraph,
  /// so a clip that starts mid-paragraph still leaves the skipped prefix unread.
  void _setSpokenChars(int chars) {
    if (_currentLength <= 0) return;
    final rel = snapToWordEnd(_speakText, chars, spans: _speakSpans);
    final v = (_baseChar + rel).clamp(0, _currentLength);
    if (v == _spokenChars) return;
    _spokenChars = v;
    _notify();
  }

  /// Test hook: pretend speech of the active clip reached [chars], counted from
  /// the start of the text being spoken.
  @visibleForTesting
  void debugSetSpokenChars(int chars) => _setSpokenChars(chars);

  /// Test hook: runs the same paragraph-complete path the audio player uses.
  @visibleForTesting
  Future<void> debugCompleteParagraph() => _handleComplete();

  void clearError() {
    _error = null;
    _notify();
  }

  Future<void> togglePlay(
    AppController app,
    Book book,
    int paragraphIndex, {
    Future<void> Function()? onBookEnd,
  }) async {
    final idx = book.paragraphs.isEmpty ? 0 : paragraphIndex.clamp(0, book.paragraphs.length - 1);
    final same = _bookId == book.id && _index == idx;
    if (same && _loading) return;
    if (same && _playing) {
      await pause();
      return;
    }
    if (same && _hasPrepared && _error == null) {
      await resume();
      return;
    }
    await startAt(app, book, idx, onBookEnd: onBookEnd);
  }

  /// Starts speaking paragraph [paragraphIndex]. When [startChar] is given the
  /// paragraph is spoken from the word nearest to that character offset (used
  /// by the reader's double-tap), and everything before it stays unread.
  Future<void> startAt(
    AppController app,
    Book book,
    int paragraphIndex, {
    Future<void> Function()? onBookEnd,
    int startChar = 0,
  }) {
    return _begin(app, book, paragraphIndex, onBookEnd: onBookEnd, startChar: startChar);
  }

  /// Shared by [startAt] and the automatic move to the next paragraph. When
  /// [gapless] is true and the paragraph's clip is already in memory, playback
  /// stays in its playing state the whole way across, so the loading state
  /// never flashes between paragraphs; otherwise the usual loading state is
  /// shown while the voice is prepared.
  Future<void> _begin(
    AppController app,
    Book book,
    int paragraphIndex, {
    Future<void> Function()? onBookEnd,
    int startChar = 0,
    bool gapless = false,
  }) async {
    if (book.paragraphs.isEmpty) return;
    final idx = paragraphIndex.clamp(0, book.paragraphs.length - 1);
    final paragraph = book.paragraphs[idx];
    final audioReady = gapless && app.engine != 'device' && _clips.containsKey(_cacheKey(app, paragraph));
    final gen = ++_generation;
    _haltAudio();
    _app = app;
    _bookId = book.id;
    _index = idx;
    final base = wordStartAtChar(paragraph, startChar.clamp(0, paragraph.length));
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = base;
    _speakText = base > 0 ? paragraph.substring(base) : paragraph;
    _speakSpans = wordSpans(_speakText);
    _timeline = WordTimeline.empty;
    _spokenChars = base;
    _error = null;
    _loading = !audioReady;
    if (!audioReady) _playing = false;
    _hasPrepared = false;
    _usingPlayer = false;
    _deviceDone = false;
    _completed = false;
    _onBookEnd = onBookEnd;
    _setWakelock(false);
    app.updateProgress(book.id, idx, fromSpeech: true);
    // Line up the following paragraphs right away so they are ready before
    // this one finishes.
    _schedulePrefetch(app, book, idx);
    _notify();
    await _ready;
    if (gen != _generation) return;
    await _playCurrent(app, book, idx, gen, base);
  }

  Future<void> _playCurrent(AppController app, Book book, int idx, int gen, int baseChar) async {
    final paragraph = book.paragraphs[idx];
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = baseChar.clamp(0, paragraph.length);
    _speakText = _baseChar > 0 ? paragraph.substring(_baseChar) : paragraph;
    _speakSpans = wordSpans(_speakText);
    _timeline = WordTimeline.empty;
    _spokenChars = _baseChar;
    // Everything below speaks the clip text: the whole paragraph, or the
    // suffix from the tapped word. Timeline cuts and estimates are relative
    // to it and shifted by [_baseChar] in [_setSpokenChars].
    final text = _speakText;
    try {
      if (app.engine == 'device') {
        final tts = _tts;
        if (tts == null) throw StateError('On-device speech is not available.');
        await tts.stop();
        if (gen != _generation) return;
        await tts.setLanguage(app.deviceVoiceLocale.isNotEmpty ? app.deviceVoiceLocale : 'en-US');
        if (app.deviceVoiceName.isNotEmpty) {
          await tts.setVoice({'name': app.deviceVoiceName, 'locale': app.deviceVoiceLocale.isEmpty ? 'en-US' : app.deviceVoiceLocale});
        }
        await tts.setSpeechRate(app.deviceRate);
        await tts.setPitch(app.devicePitch);
        if (gen != _generation) return;
        _usingPlayer = false;
        _deviceDone = false;
        _hasPrepared = true;
        _loading = false;
        _playing = true;
        _notify();
        _setWakelock(true);
        await tts.speak(text);
        return;
      }

      final clip = await _getClip(app, text, idx);
      if (gen != _generation || _pausedDuringSwap()) return;
      final player = _player;
      if (player == null) throw StateError('Audio playback is not available.');
      _usingPlayer = false;
      await player.setAudioSource(AudioSource.file(clip.file.path));
      if (gen != _generation || _pausedDuringSwap()) return;
      // Engines without a native speed parameter synthesise at 1.0 and the
      // player scales the playback rate; positionStream stays in clip time,
      // so word timings and estimates keep matching the speech.
      try {
        await player.setSpeed(app.engineUsesNativeSpeed ? 1.0 : app.activeSpeed);
      } catch (_) {}
      if (gen != _generation || _pausedDuringSwap()) return;
      WordTimeline? measured;
      if (clip.timings.isNotEmpty) {
        measured = WordTimeline.fromTimings(text, clip.timings);
      }
      _timeline = measured ?? WordTimeline.estimate(text, player.duration?.inMilliseconds ?? 0);
      _hasPrepared = true;
      _usingPlayer = true;
      _loading = false;
      _playing = true;
      _notify();
      _setWakelock(true);
      unawaited(player.play().catchError((Object e) {
        if (gen == _generation) _fail(e);
      }));
    } catch (e) {
      if (gen == _generation) _fail(e);
    }
  }

  /// True when the listener paused while a gapless swap was still loading the
  /// next clip: playback is no longer "preparing" and no longer playing, so
  /// the swap must not start speaking on its own.
  bool _pausedDuringSwap() => !_loading && !_playing;

  void _fail(Object e) {
    _loading = false;
    _playing = false;
    _usingPlayer = false;
    _hasPrepared = false;
    _error = _cleanError(e);
    _setWakelock(false);
    _notify();
  }

  String _cleanError(Object e) {
    var s = e.toString();
    if (s.startsWith('Exception: ')) s = s.substring(11);
    return s;
  }

  Future<void> resume() async {
    final app = _app;
    if (app == null || !_hasPrepared) return;
    _error = null;
    if (app.engine == 'device') {
      final book = app.bookById(_bookId ?? '');
      final tts = _tts;
      if (book == null || tts == null) return;
      _timeline = WordTimeline.empty;
      final gen = ++_generation;
      _haltAudio();
      _usingPlayer = false;
      _deviceDone = false;
      _completed = false;
      // On-device resume restarts the clip from the word it began on, so
      // progress restarts from that offset (0 for a whole-paragraph clip).
      final paragraph = book.paragraphs[_index];
      _currentLength = paragraph.length;
      _currentText = paragraph;
      if (_speakText.isEmpty) {
        _baseChar = 0;
        _speakText = paragraph;
      }
      _speakSpans = wordSpans(_speakText);
      _spokenChars = _baseChar;
      _loading = false;
      _playing = true;
      _notify();
      _setWakelock(true);
      try {
        await tts.speak(_speakText);
      } catch (e) {
        if (gen == _generation) _fail(e);
      }
      return;
    }
    final player = _player;
    if (player == null) return;
    _completed = false;
    _usingPlayer = true;
    _playing = true;
    _notify();
    _setWakelock(true);
    final speed = app.engineUsesNativeSpeed ? 1.0 : app.activeSpeed;
    try {
      await player.setSpeed(speed);
    } catch (_) {}
    unawaited(player.play().catchError(_fail));
  }

  Future<void> pause() async {
    _playing = false;
    _usingPlayer = false;
    _setWakelock(false);
    try {
      await _player?.pause();
    } catch (_) {}
    try {
      await _tts?.pause();
    } catch (_) {}
    _notify();
  }

  Future<void> next(AppController app, Book book) async {
    if (_bookId != book.id) return;
    if (_index + 1 < book.paragraphs.length) {
      await _begin(app, book, _index + 1, onBookEnd: _onBookEnd, gapless: true);
    }
  }

  Future<void> previous(AppController app, Book book) async {
    if (_bookId != book.id) return;
    if (_index > 0) {
      await startAt(app, book, _index - 1, onBookEnd: _onBookEnd);
    } else {
      await startAt(app, book, 0, onBookEnd: _onBookEnd);
    }
  }

  Future<void> _handleComplete() async {
    if (_completing) return;
    _completing = true;
    final gen = _generation;
    final app = _app;
    final book = app?.bookById(_bookId ?? '');
    _usingPlayer = false;
    try {
      if (app == null || book == null) return;
      // "End of paragraph" sleep mode stops here instead of moving on.
      final stopHere = _sleepAtParagraphEnd;
      _sleepAtParagraphEnd = false;
      if (_index + 1 < book.paragraphs.length) {
        if (stopHere) {
          // Park on the next paragraph, fully paused, so pressing play
          // continues from there; the paragraph just heard stays shaded.
          _index = _index + 1;
          _currentLength = book.paragraphs[_index].length;
          _currentText = book.paragraphs[_index];
          _baseChar = 0;
          _speakText = _currentText;
          _speakSpans = wordSpans(_speakText);
          _spokenChars = 0;
          _timeline = WordTimeline.empty;
          _playing = false;
          _loading = false;
          _hasPrepared = false;
          _completed = false;
          _error = null;
          _setWakelock(false);
          app.updateProgress(book.id, _index);
          _notify();
        } else {
          // Gapless: when the next paragraph was prepared ahead (the normal
          // case) playback moves straight into it without showing "loading".
          await _begin(app, book, _index + 1, onBookEnd: _onBookEnd, gapless: true);
        }
      } else {
        _playing = false;
        _loading = false;
        _hasPrepared = false;
        // The last paragraph finished, so all of it is now read.
        _spokenChars = _currentLength;
        _completed = true;
        _setWakelock(false);
        _notify();
        final cb = _onBookEnd;
        if (cb != null && gen == _generation) await cb();
      }
    } finally {
      _completing = false;
    }
  }

  void _haltAudio() {
    _usingPlayer = false;
    try {
      _player?.stop();
    } catch (_) {}
    try {
      _tts?.stop();
    } catch (_) {}
  }

  Future<void> stop({bool clear = true}) async {
    _generation++;
    // Drop any paragraphs still queued for lookahead preparation.
    _prefetchWindow++;
    _prefetchQueue.clear();
    _haltAudio();
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEndsAt = null;
    _sleepMinutes = null;
    _sleepAtParagraphEnd = false;
    _setWakelock(false);
    if (clear) {
      _app = null;
      _bookId = null;
      _index = -1;
      _onBookEnd = null;
      _currentLength = 0;
      _currentText = '';
      _baseChar = 0;
      _speakText = '';
      _speakSpans = const [];
      _timeline = WordTimeline.empty;
    }
    _loading = false;
    _playing = false;
    _hasPrepared = false;
    _completed = false;
    _error = null;
    _spokenChars = 0;
    _notify();
  }

  void _setWakelock(bool on) {
    if (!enableAudio) return;
    try {
      if (on) {
        unawaited(WakelockPlus.enable());
      } else {
        unawaited(WakelockPlus.disable());
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------ synthesis cache
  /// Test hooks: point clip files at a temporary folder and stand in for the
  /// voice service, so lookahead preparation can be exercised without platform
  /// plugins or network access.
  @visibleForTesting
  String? debugCacheDir;

  @visibleForTesting
  Future<Uint8List> Function(AppController app, String text)? debugSynth;

  Future<Directory> _cacheDir() async {
    final testDir = debugCacheDir;
    if (testDir != null) {
      final dir = Directory(testDir);
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }
    final temp = await getTemporaryDirectory();
    final dir = Directory('${temp.path}/lumen_tts_cache');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Cache key covering the engine, its voice settings and the text. Bumped to
  /// v3 because Edge clips now ship with a word-timing sidecar; older cached
  /// clips without timings are never reused.
  String _cacheKey(AppController app, String text) {
    String voice;
    switch (app.engine) {
      case 'edge':
        voice = '${app.edgeVoice}|${app.edgeRatePercent}|${app.edgePitchHz}';
        break;
      case 'callum':
        voice = '${app.callumPresetId}|callum-v1';
        break;
      case 'kokoro':
        voice = '${app.kokoroVoice}|${app.kokoroSpeed.toStringAsFixed(2)}';
        break;
      case 'kitten':
        voice = app.kittenVoice;
        break;
      case 'supertonic':
        voice = app.supertonicVoice;
        break;
      case 'chatterbox':
        voice = '${app.chatterboxVoice}|${app.hfToken.isEmpty ? 'anon' : 'token'}';
        break;
      case 'device':
        voice = '${app.deviceVoiceName}|${app.deviceVoiceLocale}';
        break;
      default:
        voice = '${app.elevenVoiceId}|${app.elevenModel}|${app.elevenSpeed.toStringAsFixed(2)}';
    }
    return sha1.convert(utf8.encode('v3|${app.engine}|$voice|$text')).toString();
  }

  /// Edge, Callum-like (which runs on Edge Neural) and ElevenLabs return MP3;
  /// every other cloud engine returns WAV. Playback speed for the Space and
  /// Callum-like engines is applied by the player, so it is deliberately not
  /// part of the key.
  String _clipExtension(String engine) => (engine == 'edge' || engine == 'eleven' || engine == 'callum') ? 'mp3' : 'wav';

  /// Engines whose service reports word timings that ship as a sidecar file.
  bool _hasWordTimings(String engine) => engine == 'edge' || engine == 'callum';

  Future<_Clip> _getClip(AppController app, String text, int paragraphIndex) async {
    final key = _cacheKey(app, text);
    // Prepared ahead of time (or already played): hand it back immediately.
    final known = _clips[key];
    if (known != null) return known;
    final dir = await _cacheDir();
    final ext = _clipExtension(app.engine);
    final file = File('${dir.path}/$key.$ext');
    final wordsFile = File('${dir.path}/$key.words.json');
    final needsWords = _hasWordTimings(app.engine);
    // A cached Edge / Callum-like clip is only valid together with its word timings.
    if (await file.exists() && await file.length() > 500 && (!needsWords || await wordsFile.exists())) {
      final clip = _Clip(file, needsWords ? await _readWords(wordsFile) : const []);
      _clips[key] = clip;
      return clip;
    }
    final pending = _inFlight[file.path];
    if (pending != null) return pending;
    // One shared future per clip: playback and the lookahead worker asking
    // for the same paragraph at once only hit the voice service once.
    final future = _synthesizeToFile(app, text, file, wordsFile).then((clip) {
      _clips[key] = clip;
      return clip;
    });
    _inFlight[file.path] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(file.path);
    }
  }

  Future<List<WordTiming>> _readWords(File wordsFile) async {
    try {
      return WordTiming.parseList(jsonDecode(await wordsFile.readAsString()));
    } catch (_) {
      return const [];
    }
  }

  Future<_Clip> _synthesizeToFile(AppController app, String text, File file, File wordsFile) async {
    final Uint8List bytes;
    List<WordTiming> words = const [];
    final stub = debugSynth;
    if (stub != null) {
      // Tests replace the voice service with a stub; the bytes still take the
      // same file-writing path as a real clip.
      bytes = await stub(app, text);
    } else {
      final synth = await _synthesizeFromService(app, text);
      bytes = synth.audio;
      words = synth.words;
    }
    if (bytes.length < 500) throw StateError('The voice service returned an empty audio clip.');
    if (_hasWordTimings(app.engine)) {
      // Sidecar timings are written first so a cached clip never lacks them.
      final wtmp = File('${wordsFile.path}.part');
      await wtmp.writeAsString(jsonEncode(words.map((w) => w.toJson()).toList()), flush: true);
      if (await wordsFile.exists()) await wordsFile.delete();
      await wtmp.rename(wordsFile.path);
    }
    final tmp = File('${file.path}.part');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    final out = await tmp.rename(file.path);
    return _Clip(out, words);
  }

  /// Asks the engine's voice service for one paragraph's raw audio.
  Future<_Synth> _synthesizeFromService(AppController app, String text) async {
    switch (app.engine) {
      case 'callum':
        final preset = CallumTts.presetById(app.callumPresetId);
        final result = await EdgeTts.synthesize(
          text: text,
          voice: CallumTts.voiceId,
          ratePercent: preset.ratePercent,
          pitchHz: preset.pitchHz,
        );
        return _Synth(result.audio, result.words);
      case 'kokoro':
        return _Synth(await KokoroTts.synthesize(text: text, voice: app.kokoroVoice, speed: app.kokoroSpeed));
      case 'kitten':
        return _Synth(await KittenTts.synthesize(text: text, voice: app.kittenVoice));
      case 'supertonic':
        return _Synth(await SupertonicTts.synthesize(text: text, voice: app.supertonicVoice));
      case 'chatterbox':
        return _Synth(await ChatterboxTts.synthesize(text: text, token: app.hfToken.trim().isEmpty ? null : app.hfToken.trim()));
      case 'eleven':
        return _Synth(await ElevenLabsApi.synthesize(
          apiKey: app.elevenApiKey,
          voiceId: app.elevenVoiceId,
          text: text,
          modelId: app.elevenModel,
          speed: app.elevenSpeed,
        ));
      default:
        final result = await EdgeTts.synthesize(
          text: text,
          voice: app.edgeVoice,
          ratePercent: app.edgeRatePercent,
          pitchHz: app.edgePitchHz,
        );
        return _Synth(result.audio, result.words);
    }
  }

  // ------------------------------------------------------- lookahead preparation
  /// Queues the next [_prefetchAhead] paragraphs of [book] after
  /// [currentIndex] for background preparation, replacing any older window so
  /// the buffer always follows where the reader actually is. One worker runs
  /// the queue in order: clips already in memory resolve instantly, and a clip
  /// that is still being fetched is shared rather than requested twice.
  void _schedulePrefetch(AppController app, Book book, int currentIndex) {
    _prefetchWindow++;
    _prefetchQueue.clear();
    if (app.engine == 'device') return;
    final last = math.min(book.paragraphs.length - 1, currentIndex + _prefetchAhead);
    for (var i = currentIndex + 1; i <= last; i++) {
      _prefetchQueue.add(i);
    }
    if (!_prefetchBusy && _prefetchQueue.isNotEmpty) {
      unawaited(_runPrefetch(app, book, _prefetchWindow));
    }
  }

  Future<void> _runPrefetch(AppController app, Book book, int window) async {
    _prefetchBusy = true;
    try {
      while (window == _prefetchWindow && _prefetchQueue.isNotEmpty) {
        final i = _prefetchQueue.removeAt(0);
        if (i < 0 || i >= book.paragraphs.length || app.engine == 'device') continue;
        try {
          await _getClip(app, book.paragraphs[i], i);
        } catch (_) {
          // Prefetch failures are reported only if the reader reaches that paragraph.
        }
      }
    } finally {
      _prefetchBusy = false;
      // A newer window may have replaced this one while the last clip was
      // being fetched; start it now that the worker is free.
      if (_prefetchQueue.isNotEmpty && window != _prefetchWindow) {
        unawaited(_runPrefetch(app, book, _prefetchWindow));
      }
    }
  }

  // ------------------------------------------------------------ device voices
  Future<List<VoiceOption>> getDeviceVoices() async {
    await _ready;
    final tts = _tts;
    if (tts == null) return const [];
    try {
      final raw = await tts.getVoices;
      if (raw is! List) return const [];
      final seen = <String>{};
      final english = <VoiceOption>[];
      final other = <VoiceOption>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().trim();
        final locale = (item['locale'] ?? item['language'] ?? '').toString().trim().replaceAll('_', '-');
        if (name.isEmpty) continue;
        final key = '$name|$locale';
        if (!seen.add(key)) continue;
        final gender = (item['gender'] ?? '').toString();
        final v = VoiceOption(
          id: name,
          name: name,
          locale: locale.isEmpty ? 'en-US' : locale,
          gender: gender,
          description: 'Installed on this iPhone. Quality depends on the voice downloaded in iOS Settings.',
          tags: ['On-device', if (gender.isNotEmpty) gender],
          engine: 'device',
        );
        if (locale.toLowerCase().startsWith('en')) {
          english.add(v);
        } else {
          other.add(v);
        }
      }
      int cmp(VoiceOption a, VoiceOption b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());
      english.sort(cmp);
      other.sort(cmp);
      return [...english, ...other];
    } catch (_) {
      return const [];
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _prefetchWindow++;
    _prefetchQueue.clear();
    _sleepTimer?.cancel();
    _haltAudio();
    _player?.dispose();
    _setWakelock(false);
    super.dispose();
  }
}

/// A synthesised paragraph clip and, when the engine reports them, its word
/// timings (Edge Neural). Other engines leave [timings] empty and the player
/// falls back to a weighted estimate anchored to the audio clock.
class _Clip {
  final File file;
  final List<WordTiming> timings;
  const _Clip(this.file, this.timings);
}

/// Raw audio bytes from a voice service plus the word timings it reported.
class _Synth {
  final Uint8List audio;
  final List<WordTiming> words;
  const _Synth(this.audio, [this.words = const []]);
}
