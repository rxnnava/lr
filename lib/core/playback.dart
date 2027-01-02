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
import 'neutts_tts.dart';
import 'pronunciation.dart';
import 'supertonic_tts.dart';
import 'wav_join.dart';
import 'word_timing.dart';

/// Paragraph-by-paragraph audiobook player. Cloud voices are synthesized to a
/// cache file and played with just_audio as one growing playlist, so the player
/// hands over from one paragraph's clip to the next by itself with no stop or
/// reload in between; on-device voices use flutter_tts.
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
  String _speakText = ''; // written text for the clip: the paragraph from _baseChar
  List<WordSpan> _speakSpans = const []; // words of _speakText
  SpokenText _spoken = SpokenText.empty; // _speakText with pronunciations applied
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

  /// The run of prepared paragraphs currently loaded into the audio player as
  /// one playlist, so it plays from one clip into the next without stopping to
  /// reload. Playlist slot `s` is paragraph [_queueStart] + s; the run grows
  /// as lookahead clips finish preparing and is dropped whenever audio is
  /// halted or a fresh run is loaded.
  int _queueStart = -1;
  int _queueLength = 0;
  bool _queueReady = false;
  /// Character offset in its paragraph where slot 0's clip begins; non-zero
  /// only when the loaded run started mid-paragraph (after a double-tap).
  int _queueFirstBase = 0;
  bool _queueBusy = false;
  bool _queueDirty = false;
  final List<_Clip> _queueClips = [];
  // Pronunciation snapshot the loaded run was built with, so editing the
  // dictionary mid-run cannot misalign the timeline of the clips still queued.
  Map<String, String> _runPronunciations = const {};

  /// Voice settings the loaded run was built with. If the reader picks another
  /// voice mid-run, the clips already queued (still in the old voice) play out,
  /// but nothing more is appended and any jump re-loads in the new voice.
  String _queueVoice = '';

  /// True while [_timeline] was built from real word timings (Edge Neural);
  /// an estimated timeline is rebuilt when the player reports a new duration.
  bool _timelineMeasured = false;

  /// Test hooks: stand in for the platform audio player so the playlist
  /// transport can be exercised without audio plugins decoding anything.
  @visibleForTesting
  bool debugPretendPlayer = false;

  /// Every load, append, trim, seek, play, pause and stop handed to the audio
  /// player, in order (for example `load:1`, `append:1`, `seek:2`, `play`).
  @visibleForTesting
  final List<String> debugTransportLog = [];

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
    // Arming it cuts the loaded playlist back to the current paragraph so the
    // player comes to rest at the paragraph's end; disarming lets it grow again.
    if (_queueReady) _queueChanged();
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
      // A playlist moves into its next item on its own when a clip ends. The
      // paragraph being read moves with it, so the highlight, saved progress
      // and prefetch window follow the audio without touching the pipeline.
      _player!.currentIndexStream.listen(_handleSlotChanged);
      // An estimated timeline depends on the clip's duration, which for the
      // next item of the playlist only arrives once it becomes current.
      _player!.durationStream.listen((d) {
        if (!_usingPlayer || _timelineMeasured || _currentLength <= 0) return;
        final tl = WordTimeline.estimate(_speakText, d?.inMilliseconds ?? 0, pronunciations: _runPronunciations);
        if (!tl.isEmpty) _timeline = tl;
      });
      // Poll faster than the default 200 ms position stream so the highlight
      // lands on the word being spoken instead of trailing a beat behind.
      _player!.createPositionStream(
        steps: 2000,
        minPeriod: const Duration(milliseconds: 50),
        maxPeriod: const Duration(milliseconds: 80),
      ).listen((pos) {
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
      // The platform reports offsets in the respelled text actually spoken,
      // so map them back to whole-word cuts in the written paragraph.
      _tts!.setProgressHandler((text, start, end, word) {
        if (_usingPlayer || _app?.engine != 'device' || !_playing) return;
        _setSpokenChars(_spoken.displayCutForSpokenEnd(end));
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

  /// Sets the written clip text and derives its spoken (respellings applied)
  /// form and display word spans.
  void _setSpeakText(String written, Map<String, String> pronunciations) {
    _speakText = written;
    _speakSpans = wordSpans(written);
    _spoken = SpokenText.from(written, pronunciations);
  }

  /// Measured timeline from [clip]'s word timings, falling back to the weighted
  /// estimate. [fallbackDurationMs] is used when the clip does not carry its
  /// own PCM duration (MP3 or a test stub).
  WordTimeline _timelineForText(
    String text,
    _Clip? clip,
    Map<String, String> pronunciations, {
    int fallbackDurationMs = 0,
  }) {
    if (clip != null && clip.timings.isNotEmpty) {
      final measured = WordTimeline.fromTimings(text, clip.timings, pronunciations: pronunciations);
      if (measured != null) return measured;
    }
    final duration = (clip != null && clip.durationMs > 0) ? clip.durationMs : fallbackDurationMs;
    return WordTimeline.estimate(text, duration, pronunciations: pronunciations);
  }

  /// Test hook: pretend speech of the active clip reached [chars], counted from
  /// the start of the text being spoken.
  @visibleForTesting
  void debugSetSpokenChars(int chars) => _setSpokenChars(chars);

  /// Test hook: runs the same paragraph-complete path the audio player uses.
  @visibleForTesting
  Future<void> debugCompleteParagraph() => _handleComplete();

  /// Test hook: behaves as if the audio player walked into playlist [slot] by
  /// itself, which is what the native player reports when a clip ends and the
  /// next one in the playlist starts.
  @visibleForTesting
  void debugSlotAdvance(int slot) => _handleSlotChanged(slot);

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

  /// Skips to the word containing [startChar] in paragraph [paragraphIndex]
  /// without reloading when that paragraph is already loaded in the player's
  /// playlist with the same voice and pronunciation dictionary: the player is
  /// seeked straight to the paragraph's slot and the tapped word's start time,
  /// and starts playing. Returns false when the shortcut is not available
  /// (on-device voice, another book, a paragraph outside the loaded run, or
  /// the player refused the seek) so the caller can fall back to [startAt].
  Future<bool> seekToChar(
    AppController app,
    Book book,
    int paragraphIndex, {
    int startChar = 0,
    Future<void> Function()? onBookEnd,
  }) async {
    if (book.paragraphs.isEmpty) return false;
    if (app.engine == 'device' || _bookId != book.id) return false;
    final idx = paragraphIndex.clamp(0, book.paragraphs.length - 1);
    final slot = _slotFor(app, idx);
    if (slot == null) return false;
    final player = _player;
    if (player == null && !debugPretendPlayer) return false;
    final paragraph = book.paragraphs[idx];
    final base = wordStartAtChar(paragraph, startChar.clamp(0, paragraph.length));
    final clip = slot >= 0 && slot < _queueClips.length ? _queueClips[slot] : null;
    // A run that began mid-paragraph holds only that paragraph's suffix in
    // slot 0, so its timeline covers the suffix, not the whole paragraph.
    final clipBase = slot == 0 ? _queueFirstBase.clamp(0, paragraph.length) : 0;
    if (base < clipBase) return false;
    final clipText = clipBase > 0 ? paragraph.substring(clipBase) : paragraph;
    final timeline = _timelineForText(clipText, clip, _runPronunciations, fallbackDurationMs: player?.duration?.inMilliseconds ?? 0);
    // Start of the tapped word inside the clip: the time its highlight begins.
    final rel = base - clipBase;
    var ms = 0;
    if (rel > 0) {
      var found = false;
      for (var i = 0; i < timeline.wordCount; i++) {
        if (timeline.cutChars[i] > rel) {
          ms = timeline.startMs[i];
          found = true;
          break;
        }
      }
      // Without a timeline (no timings and no clip duration yet) the word's
      // time is unknown, so a reload is safer than seeking to the wrong line.
      if (!found) return false;
    }
    final gen = ++_generation;
    _app = app;
    _index = idx;
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = clipBase;
    _setSpeakText(clipText, _runPronunciations);
    _timeline = timeline;
    _timelineMeasured = timeline.measured;
    _spokenChars = base;
    _error = null;
    _loading = false;
    _playing = true;
    _hasPrepared = true;
    _completed = false;
    _deviceDone = false;
    _usingPlayer = false; // slot events are ours until the seek has landed
    _onBookEnd = onBookEnd ?? _onBookEnd;
    _setWakelock(true);
    app.updateProgress(book.id, idx, fromSpeech: true);
    _schedulePrefetch(app, book, idx);
    _notify();
    if (player == null) {
      // Pretend player (tests): record the seek and play the real player makes.
      _transport('seek:$slot');
      if (ms > 0) _transport('seekAt:$slot:$ms');
      _usingPlayer = true;
      _transport('play');
      _notify();
      _queueChanged();
      return true;
    }
    try {
      await player.seek(Duration(milliseconds: ms < 0 ? 0 : ms), index: slot);
      if (gen != _generation) return false;
      try {
        await player.setSpeed(app.engineUsesNativeSpeed ? 1.0 : app.activeSpeed);
      } catch (_) {}
      if (gen != _generation) return false;
      _transport('seek:$slot');
      if (ms > 0) _transport('seekAt:$slot:$ms');
      _usingPlayer = true;
      _notify();
      _transport('play');
      unawaited(player.play().catchError((Object e) {
        if (gen == _generation) _fail(e);
      }));
    } catch (e) {
      if (gen == _generation) _fail(e);
      return false;
    }
    _queueChanged();
    return true;
  }

  /// Shared by [startAt] and the automatic move to the next paragraph. When
  /// [gapless] is true and the paragraph is already loaded in the player's
  /// playlist (the normal case), playback jumps straight to that slot; when its
  /// clip is only in memory, the loading state is skipped; otherwise the usual
  /// loading state is shown while the voice is prepared.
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
    final base = wordStartAtChar(paragraph, startChar.clamp(0, paragraph.length));
    // The paragraph is already sitting in the player's playlist: skip to its
    // slot so playback crosses over with no stop, reload or gap. A mid-
    // paragraph start speaks a different clip, so it takes the fresh path.
    if (gapless && base == 0 && app.engine != 'device' && _bookId == book.id) {
      final slot = _slotFor(app, idx);
      if (slot != null) {
        await _jumpToSlot(app, book, idx, slot, onBookEnd: onBookEnd);
        return;
      }
    }
    final audioReady = gapless && app.engine != 'device' && _clips.containsKey(_cacheKey(app, paragraph));
    final gen = ++_generation;
    _haltAudio();
    _app = app;
    _bookId = book.id;
    _index = idx;
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = base;
    _runPronunciations = Map<String, String>.from(app.pronunciations);
    _setSpeakText(base > 0 ? paragraph.substring(base) : paragraph, _runPronunciations);
    _timeline = WordTimeline.empty;
    _timelineMeasured = false;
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

  /// Playlist slot holding paragraph [idx], or null when that paragraph is not
  /// part of the loaded run (no queue, out of range, or the run was built with
  /// a different voice).
  int? _slotFor(AppController app, int idx) {
    if (!_queueReady || _queueStart < 0) return null;
    final slot = idx - _queueStart;
    if (slot < 0 || slot >= _queueLength) return null;
    // Voice changed since the run was loaded: the queued clip is in the old
    // voice, so the paragraph has to be loaded afresh.
    if (_voiceKey(app) != _queueVoice) return null;
    return slot;
  }

  /// Everything in the clip cache key except the text: the engine and voice
  /// settings a clip is spoken with.
  String _voiceKey(AppController app) => _cacheKey(app, '');

  /// Records one audio-player operation for tests driving the pretend player.
  void _transport(String op) {
    if (debugPretendPlayer) debugTransportLog.add(op);
  }

  /// Drops the paragraph run loaded in the player (the native playlist itself
  /// is replaced or torn down by whoever halted the audio).
  void _resetQueue() {
    _queueStart = -1;
    _queueLength = 0;
    _queueReady = false;
    _queueDirty = false;
    _queueFirstBase = 0;
    _queueClips.clear();
  }

  /// Moves playback to paragraph [idx], which is already loaded at playlist
  /// slot [slot]. The player is only seeked (and resumed when it was playing);
  /// the loaded run and its native clip-to-clip hand-off stay untouched, so
  /// there is no stop, reload or gap. Used by the skip button and when a run
  /// has to be jumped over.
  Future<void> _jumpToSlot(
    AppController app,
    Book book,
    int idx,
    int slot, {
    Future<void> Function()? onBookEnd,
  }) async {
    final paragraph = book.paragraphs[idx];
    final wasPlaying = _playing;
    final gen = ++_generation;
    _app = app;
    _index = idx;
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = 0;
    _setSpeakText(paragraph, _runPronunciations);
    _timeline = WordTimeline.empty;
    _timelineMeasured = false;
    _spokenChars = 0;
    _error = null;
    _loading = false;
    _playing = wasPlaying;
    _hasPrepared = true;
    _usingPlayer = false; // slot events are ours until the seek has landed
    _deviceDone = false;
    _completed = false;
    _onBookEnd = onBookEnd ?? _onBookEnd;
    _setWakelock(wasPlaying);
    app.updateProgress(book.id, idx, fromSpeech: wasPlaying);
    _schedulePrefetch(app, book, idx);
    _notify();
    final player = _player;
    if (player == null) {
      // Pretend player (tests): record the jump the real player would make.
      _transport('seek:$slot');
      if (wasPlaying) _transport('play');
      _usingPlayer = wasPlaying;
      _notify();
      _queueChanged();
      return;
    }
    try {
      await player.seek(Duration.zero, index: slot);
      if (gen != _generation) return;
      final clip = slot >= 0 && slot < _queueClips.length ? _queueClips[slot] : null;
      final timeline = _timelineForText(paragraph, clip, _runPronunciations, fallbackDurationMs: player.duration?.inMilliseconds ?? 0);
      _timelineMeasured = timeline.measured;
      _timeline = timeline;
      try {
        await player.setSpeed(app.engineUsesNativeSpeed ? 1.0 : app.activeSpeed);
      } catch (_) {}
      if (gen != _generation) return;
      _transport('seek:$slot');
      _usingPlayer = wasPlaying;
      if (wasPlaying) {
        _notify();
        _transport('play');
        unawaited(player.play().catchError((Object e) {
          if (gen == _generation) _fail(e);
        }));
      } else {
        _notify();
      }
    } catch (e) {
      if (gen == _generation) _fail(e);
      return;
    }
    _queueChanged();
  }

  Future<void> _playCurrent(AppController app, Book book, int idx, int gen, int baseChar) async {
    final paragraph = book.paragraphs[idx];
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = baseChar.clamp(0, paragraph.length);
    _setSpeakText(_baseChar > 0 ? paragraph.substring(_baseChar) : paragraph, _runPronunciations);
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
        await tts.speak(_spoken.spoken);
        return;
      }

      final clip = await _getClip(app, text, idx);
      if (gen != _generation || _pausedDuringSwap()) return;
      final player = _player;
      if (player == null && !debugPretendPlayer) throw StateError('Audio playback is not available.');
      _usingPlayer = false;
      // Load this paragraph together with every following paragraph whose clip
      // is already prepared, as one playlist. The player then hands over from
      // one clip to the next by itself, so paragraphs follow each other with
      // no stop, reload or gap; later clips are appended as they arrive.
      final files = <_Clip>[clip, ..._preparedRun(app, book, idx)];
      _resetQueue();
      _queueClips.addAll(files);
      if (player != null) {
        await player.setAudioSources(
          [for (final c in files) AudioSource.file(c.file.path)],
          initialIndex: 0,
          initialPosition: Duration.zero,
        );
      }
      if (gen != _generation || _pausedDuringSwap()) return;
      _queueStart = idx;
      _queueLength = files.length;
      _queueFirstBase = baseChar.clamp(0, paragraph.length);
      _queueVoice = _voiceKey(app);
      _queueReady = true;
      _transport('load:${files.length}');
      // Engines without a native speed parameter synthesise at 1.0 and the
      // player scales the playback rate; positionStream stays in clip time,
      // so word timings and estimates keep matching the speech.
      if (player != null) {
        try {
          await player.setSpeed(app.engineUsesNativeSpeed ? 1.0 : app.activeSpeed);
        } catch (_) {}
        if (gen != _generation || _pausedDuringSwap()) return;
      }
      final timeline = _timelineForText(text, clip, _runPronunciations, fallbackDurationMs: player?.duration?.inMilliseconds ?? 0);
      _timelineMeasured = timeline.measured;
      _timeline = timeline;
      _hasPrepared = true;
      _usingPlayer = true;
      _loading = false;
      _playing = true;
      _notify();
      _setWakelock(true);
      _transport('play');
      if (player != null) {
        unawaited(player.play().catchError((Object e) {
          if (gen == _generation) _fail(e);
        }));
      }
      // Keep the run growing as the lookahead clips finish preparing.
      _queueChanged();
    } catch (e) {
      if (gen == _generation) _fail(e);
    }
  }

  /// Prepared clips for the paragraphs right after [idx], in order, stopping
  /// at the first one that still has to be synthesised.
  List<_Clip> _preparedRun(AppController app, Book book, int idx) {
    final out = <_Clip>[];
    for (var i = idx + 1; i < book.paragraphs.length; i++) {
      final clip = _clips[_cacheKey(app, book.paragraphs[i])];
      if (clip == null) break;
      out.add(clip);
    }
    return out;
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
      _runPronunciations = Map<String, String>.from(app.pronunciations);
      _setSpeakText(_speakText, _runPronunciations);
      _spokenChars = _baseChar;
      _loading = false;
      _playing = true;
      _notify();
      _setWakelock(true);
      try {
        await tts.speak(_spoken.spoken);
      } catch (e) {
        if (gen == _generation) _fail(e);
      }
      return;
    }
    final player = _player;
    if (player == null && !debugPretendPlayer) return;
    _completed = false;
    _usingPlayer = true;
    _playing = true;
    // A native clip hand-off that happened while the player was pausing may
    // have been missed (slot events are ignored while not using the player),
    // so make the paragraph match the slot playback is about to resume on.
    if (_queueReady) _handleSlotChanged(player?.currentIndex);
    if (!_playing) return;
    _notify();
    _setWakelock(true);
    _transport('play');
    if (player == null) return;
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
    _transport('pause');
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
    // The run of loaded clips has played out (or finished on-device); moving
    // on reloads from the paragraph's own clip.
    _resetQueue();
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
          _runPronunciations = Map<String, String>.from(app.pronunciations);
          _setSpeakText(_currentText, _runPronunciations);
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
    _resetQueue();
    _transport('stop');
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
      _runPronunciations = const {};
      _setSpeakText('', const {});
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

  /// Cache key covering the engine, its voice settings, the pronunciation
  /// dictionary and the spoken text. Bumped to v4 so all engines ship their
  /// clips with word timings and respellings.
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
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        voice = '${app.neuttsVoice}|${app.hfToken.isEmpty ? 'anon' : 'token'}';
        break;
      case 'device':
        voice = '${app.deviceVoiceName}|${app.deviceVoiceLocale}';
        break;
      default:
        voice = '${app.elevenVoiceId}|${app.elevenModel}|${app.elevenSpeed.toStringAsFixed(2)}';
    }
    // Pronunciations change what the voice says for the same written text, so
    // the dictionary signature is part of the key and respelled words land in
    // their own cache entries.
    final spoken = SpokenText.from(text, app.pronunciations).spoken;
    return sha1.convert(utf8.encode('v5|${app.engine}|$voice|${pronunciationSignature(app.pronunciations)}|$spoken')).toString();
  }

  /// Edge, Callum-like (which runs on Edge Neural) and ElevenLabs return MP3;
  /// every other cloud engine returns WAV. Playback speed for the Space and
  /// Callum-like engines is applied by the player, so it is deliberately not
  /// part of the key.
  String _clipExtension(String engine) => (engine == 'edge' || engine == 'eleven' || engine == 'callum') ? 'mp3' : 'wav';

  /// Engines whose service reports word timings that ship as a sidecar file.
  bool _hasWordTimings(String engine) =>
      engine == 'edge' ||
      engine == 'callum' ||
      engine == 'neutts' ||
      engine == 'neutts_nano' ||
      engine == 'neutts_air' ||
      engine == 'neutts_2e' ||
      engine == 'eleven';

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
      final durationMs = ext == 'wav' ? wavDurationMs(await file.readAsBytes()) : 0;
      final clip = _Clip(file, needsWords ? await _readWords(wordsFile) : const [], durationMs);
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
    // The voice is given the respelled text; the clip is still filed under the
    // written text so highlighting and progress stay on the paragraph.
    final spoken = SpokenText.from(text, app.pronunciations).spoken;
    final stub = debugSynth;
    if (stub != null) {
      // Tests replace the voice service with a stub; the bytes still take the
      // same file-writing path as a real clip.
      bytes = await stub(app, spoken);
    } else {
      final synth = await _synthesizeFromService(app, spoken);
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
    return _Clip(out, words, wavDurationMs(bytes));
  }

  /// Asks the engine's voice service for one paragraph's raw audio. [spoken]
  /// is the paragraph with pronunciation respellings applied; that is what the
  /// voice actually says. Engines that report word timings return them too.
  Future<_Synth> _synthesizeFromService(AppController app, String spoken) async {
    switch (app.engine) {
      case 'callum':
        final preset = CallumTts.presetById(app.callumPresetId);
        final result = await EdgeTts.synthesize(
          text: spoken,
          voice: CallumTts.voiceId,
          ratePercent: preset.ratePercent,
          pitchHz: preset.pitchHz,
        );
        return _Synth(result.audio, result.words);
      case 'kokoro':
        return _Synth(await KokoroTts.synthesize(text: spoken, voice: app.kokoroVoice, speed: app.kokoroSpeed));
      case 'kitten':
        return _Synth(await KittenTts.synthesize(text: spoken, voice: app.kittenVoice));
      case 'supertonic':
        return _Synth(await SupertonicTts.synthesize(text: spoken, voice: app.supertonicVoice));
      case 'neutts':
      case 'neutts_nano':
      case 'neutts_air':
      case 'neutts_2e':
        // A clone carries its own sample and transcript and is routed to the
        // best backend for its language (Air / Nano / Mini 1); built-in
        // voices use the selected model. The Hugging Face token, when set, is
        // only used by the ZeroGPU models.
        final result = await NeuttsTts.synthesize(
          text: spoken,
          voice: app.neuttsVoice,
          clone: app.activeNeuttsClone,
          engine: app.engine,
          token: app.hfToken.isEmpty ? null : app.hfToken,
        );
        return _Synth(result.audio, result.words);
      case 'chatterbox':
        return _Synth(await ChatterboxTts.synthesize(text: spoken, token: app.hfToken.trim().isEmpty ? null : app.hfToken.trim()));
      case 'eleven':
        final result = await ElevenLabsApi.synthesizeWithTimings(
          apiKey: app.elevenApiKey,
          voiceId: app.elevenVoiceId,
          text: spoken,
          modelId: app.elevenModel,
          speed: app.elevenSpeed,
        );
        return _Synth(result.audio, result.words);
      default:
        final result = await EdgeTts.synthesize(
          text: spoken,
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
          // A freshly prepared clip may be the very next one the player needs,
          // so let the loaded playlist grow straight away.
          if (_queueReady) _queueChanged();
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

  // ------------------------------------------------------------ playlist queue
  /// Asks for the loaded playlist to be brought in line with what has been
  /// prepared: clips following the loaded run are appended to it. Calls made
  /// while a pass is already running collapse into one more pass after it.
  void _queueChanged() {
    if (_queueBusy) {
      _queueDirty = true;
      return;
    }
    unawaited(_reconcileQueue());
  }

  Future<void> _reconcileQueue() async {
    _queueBusy = true;
    try {
      do {
        _queueDirty = false;
        final app = _app;
        final book = app?.bookById(_bookId ?? '');
        if (app != null && book != null) await _reconcileQueueOnce(app, book);
      } while (_queueDirty);
    } finally {
      _queueBusy = false;
    }
  }

  Future<void> _reconcileQueueOnce(AppController app, Book book) async {
    final player = _player;
    if (!_queueReady || app.engine == 'device' || _queueStart < 0) return;
    if (player == null && !debugPretendPlayer) return;
    // A run loaded with an older voice is never extended.
    if (_voiceKey(app) != _queueVoice) return;
    final gen = _generation;
    // "End of paragraph" sleep: the player must run out of clips at the end of
    // the current paragraph so the ordinary completion path parks playback on
    // the next one, paused, without the playlist rolling into it.
    if (_sleepAtParagraphEnd) {
      final keep = (_index - _queueStart + 1).clamp(0, _queueLength);
      if (keep < _queueLength) {
        var trimmed = true;
        if (player != null) {
          try {
            await player.removeAudioSourceRange(keep, _queueLength);
          } catch (_) {
            // Leave the bookkeeping alone; the slot-change handler still
            // pauses at the boundary if the player walks into the next item.
            trimmed = false;
          }
        }
        if (gen != _generation || !_queueReady) return;
        if (trimmed) {
          _queueLength = keep;
          if (_queueClips.length > keep) _queueClips.removeRange(keep, _queueClips.length);
          _transport('trim:$keep');
        }
      }
      return;
    }
    while (gen == _generation && _queueReady && _queueStart >= 0 && !_sleepAtParagraphEnd) {
      final next = _queueStart + _queueLength;
      if (next >= book.paragraphs.length) break;
      final clip = _clips[_cacheKey(app, book.paragraphs[next])];
      if (clip == null) break;
      if (player != null) {
        try {
          await player.addAudioSource(AudioSource.file(clip.file.path));
        } catch (_) {
          // The playlist could not be extended. Stop tracking it; once the
          // loaded run plays out, the completion path loads afresh.
          if (gen == _generation) _resetQueue();
          return;
        }
      } else {
        await Future<void>.delayed(Duration.zero);
      }
      if (gen != _generation || !_queueReady) return;
      _queueClips.add(clip);
      _queueLength++;
      _transport('append:$next');
    }
  }

  /// The player walked into the next item of its playlist by itself: this is
  /// the native clip-to-clip hand-off. The paragraph being read follows the
  /// slot the player landed on while the play state, the audio pipeline and
  /// the loaded run stay exactly as they are, so nothing stops or reloads.
  void _handleSlotChanged(int? slot) {
    if (!_usingPlayer || _completing || !_queueReady || slot == null || _queueStart < 0) return;
    final app = _app;
    final book = app?.bookById(_bookId ?? '');
    if (app == null || book == null) return;
    final pi = _queueStart + slot;
    // Only a step forward onto the next paragraph counts. A seek this
    // controller started itself lands on the paragraph already recorded.
    if (pi != _index + 1 || pi < 0 || pi >= book.paragraphs.length) return;
    _enterQueuedParagraph(app, book, pi);
  }

  /// Records that the player is now playing paragraph [pi] from the loaded
  /// playlist: fills in its text, timeline and saved progress without loading
  /// anything, because the audio for it is already playing.
  void _enterQueuedParagraph(AppController app, Book book, int pi) {
    final paragraph = book.paragraphs[pi];
    final sleeping = _sleepAtParagraphEnd;
    _index = pi;
    _currentLength = paragraph.length;
    _currentText = paragraph;
    _baseChar = 0;
    _setSpeakText(paragraph, _runPronunciations);
    _timeline = WordTimeline.empty;
    _timelineMeasured = false;
    // The clip actually queued in the run is the one whose timings line up
    // with what the player is about to say for this paragraph.
    final slot = pi - _queueStart;
    final clip = slot >= 0 && slot < _queueClips.length ? _queueClips[slot] : _clips[_cacheKey(app, paragraph)];
    final timeline = _timelineForText(paragraph, clip, _runPronunciations, fallbackDurationMs: _player?.duration?.inMilliseconds ?? 0);
    _timelineMeasured = timeline.measured;
    _timeline = timeline;
    _spokenChars = 0;
    _error = null;
    _hasPrepared = true;
    _completed = false;
    app.updateProgress(book.id, pi, fromSpeech: !sleeping);
    if (sleeping) {
      // The playlist rolled into this paragraph before it could be trimmed
      // (the native trim was refused or too slow). Park on it, paused, the
      // same way the end-of-paragraph completion path does.
      _sleepAtParagraphEnd = false;
      _playing = false;
      _loading = false;
      _hasPrepared = false;
      _usingPlayer = false;
      _setWakelock(false);
      _transport('pause');
      try {
        unawaited(_player?.pause());
      } catch (_) {}
      _notify();
      return;
    }
    _schedulePrefetch(app, book, pi);
    _notify();
    _queueChanged();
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
/// timings. [durationMs] is the clip's own PCM duration for WAV clips (0 for
/// MP3 or test stubs); when timings are missing the player falls back to a
/// weighted estimate anchored to the clip duration and the audio clock.
class _Clip {
  final File file;
  final List<WordTiming> timings;
  final int durationMs;
  const _Clip(this.file, this.timings, [this.durationMs = 0]);
}

/// Raw audio bytes from a voice service plus the word timings it reported.
class _Synth {
  final Uint8List audio;
  final List<WordTiming> words;
  const _Synth(this.audio, [this.words = const []]);
}
