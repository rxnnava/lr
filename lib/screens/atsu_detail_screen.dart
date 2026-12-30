import 'package:flutter/material.dart';

import '../core/atsu_api.dart';
import '../core/scope.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/glass.dart';
import 'manga_viewer.dart';
import 'reader_screen.dart';

class AtsuDetailScreen extends StatefulWidget {
  final AtsuSeries series;
  const AtsuDetailScreen({super.key, required this.series});

  @override
  State<AtsuDetailScreen> createState() => _AtsuDetailScreenState();
}

class _AtsuDetailScreenState extends State<AtsuDetailScreen> {
  late AtsuSeries _series;
  List<AtsuChapter> _chapters = [];
  bool _loading = true;
  String? _error;
  bool _ascending = true;
  bool _showFullSynopsis = false;
  String? _openingChapterId;
  int _requestId = 0;
  final TextEditingController _filter = TextEditingController();

  @override
  void initState() {
    super.initState();
    _series = widget.series;
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    var series = widget.series;
    try {
      final page = await AtsuApi.seriesPage(widget.series.id);
      series = AtsuSeries(
        id: page.id,
        title: page.title.trim().isNotEmpty && page.title != 'Untitled' ? page.title : widget.series.title,
        poster: page.poster.isNotEmpty ? page.poster : widget.series.poster,
        medium: page.medium.isNotEmpty ? page.medium : widget.series.medium,
        type: page.type.isNotEmpty ? page.type : widget.series.type,
        status: page.status.isNotEmpty ? page.status : widget.series.status,
        year: page.year.isNotEmpty ? page.year : widget.series.year,
        authors: page.authors.isNotEmpty ? page.authors : widget.series.authors,
        rating: page.rating > 0 ? page.rating : widget.series.rating,
        popularity: page.popularity.isNotEmpty ? page.popularity : widget.series.popularity,
        synopsis: page.synopsis.isNotEmpty ? page.synopsis : widget.series.synopsis,
      );
    } catch (_) {
      // The search result already carries enough info to show the page; only
      // the chapter list is essential.
    }
    try {
      final chapters = await AtsuApi.chapters(widget.series.id);
      if (!mounted || id != _requestId) return;
      setState(() {
        _series = series;
        _chapters = chapters;
        _loading = false;
        if (chapters.isEmpty) _error = 'No chapters were returned for this title on Atsumaru.';
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _series = series;
        _loading = false;
        _error = e.toString();
      });
    }
  }

  double _orderKey(AtsuChapter c) => c.number > 0 ? c.number : c.index.toDouble();

  List<AtsuChapter> _ordered({required bool ascending}) {
    final list = [..._chapters];
    list.sort((a, b) {
      var cmp = _orderKey(a).compareTo(_orderKey(b));
      if (cmp == 0) cmp = a.index.compareTo(b.index);
      if (cmp == 0) cmp = a.title.compareTo(b.title);
      return ascending ? cmp : -cmp;
    });
    return list;
  }

  List<ChapterRef> _chapterRefs() {
    final asc = _ordered(ascending: true);
    return [for (var i = 0; i < asc.length; i++) ChapterRef(id: asc[i].id, title: asc[i].title, number: asc[i].number, index: i)];
  }

  String get _bookId => 'atsu-novel-${_series.id}';

  String _chapterLabel(AtsuChapter c) {
    final t = c.title.trim();
    if (t.isNotEmpty) return t;
    if (c.number > 0) return 'Chapter ${c.number % 1 == 0 ? c.number.toInt() : c.number}';
    return 'Chapter';
  }

