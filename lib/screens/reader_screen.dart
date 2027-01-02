import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../core/app_controller.dart';
import '../core/atsu_api.dart';
import '../core/playback.dart';
import '../core/pronunciation.dart';
import '../core/scope.dart';
import '../core/word_timing.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/reading_controls.dart';
import '../widgets/voice_picker.dart';

class ReaderScreen extends StatefulWidget {
  final String bookId;
  const ReaderScreen({super.key, required this.bookId});

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final ItemScrollController _itemScroll = ItemScrollController();
  final ItemPositionsListener _itemPositions = ItemPositionsListener.create();

  AppController? _app;
  PlaybackController? _playback;
  bool _initialized = false;
  bool _autoScrolling = false;
  bool _chapterBusy = false;
  int _lastAutoScrolled = -1;
  int _lastSavedParagraph = -1;
  Timer? _saveDebounce;
  int _doubleTapIndex = -1;
  int _doubleTapChar = 0;

  @override
  void initState() {
    super.initState();
    _itemPositions.itemPositions.addListener(_onPositionsChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = LumenScope.of(context);
    _app = scope.app;
    _playback = scope.playback;
    if (!_initialized) {
      _initialized = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _app?.touchBook(widget.bookId);
      });
    }
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _itemPositions.itemPositions.removeListener(_onPositionsChanged);
    _app?.flush();
    final pb = _playback;
    final id = widget.bookId;
    if (pb != null && pb.bookId == id) {
      // Stop after the route finishes tearing down so listeners are not
      // notified while the widget tree is locked.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (pb.bookId == id) pb.stop(clear: true);
      });
    }
    super.dispose();
  }

  void _onPositionsChanged() {
    if (_autoScrolling || _chapterBusy) return;
    final app = _app;
    if (app == null) return;
    final book = app.bookById(widget.bookId);
    if (book == null || book.paragraphs.isEmpty) return;
    if (_playback?.isActiveFor(book.id) ?? false) return;
    final positions = _itemPositions.itemPositions.value.where((p) => p.itemTrailingEdge > 0.12 && p.itemLeadingEdge < 1.0).toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    if (positions.isEmpty) return;
    final idx = positions.first.index;
    if (idx >= book.paragraphs.length) return;
    if (idx == _lastSavedParagraph) return;
    _lastSavedParagraph = idx;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 650), () {
      final current = _app?.bookById(widget.bookId);
      if (current == null) return;
      if (_playback?.isActiveFor(current.id) ?? false) return;
      _app?.updateProgress(current.id, idx);
    });
  }

  void _scheduleAutoScroll(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_itemScroll.isAttached) return;
      _autoScrolling = true;
      try {
        await _itemScroll.scrollTo(
          index: index,
          alignment: 0.26,
          duration: const Duration(milliseconds: 480),
          curve: Curves.easeInOutCubic,
        );
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 140));
      _autoScrolling = false;
    });
  }

  /// First paragraph render object under [node], so a double-tap can be turned
  /// into a character offset with the exact on-screen text layout.
  static RenderParagraph? _firstParagraph(RenderObject? node) {
    if (node == null) return null;
    if (node is RenderParagraph) return node;
    RenderParagraph? found;
    node.visitChildren((child) {
      found ??= _firstParagraph(child);
    });
    return found;
  }

  /// Characters into [paragraph] at [globalPosition]. [itemContext] has to be
  /// the paragraph item's own context: ScrollablePositionedList hands the
  /// list's context to itemBuilder, which would resolve to the first paragraph
  /// on screen instead of the one that was tapped.
  static int _charAtPoint(BuildContext itemContext, String paragraph, Offset globalPosition) {
    final render = _firstParagraph(itemContext.findRenderObject());
    if (render == null) return 0;
    final pos = render.getPositionForOffset(render.globalToLocal(globalPosition));
    return pos.offset.clamp(0, paragraph.length);
  }

  /// Double-tap on a paragraph: start reading aloud from the word that was
  /// tapped. Everything before that word stays unread. When the paragraph is
  /// already loaded in the player's playlist (cloud voice, same book) only the
  /// player is seeked to the word, so playback carries on without reloading;
  /// otherwise a fresh clip starts from the word.
  Future<void> _speakFromTap(AppController app, PlaybackController playback, Book book, int index, String paragraph) async {
    final tapped = _doubleTapIndex;
    final tappedChar = _doubleTapChar;
    _doubleTapIndex = -1;
    _doubleTapChar = 0;
    if (tapped != index) return;
    final start = wordStartAtChar(paragraph, tappedChar.clamp(0, paragraph.length));
    final handled = await playback.seekToChar(app, book, index, startChar: start, onBookEnd: _handleBookEnd);
    if (!handled) await playback.startAt(app, book, index, onBookEnd: _handleBookEnd, startChar: start);
  }

  void _jumpToParagraph(int index) {
    if (!_itemScroll.isAttached) return;
    try {
      _itemScroll.scrollTo(
        index: index,
        alignment: 0.26,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    } catch (_) {}
  }

  Future<void> _openChapter(ChapterRef chapter, {required bool autoPlay}) async {
    final app = _app;
    final playback = _playback;
    if (app == null || playback == null || _chapterBusy) return;
    final book = app.bookById(widget.bookId);
    final mangaId = book?.atsuMangaId;
    if (book == null || mangaId == null) return;
    setState(() => _chapterBusy = true);
    try {
      if (playback.isActiveFor(book.id)) await playback.stop(clear: true);
      final ch = await AtsuApi.novelChapter(mangaId, chapter.id);
      final updated = app.putBook(
        Book(
          id: book.id,
          title: book.title,
          author: book.author,
          source: BookSource.atsuNovel,
          sourceUrl: book.sourceUrl,
          coverUrl: book.coverUrl,
          atsuMangaId: mangaId,
          currentChapterId: chapter.id,
          currentChapterTitle: chapter.title,
          currentChapterNumber: chapter.number,
          paragraphs: ch.paragraphs,
          chapters: book.chapters,
          paragraphIndex: 0,
        ),
        makeRecent: true,
      );
      _lastAutoScrolled = -1;
      _lastSavedParagraph = -1;
      _autoScrolling = false;
      if (!mounted) return;
      setState(() => _chapterBusy = false);
      if (autoPlay) {
        await playback.startAt(app, updated, 0, onBookEnd: _handleBookEnd);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _chapterBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open chapter: $e')));
    }
  }

  Future<void> _handleBookEnd() async {
    final app = _app;
    if (app == null) return;
    final book = app.bookById(widget.bookId);
    if (book == null || book.source != BookSource.atsuNovel) return;
    final next = book.nextChapter;
    if (next == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You reached the latest available chapter on Atsumaru.')));
      }
      return;
    }
    await _openChapter(next, autoPlay: true);
  }

  void _toggleLibrary(Book book) {
    final app = _app;
    if (app == null) return;
    app.toggleLibrary(book.id);
    final added = app.bookById(book.id)?.inLibrary ?? false;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(added ? 'Saved to Library' : 'Removed from Library'),
        duration: const Duration(milliseconds: 1800),
      ),
    );
  }

  void _openAppearance() {
    final app = _app;
    if (app == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.84,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Reading appearance', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: sheetContext.lc.text, letterSpacing: -0.4)),
                      ),
                      IconButton(tooltip: 'Close', onPressed: () => Navigator.of(sheetContext).pop(), icon: const Icon(Icons.close_rounded)),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    child: AnimatedBuilder(
                      animation: app,
                      builder: (_, _) => ReadingControls(controller: app),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openPronunciation() {
    final app = _app;
    if (app == null) return;
    final palette = ReaderPalettes.resolve(app.readerTheme, Theme.of(context).brightness, customAccent: app.accentColorValue);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: palette.bg,
      builder: (_) => _PronunciationSheet(app: app, palette: palette),
    );
  }

  String? _fontFamily(String id) {
    switch (id) {
      case 'newsreader':
        return 'Newsreader';
      case 'newyork':
        return 'New York';
      case 'georgia':
        return 'Georgia';
      case 'palatino':
        return 'Palatino';
      case 'menlo':
        return 'Menlo';
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = LumenScope.of(context);
    final app = scope.app;
    final playback = scope.playback;
    final book = app.bookById(widget.bookId);
    if (book == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF1B1C20) : const Color(0xFFF8F3E9),
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.menu_book_rounded, size: 42),
                  const SizedBox(height: 12),
                  const Text('This book is no longer available.', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  SoftButton(label: 'Go back', icon: Icons.arrow_back_rounded, onPressed: () => Navigator.of(context).pop()),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final palette = ReaderPalettes.resolve(app.readerTheme, Theme.of(context).brightness, customAccent: app.accentColorValue);
    final textColor = app.readerTextColor != null ? Color(app.readerTextColor!) : palette.text;
    // Read-aloud colours (Apple Books style): spoken text turns bright white in
    // dark palettes, while text speech has not reached yet stays dimmed.
    final spokenColor = spokenTextColor(textColor, dark: palette.dark, custom: app.readerTextColor != null);
    final unreadColor = spokenColor.withValues(alpha: unreadTextOpacity(palette.dark));
    final active = playback.isActiveFor(book.id);
    final len = book.paragraphs.length;
    final currentIndex = active && len > 0 ? playback.index.clamp(0, len - 1) : (len == 0 ? 0 : book.paragraphIndex.clamp(0, len - 1));
    final playing = active && playback.isPlaying;
    final loading = active && playback.isLoading;
    final completed = active && playback.isCompleted;
    // Books that never used text-to-speech keep their normal text colour.
    final hasSpeech = active || book.listenedIndex >= 0;
    // Paragraphs up to [readUpTo] are fully read aloud; when speech is on (or
    // paused inside) a paragraph, its first [partialChars] characters are read.
    final readUpTo = active ? (completed ? len - 1 : playback.index - 1) : book.listenedIndex;
    final partialChars = active && !completed ? playback.spokenChars : -1;
    final initialIndex = active ? playback.index.clamp(0, len == 0 ? 0 : len - 1) : book.paragraphIndex.clamp(0, len == 0 ? 0 : len - 1);

    if (active && (playing || loading) && app.autoScroll && len > 0 && playback.index != _lastAutoScrolled) {
      _lastAutoScrolled = playback.index;
      _scheduleAutoScroll(playback.index.clamp(0, len - 1));
    }

    final overlay = (palette.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: palette.bg,
      systemNavigationBarIconBrightness: palette.dark ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: Scaffold(
        backgroundColor: palette.bg,
        body: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: Column(
                children: [
                  _topBar(context, app, palette, book),
                  Expanded(
                    child: len == 0
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(28),
                              child: Text('This book has no readable text yet.', textAlign: TextAlign.center, style: TextStyle(color: palette.muted, fontSize: 15)),
                            ),
                          )
                        : ScrollablePositionedList.builder(
                            key: ValueKey('${book.id}|${book.currentChapterId ?? 'main'}|${book.paragraphs.length}'),
                            itemScrollController: _itemScroll,
                            itemPositionsListener: _itemPositions,
                            initialScrollIndex: initialIndex,
                            initialAlignment: 0.12,
                            padding: EdgeInsets.fromLTRB(app.horizontalMargin.clamp(10, 56), 16, app.horizontalMargin.clamp(10, 56), 34),
                            itemCount: len + 1,
                            itemBuilder: (context, index) {
                              if (index >= len) {
                                return _chapterFooter(app, playback, palette, book, playing);
                              }
                              final paragraph = book.paragraphs[index];
                              final shading = hasSpeech ? ttsShadingFor(index, readUpTo: readUpTo, partialChars: partialChars) : null;
                              var baseColor = textColor;
                              InlineSpan span = TextSpan(text: paragraph);
                              if (shading != null) {
                                if (shading.read) {
                                  baseColor = spokenColor;
                                } else if (shading.partial && shading.spokenChars > 0) {
                                  // Spoken prefix turns white, the rest stays dimmed.
                                  // Break at a whole-word boundary only, even if a cut
                                  // arrives mid-word from an external source.
                                  final cut = snapToWordEnd(paragraph, shading.spokenChars.clamp(0, paragraph.length));
                                  baseColor = unreadColor;
                                  span = TextSpan(children: [
                                    if (cut > 0) TextSpan(text: paragraph.substring(0, cut), style: TextStyle(color: spokenColor)),
                                    if (cut < paragraph.length) TextSpan(text: paragraph.substring(cut), style: TextStyle(color: unreadColor)),
                                  ]);
                                } else {
                                  baseColor = unreadColor;
                                }
                              }
                              final textStyle = TextStyle(
                                fontFamily: _fontFamily(app.fontId),
                                fontFamilyFallback: app.fontId == 'newyork' ? const ['Georgia'] : null,
                                fontSize: app.fontSize,
                                height: app.lineHeight,
                                fontWeight: app.boldText ? FontWeight.w600 : FontWeight.w400,
                                color: baseColor,
                                letterSpacing: app.fontId == 'newsreader' ? 0.05 : 0.0,
                                decoration: TextDecoration.none,
                                decorationColor: Colors.transparent,
                              );
                              // Builder gives the item its own BuildContext inside
                              // the list item, so the double-tap can be measured
                              // against this paragraph's own rendered text.
                              return Builder(builder: (itemContext) {
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  // A single tap never starts speech. It only marks
                                  // reading progress for books that are not being
                                  // read aloud, so it can live alongside the
                                  // double-tap gesture below.
                                  onTap: () {
                                    if (playback.isActiveFor(book.id)) return;
                                    app.updateProgress(book.id, index);
                                    _lastSavedParagraph = index;
                                  },
                                  onDoubleTapDown: (details) {
                                    _doubleTapIndex = index;
                                    _doubleTapChar = _charAtPoint(itemContext, paragraph, details.globalPosition);
                                  },
                                  // Double-tap any word to start reading aloud from it.
                                  onDoubleTap: () => _speakFromTap(app, playback, book, index, paragraph),
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      child: AnimatedDefaultTextStyle(
                                        duration: const Duration(milliseconds: 220),
                                        curve: Curves.easeOut,
                                        style: textStyle,
                                        child: Text.rich(
                                          span,
                                          textAlign: app.justify ? TextAlign.justify : TextAlign.start,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              });
                            },
                          ),
                  ),
                  _audioBar(context, app, playback, palette, book, currentIndex, playing, loading),
                ],
              ),
            ),
            if (_chapterBusy)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.28),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                      decoration: BoxDecoration(color: palette.bg, borderRadius: BorderRadius.circular(20)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: palette.accent)),
                          const SizedBox(width: 12),
                          Text('Opening chapter…', style: TextStyle(color: palette.text, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context, AppController app, ReaderPalette palette, Book book) {
    final subtitle = book.source == BookSource.atsuNovel && book.currentChapterTitle != null ? book.currentChapterTitle! : book.displayAuthor;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border(bottom: BorderSide(color: palette.muted.withValues(alpha: 0.16))),
      ),
      child: Row(
        children: [
          _ReaderIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', palette: palette, onTap: () => Navigator.of(context).maybePop()),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: palette.text, letterSpacing: -0.2)),
                const SizedBox(height: 1),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, color: palette.muted, fontWeight: FontWeight.w500)),
              ],
            ),
          ),
          _ReaderIconButton(
            icon: book.inLibrary ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
            tooltip: book.inLibrary ? 'Remove from Library' : 'Add to Library',
            palette: palette,
            active: book.inLibrary,
            onTap: () => _toggleLibrary(book),
          ),
          _ReaderIconButton(
            icon: Icons.spellcheck_rounded,
            tooltip: 'Pronunciation guide',
            palette: palette,
            active: app.pronunciations.isNotEmpty,
            onTap: _openPronunciation,
          ),
          _ReaderIconButton(
            icon: Icons.text_fields_rounded,
            tooltip: 'Reading appearance',
            palette: palette,
            onTap: _openAppearance,
          ),
        ],
      ),
    );
  }

  Widget _audioBar(
    BuildContext context,
    AppController app,
    PlaybackController playback,
    ReaderPalette palette,
    Book book,
    int currentIndex,
    bool playing,
    bool loading,
  ) {
    final active = playback.isActiveFor(book.id);
    final len = book.length;
    final error = active ? playback.error : null;
    final accentIcon = ThemeData.estimateBrightnessForColor(palette.accent) == Brightness.dark ? Colors.white : const Color(0xFF0E1220);
    return Container(
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border(top: BorderSide(color: palette.muted.withValues(alpha: 0.18))),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (error != null)
              GestureDetector(
                onTap: playback.clearError,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD94A55).withValues(alpha: palette.dark ? 0.20 : 0.10),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFD94A55).withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 17, color: Color(0xFFE0606B)),
                      const SizedBox(width: 7),
                      Expanded(child: Text(error, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.3, color: palette.text))),
                      const Icon(Icons.close_rounded, size: 16, color: Color(0xFFE0606B)),
                    ],
                  ),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => showVoicePicker(context, app, playback),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                      decoration: BoxDecoration(
                        color: palette.text.withValues(alpha: palette.dark ? 0.08 : 0.055),
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(color: palette.muted.withValues(alpha: 0.22)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.record_voice_over_rounded, size: 18, color: palette.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${app.activeVoiceLabel} · ${app.activeEngineLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: palette.text),
                            ),
                          ),
                          Icon(Icons.expand_less_rounded, size: 18, color: palette.muted),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _sleepChip(context, playback, palette),
                const SizedBox(width: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => showVoicePicker(context, app, playback),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                    decoration: BoxDecoration(
                      color: palette.accent.withValues(alpha: palette.dark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Text('${app.activeSpeed.toStringAsFixed(2)}×', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: palette.accent)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _RoundButton(
                        icon: Icons.skip_previous_rounded,
                        tooltip: 'Previous paragraph',
                        palette: palette,
                        size: 46,
                        enabled: len > 0,
                        onTap: len == 0
                            ? null
                            : () async {
                                if (active) {
                                  await playback.previous(app, book);
                                } else {
                                  final target = (currentIndex - 1).clamp(0, len - 1);
                                  app.updateProgress(book.id, target);
                                  _lastSavedParagraph = target;
                                  _jumpToParagraph(target);
                                }
                              },
                      ),
                      const SizedBox(width: 14),
                      Semantics(
                        button: true,
                        label: loading ? 'Preparing voice' : (playing ? 'Pause reading' : 'Play reading'),
                        child: GestureDetector(
                          onTap: len == 0
                              ? null
                              : () => playback.togglePlay(app, book, currentIndex, onBookEnd: _handleBookEnd),
                          child: Container(
                            width: 58,
                            height: 58,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: palette.accent,
                            ),
                            child: loading
                                ? SizedBox(width: 23, height: 23, child: CircularProgressIndicator(strokeWidth: 2.5, color: accentIcon))
                                : Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: accentIcon, size: 34),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      _RoundButton(
                        icon: Icons.skip_next_rounded,
                        tooltip: 'Next paragraph',
                        palette: palette,
                        size: 46,
                        enabled: len > 0,
                        onTap: len == 0
                            ? null
                            : () async {
                                if (active) {
                                  await playback.next(app, book);
                                } else {
                                  final target = (currentIndex + 1).clamp(0, len - 1);
                                  app.updateProgress(book.id, target);
                                  _lastSavedParagraph = target;
                                  _jumpToParagraph(target);
                                }
                              },
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 104,
                  child: SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                      activeTrackColor: palette.accent,
                      inactiveTrackColor: palette.muted.withValues(alpha: 0.28),
                      thumbColor: palette.accent,
                      overlayColor: palette.accent.withValues(alpha: 0.15),
                    ),
                    child: Slider(
                      value: app.activeSpeed.clamp(0.5, 2.0),
                      min: 0.5,
                      max: 2.0,
                      divisions: 15,
                      onChanged: len == 0 ? null : app.setActiveSpeed,
                      onChangeEnd: (v) {
                        if (active && playing && len > 0) {
                          playback.startAt(app, book, playback.index.clamp(0, len - 1), onBookEnd: _handleBookEnd);
                        }
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 24-hour clock label such as `22:05` for the sleep timer's end time.
  String _clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// Sleep timer control between the voice selector and the speed chip. It
  /// shows the end time (or "End" for the end-of-paragraph mode) when active.
  Widget _sleepChip(BuildContext context, PlaybackController playback, ReaderPalette palette) {
    final on = playback.hasSleepTimer;
    final end = playback.sleepTimerEndsAt;
    final label = end != null ? _clock(end) : (playback.sleepAtParagraphEnd ? 'End' : '');
    return Semantics(
      button: true,
      label: end != null
          ? 'Sleep timer on, pauses at ${_clock(end)}'
          : playback.sleepAtParagraphEnd
              ? 'Sleep timer on, pauses after this paragraph'
              : 'Sleep timer off',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openSleepTimer(context, playback, palette),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: label.isEmpty ? 10 : 11, vertical: 10),
          decoration: BoxDecoration(
            color: palette.text.withValues(alpha: palette.dark ? 0.08 : 0.055),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: on ? palette.accent.withValues(alpha: 0.55) : palette.muted.withValues(alpha: 0.22)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.bedtime_rounded, size: 17, color: on ? palette.accent : palette.muted),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 5),
                Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: palette.accent)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSleepTimer(BuildContext context, PlaybackController playback, ReaderPalette palette) async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: palette.bg,
      showDragHandle: true,
      builder: (sheetContext) {
        final timed = playback.sleepTimerMinutes;
        final para = playback.sleepAtParagraphEnd;
        final end = playback.sleepTimerEndsAt;
        Widget option({required String value, required String label, String? trailing, required bool selected}) {
          return ListTile(
            dense: true,
            onTap: () => Navigator.of(sheetContext).pop(value),
            leading: Icon(selected ? Icons.check_circle_rounded : Icons.circle_outlined, size: 20, color: selected ? palette.accent : palette.muted),
            title: Text(label, style: TextStyle(fontSize: 14.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: palette.text)),
            trailing: trailing == null ? null : Text(trailing, style: TextStyle(fontSize: 12.5, color: palette.muted)),
          );
        }

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Sleep timer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: palette.text)),
                      const SizedBox(height: 2),
                      Text(
                        end != null ? 'Pauses reading at ${_clock(end)}.' : 'Athena pauses reading on its own.',
                        style: TextStyle(fontSize: 12.5, height: 1.35, color: palette.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                option(value: 'off', label: 'Off', selected: !playback.hasSleepTimer),
                for (final m in const [5, 10, 15, 30, 45, 60])
                  option(value: '$m', label: '$m minutes', selected: timed == m && !para),
                option(value: 'paragraph', label: 'End of paragraph', trailing: 'Stops after this one', selected: para),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null) return;
    if (chosen == 'off') {
      playback.setSleepTimer(null);
    } else if (chosen == 'paragraph') {
      playback.setSleepAtParagraphEnd(true);
    } else {
      final minutes = int.tryParse(chosen);
      if (minutes != null) playback.setSleepTimer(Duration(minutes: minutes));
    }
  }

  Widget _chapterFooter(AppController app, PlaybackController playback, ReaderPalette palette, Book book, bool playing) {
    final isAtsu = book.source == BookSource.atsuNovel;
    final next = book.nextChapter;
    final prev = book.previousChapter;
    final canAutoNext = next != null;
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 12),
      child: Column(
        children: [
          Icon(Icons.auto_stories_rounded, size: 24, color: palette.muted),
          const SizedBox(height: 8),
          Text(
            isAtsu ? 'End of chapter' : 'The End',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: palette.text),
          ),
          if (isAtsu && book.currentChapterTitle != null) ...[
            const SizedBox(height: 4),
            Text(book.currentChapterTitle!, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.4, color: palette.muted)),
          ] else if (!isAtsu) ...[
            const SizedBox(height: 4),
            Text('You can head back for something new, or press play to listen again.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, height: 1.4, color: palette.muted)),
          ],
          if (isAtsu) ...[
            if (next != null) ...[
              const SizedBox(height: 14),
              GestureDetector(
                onTap: _chapterBusy ? null : () => _openChapter(next, autoPlay: playing),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: palette.accent,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(canAutoNext && playing ? 'Next chapter is ready' : 'Next chapter', style: TextStyle(color: ThemeData.estimateBrightnessForColor(palette.accent) == Brightness.dark ? Colors.white : const Color(0xFF0E1220), fontWeight: FontWeight.w800, fontSize: 14)),
                      const SizedBox(width: 6),
                      Icon(Icons.arrow_forward_rounded, size: 18, color: ThemeData.estimateBrightnessForColor(palette.accent) == Brightness.dark ? Colors.white : const Color(0xFF0E1220)),
                    ],
                  ),
                ),
              ),
            ] else ...[
              const SizedBox(height: 8),
              Text(
                book.chapters.isEmpty ? 'No further chapters are listed for this title.' : 'You’ve reached the latest available chapter on Atsumaru.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: palette.muted, height: 1.4),
              ),
            ],
            if (prev != null) ...[
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: _chapterBusy ? null : () => _openChapter(prev, autoPlay: false),
                icon: Icon(Icons.arrow_back_rounded, size: 16, color: palette.accent),
                label: Text('Previous chapter', style: TextStyle(color: palette.accent, fontWeight: FontWeight.w700)),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ReaderIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final ReaderPalette palette;
  final VoidCallback? onTap;
  final bool active;
  const _ReaderIconButton({required this.icon, required this.tooltip, required this.palette, this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 42,
            height: 42,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? palette.accent.withValues(alpha: 0.18) : palette.text.withValues(alpha: palette.dark ? 0.07 : 0.045),
            ),
            child: Icon(icon, size: 21, color: active ? palette.accent : palette.text),
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final ReaderPalette palette;
  final double size;
  final bool enabled;
  final VoidCallback? onTap;
  const _RoundButton({required this.icon, required this.tooltip, required this.palette, this.size = 46, this.enabled = true, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: enabled,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: palette.text.withValues(alpha: palette.dark ? 0.08 : 0.055),
            border: Border.all(color: palette.muted.withValues(alpha: 0.20)),
          ),
          child: Icon(icon, size: size * 0.52, color: enabled ? palette.text : palette.muted.withValues(alpha: 0.4)),
        ),
      ),
    );
  }
}

/// Flat sheet for editing the pronunciation guide: each entry maps a written
/// word to the respelling sent to the voice. Highlighting and progress always
/// stay on the written text.
class _PronunciationSheet extends StatefulWidget {
  final AppController app;
  final ReaderPalette palette;
  const _PronunciationSheet({required this.app, required this.palette});

  @override
  State<_PronunciationSheet> createState() => _PronunciationSheetState();
}

class _PronunciationSheetState extends State<_PronunciationSheet> {
  final TextEditingController _word = TextEditingController();
  final TextEditingController _say = TextEditingController();
  String? _error;

  AppController get app => widget.app;
  ReaderPalette get palette => widget.palette;

  @override
  void dispose() {
    _word.dispose();
    _say.dispose();
    super.dispose();
  }

  void _save() {
    final word = _word.text.trim();
    final say = _say.text.trim();
    if (!isValidPronunciationWord(word)) {
      setState(() => _error = 'Type one word, like read or GIF.');
      return;
    }
    if (!isValidRespelling(say)) {
      setState(() => _error = 'Type how it should sound, like red, jif or /ˈrɛd/.');
      return;
    }
    if (!app.setPronunciation(word, say)) {
      setState(() => _error = 'That word or respelling cannot be used.');
      return;
    }
    _word.clear();
    _say.clear();
    setState(() => _error = null);
    FocusScope.of(context).unfocus();
  }

  void _edit(String word, String say) {
    _word.text = word;
    _say.text = say;
    setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: AnimatedBuilder(
          animation: app,
          builder: (context, _) {
            final entries = app.pronunciations.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Pronunciation guide', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: p.text, letterSpacing: -0.4)),
                      ),
                      if (entries.isNotEmpty)
                        TextButton(
                          onPressed: app.clearPronunciations,
                          child: Text('Clear all', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.accent)),
                        ),
                      IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(), icon: Icon(Icons.close_rounded, color: p.text)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    'Choose how a word is said. Write the word, then how it should sound: read -> red, either -> EYE-ther, GIF -> jif. Special characters are kept as written, so respellings like /ˈrɛd/, ə or R&B work too. It applies to new speech, and the text on the page stays exactly as written.',
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: p.muted),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('pronunciation-word'),
                          controller: _word,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          enableSuggestions: false,
                          onSubmitted: (_) => _save(),
                          style: TextStyle(color: p.text, fontSize: 14),
                          decoration: InputDecoration(
                            labelText: 'Word',
                            hintText: 'read or C++',
                            labelStyle: TextStyle(color: p.muted),
                            hintStyle: TextStyle(color: p.muted.withValues(alpha: 0.6)),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('pronunciation-say'),
                          controller: _say,
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          enableSuggestions: false,
                          onSubmitted: (_) => _save(),
                          style: TextStyle(color: p.text, fontSize: 14),
                          decoration: InputDecoration(
                            labelText: 'Say it as',
                            hintText: 'red or /ˈrɛd/',
                            labelStyle: TextStyle(color: p.muted),
                            hintStyle: TextStyle(color: p.muted.withValues(alpha: 0.6)),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                    child: Text(_error!, style: const TextStyle(fontSize: 12, color: Color(0xFFE0606B), fontWeight: FontWeight.w600)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: SizedBox(
                    width: double.infinity,
                    child: SoftButton(label: 'Save pronunciation', icon: Icons.check_rounded, onPressed: _save),
                  ),
                ),
                Divider(height: 1, color: p.muted.withValues(alpha: 0.18)),
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              'No words yet. Add one above and the voice will say it your way.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13.5, height: 1.45, color: p.muted),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final e = entries[i];
                            return Container(
                              padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                              decoration: BoxDecoration(
                                color: p.text.withValues(alpha: p.dark ? 0.06 : 0.04),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: p.muted.withValues(alpha: 0.2)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text.rich(
                                      TextSpan(children: [
                                        TextSpan(text: e.key, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.text)),
                                        TextSpan(text: '  ->  ', style: TextStyle(fontSize: 13, color: p.muted)),
                                        TextSpan(text: e.value, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.accent)),
                                      ]),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Edit pronunciation for ${e.key}',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.edit_rounded, size: 19, color: p.muted),
                                    onPressed: () => _edit(e.key, e.value),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove pronunciation for ${e.key}',
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(Icons.delete_outline_rounded, size: 20, color: p.muted),
                                    onPressed: () => app.removePronunciation(e.key),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