  Future<void> _openNovel(AtsuChapter chapter) async {
    if (_openingChapterId != null) return;
    final scope = LumenScope.of(context);
    final app = scope.app;
    setState(() => _openingChapterId = chapter.id);
    try {
      final existing = app.bookById(_bookId);
      final sameLoaded = existing != null &&
          existing.source == BookSource.atsuNovel &&
          existing.currentChapterId == chapter.id &&
          existing.paragraphs.isNotEmpty;
      final Book saved;
      if (sameLoaded) {
        saved = app.putBook(existing, makeRecent: true);
      } else {
        final ch = await AtsuApi.novelChapter(_series.id, chapter.id);
        saved = app.putBook(
          Book(
            id: _bookId,
            title: _series.title,
            author: _series.authorLine == 'Unknown author' ? '' : _series.authorLine,
            siteName: 'Atsumaru',
            source: BookSource.atsuNovel,
            sourceUrl: 'https://atsu.moe/manga/${_series.id}',
            coverUrl: _series.poster.isNotEmpty ? _series.poster : null,
            atsuMangaId: _series.id,
            currentChapterId: chapter.id,
            currentChapterTitle: _chapterLabel(chapter),
            currentChapterNumber: chapter.number,
            paragraphs: ch.paragraphs,
            chapters: _chapterRefs(),
            paragraphIndex: 0,
          ),
          makeRecent: true,
        );
      }
      if (!mounted) return;
      setState(() => _openingChapterId = null);
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(bookId: saved.id)));
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      setState(() => _openingChapterId = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not open chapter: $e')));
    }
  }

  void _openManga(AtsuChapter chapter) {
    final asc = _ordered(ascending: true);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MangaViewerScreen(
          mangaId: _series.id,
          seriesTitle: _series.title,
          chapter: chapter,
          chapters: asc,
        ),
      ),
    );
  }

  void _openChapter(AtsuChapter chapter) {
    if (_series.isNovel) {
      _openNovel(chapter);
    } else {
      _openManga(chapter);
    }
  }

  void _startReading() {
    if (_chapters.isEmpty || _openingChapterId != null) return;
    final asc = _ordered(ascending: true);
    if (!_series.isNovel) {
      _openManga(asc.first);
      return;
    }
    final existing = LumenScope.of(context).app.bookById(_bookId);
    if (existing != null && existing.paragraphs.isNotEmpty && existing.currentChapterId != null) {
      final current = _chapters.where((c) => c.id == existing.currentChapterId);
      if (current.isNotEmpty) {
        _openNovel(current.first);
        return;
      }
    }
    _openNovel(asc.first);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final existing = LumenScope.of(context).app.bookById(_bookId);
    final canContinue = _series.isNovel && existing != null && existing.paragraphs.isNotEmpty && existing.currentChapterId != null;
    final filter = _filter.text.trim().toLowerCase();
    final ordered = _ordered(ascending: _ascending)
        .where((ch) => filter.isEmpty || _chapterLabel(ch).toLowerCase().contains(filter) || ch.number.toString() == filter)
        .toList();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ScreenHeader(
              title: _series.title,
              subtitle: _series.isNovel ? 'Light novel · Atsumaru' : 'Manga · Atsumaru',
              leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: () => Navigator.of(context).pop()),
            ),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: _hero(context, c, existing, canContinue)),
                  if (_loading)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator(strokeWidth: 2.5))),
                    )
                  else if (_error != null && _chapters.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyState(
                        icon: Icons.cloud_off_rounded,
                        title: 'Could not load chapters',
                        message: _error!,
                        actions: [SoftButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _load)],
                      ),
                    )
                  else ...[
                    SliverToBoxAdapter(child: _chapterTools(context, c, ordered.length)),
                    if (_error != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                          child: Text(_error!, style: TextStyle(fontSize: 12.5, color: c.danger)),
                        ),
                      ),
                    if (ordered.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
                          child: Center(
                            child: Text(
                              _chapters.isEmpty ? 'No chapters are available for this title yet.' : 'No chapters match your filter.',
                              style: TextStyle(fontSize: 13.5, color: c.subtext),
                            ),
                          ),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 44),
                        sliver: SliverList.builder(
                          itemCount: ordered.length,
                          itemBuilder: (context, i) => _chapterTile(context, c, ordered[i], i, existing),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hero(BuildContext context, LumenColors c, Book? existing, bool canContinue) {
    final s = _series;
    final tags = <String>[
      if (s.medium.isNotEmpty) s.medium,
      if (s.type.isNotEmpty) s.type,
      if (s.status.isNotEmpty) s.status,
      if (s.year.isNotEmpty) s.year,
    ];
    final synopsis = s.synopsis.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CoverArt(title: s.title, imageUrl: s.poster, width: 124, height: 182, radius: 20, titleSize: 16),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 21, height: 1.18, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: c.text)),
                    const SizedBox(height: 6),
                    Text(s.authorLine, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.subtext)),
                    const SizedBox(height: 8),
                    if (s.rating > 0)
                      Row(
                        children: [
                          const Icon(Icons.star_rounded, size: 16, color: Color(0xFFF2B33D)),
                          const SizedBox(width: 3),
                          Text(s.rating.toStringAsFixed(1), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: c.text)),
                          if (s.popularity.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Flexible(child: Text(s.popularity, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.subtext))),
                          ],
                        ],
                      ),
                    const SizedBox(height: 10),
                    Wrap(spacing: 6, runSpacing: 6, children: [for (final t in tags) GlassTag(text: t, color: c.accent2)]),
                  ],
                ),
              ),
            ],
          ),
          if (synopsis.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              synopsis,
              maxLines: _showFullSynopsis ? null : 3,
              overflow: _showFullSynopsis ? TextOverflow.visible : TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, height: 1.48, color: c.subtext),
            ),
            if (synopsis.length > 170)
              GestureDetector(
                onTap: () => setState(() => _showFullSynopsis = !_showFullSynopsis),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(_showFullSynopsis ? 'Show less' : 'Read more', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.accent)),
                ),
              ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: GradientButton(
              label: _openingChapterId != null
                  ? 'Opening chapter…'
                  : _series.isNovel
                      ? (canContinue ? 'Continue reading' : 'Start reading')
                      : 'Read manga',
              icon: _series.isNovel ? Icons.play_arrow_rounded : Icons.image_rounded,
              onPressed: (_loading || _chapters.isEmpty || _openingChapterId != null) ? null : _startReading,
            ),
          ),
          if (canContinue && existing?.currentChapterTitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                'Saved at: ${existing!.currentChapterTitle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: c.subtext),
              ),
            ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  Widget _chapterTools(BuildContext context, LumenColors c, int count) {
    final hasChapters = _chapters.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Chapters', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: c.text))),
              if (hasChapters) Text('$count of ${_chapters.length}', style: TextStyle(fontSize: 12.5, color: c.subtext)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _filter,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: _series.isNovel ? 'Filter chapters by title or number' : 'Filter chapters by number or title',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SoftButton(
                label: _ascending ? 'Oldest first' : 'Newest first',
                icon: _ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                onPressed: () => setState(() => _ascending = !_ascending),
              ),
            ],
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _chapterTile(BuildContext context, LumenColors c, AtsuChapter chapter, int position, Book? existing) {
    final busy = _openingChapterId == chapter.id;
    final isCurrent = existing != null && existing.currentChapterId == chapter.id && existing.paragraphs.isNotEmpty;
    final numText = chapter.number > 0 ? (chapter.number % 1 == 0 ? chapter.number.toInt().toString() : chapter.number.toString()) : '${chapter.index + 1}';
    return GlassPanel(
      margin: const EdgeInsets.only(bottom: 8),
      radius: 17,
      blur: 14,
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      onTap: _openingChapterId != null ? null : () => _openChapter(chapter),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isCurrent ? c.accent.withValues(alpha: 0.22) : c.glassStrong,
              border: Border.all(color: isCurrent ? c.accent.withValues(alpha: 0.5) : c.border),
            ),
            child: busy
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(numText, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: isCurrent ? c.accent : c.text)),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_chapterLabel(chapter), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, height: 1.25, fontWeight: FontWeight.w700, color: c.text)),
                if (isCurrent)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('Current chapter', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: c.accent)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Icon(_series.isNovel ? Icons.play_circle_outline_rounded : Icons.chevron_right_rounded, size: 22, color: c.subtext),
        ],
      ),
    );
  }
}
