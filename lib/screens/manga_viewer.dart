import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/atsu_api.dart';

class MangaViewerScreen extends StatefulWidget {
  final String mangaId;
  final String seriesTitle;
  final AtsuChapter chapter;
  final List<AtsuChapter> chapters;

  const MangaViewerScreen({
    super.key,
    required this.mangaId,
    required this.seriesTitle,
    required this.chapter,
    this.chapters = const [],
  });

  @override
  State<MangaViewerScreen> createState() => _MangaViewerScreenState();
}

class _MangaViewerScreenState extends State<MangaViewerScreen> {
  static const _bg = Color(0xFF07080D);

  late AtsuChapter _chapter;
  AtsuReadChapter? _read;
  bool _loading = true;
  String? _error;
  int _requestId = 0;
  final ScrollController _scroll = ScrollController();
  final Map<int, int> _pageRetry = {};

  @override
  void initState() {
    super.initState();
    _chapter = widget.chapter;
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int get _chapterIndex => widget.chapters.indexWhere((c) => c.id == _chapter.id);

  AtsuChapter? get _prevChapter {
    final i = _chapterIndex;
    if (i <= 0) return null;
    return widget.chapters[i - 1];
  }

  AtsuChapter? get _nextChapter {
    final i = _chapterIndex;
    if (i < 0 || i + 1 >= widget.chapters.length) return null;
    return widget.chapters[i + 1];
  }

  String _label(AtsuChapter c) {
    final t = c.title.trim();
    if (t.isNotEmpty) return t;
    if (c.number > 0) return 'Chapter ${c.number % 1 == 0 ? c.number.toInt() : c.number}';
    return 'Chapter';
  }

  Future<void> _load() async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
      _pageRetry.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      final read = await AtsuApi.readChapter(widget.mangaId, _chapter.id);
      if (!mounted || id != _requestId) return;
      setState(() {
        _read = read;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _goTo(AtsuChapter? chapter) {
    if (chapter == null || _loading) return;
    setState(() => _chapter = chapter);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final read = _read;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final hasPrev = _prevChapter != null;
    final hasNext = _nextChapter != null;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _bg,
        body: Stack(
          children: [
            Positioned.fill(child: _body(read, topInset, bottomInset)),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(6, topInset + 6, 8, 10),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xF20A0C14), Color(0xD90A0C14), Color(0x000A0C14)],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.seriesTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            _label(_chapter),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFFB7BED2), fontSize: 12.5, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Previous chapter',
                      onPressed: hasPrev && !_loading ? () => _goTo(_prevChapter) : null,
                      icon: Icon(Icons.skip_previous_rounded, color: hasPrev ? Colors.white : Colors.white24),
                    ),
                    IconButton(
                      tooltip: 'Next chapter',
                      onPressed: hasNext && !_loading ? () => _goTo(_nextChapter) : null,
                      icon: Icon(Icons.skip_next_rounded, color: hasNext ? Colors.white : Colors.white24),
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

  Widget _body(AtsuReadChapter? read, double topInset, double bottomInset) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
            SizedBox(height: 14),
            Text('Loading pages…', style: TextStyle(color: Color(0xFFB7BED2), fontSize: 13.5)),
          ],
        ),
      );
    }
    if (_error != null || read == null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 120, 28, 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_rounded, color: Color(0xFFB7BED2), size: 40),
              const SizedBox(height: 12),
              Text(
                'Could not load this chapter',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Text(
                _error ?? 'No pages were returned for this chapter.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFB7BED2), fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  _PillButton(label: 'Try again', icon: Icons.refresh_rounded, onTap: _load),
                  if (_prevChapter != null) _PillButton(label: 'Previous chapter', icon: Icons.skip_previous_rounded, onTap: () => _goTo(_prevChapter)),
                  if (_nextChapter != null) _PillButton(label: 'Next chapter', icon: Icons.skip_next_rounded, onTap: () => _goTo(_nextChapter)),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final pages = read.pages;
    final topPad = topInset + 64;
    return ListView.builder(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topPad, bottom: bottomInset + 28),
      itemCount: pages.length + 1,
      itemBuilder: (context, i) {
        if (i == pages.length) return _footer(read);
        final page = pages[i];
        final attempt = _pageRetry[i] ?? 0;
        final ar = page.aspectRatio.isFinite ? page.aspectRatio.clamp(0.25, 2.5).toDouble() : 0.7;
        return AspectRatio(
          aspectRatio: ar,
          child: Image.network(
            page.image,
            key: ValueKey('${page.image}#$attempt'),
            fit: BoxFit.contain,
            width: double.infinity,
            headers: AtsuApi.imageHeaders,
            gaplessPlayback: true,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              final total = progress.expectedTotalBytes;
              final value = total != null && total > 0 ? progress.cumulativeBytesLoaded / total : null;
              return Center(
                child: SizedBox(
                  width: 120,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LinearProgressIndicator(value: value, minHeight: 2.5, color: Colors.white, backgroundColor: Colors.white12),
                      const SizedBox(height: 8),
                      Text('Page ${i + 1}', style: const TextStyle(color: Color(0xFF8E96AD), fontSize: 11.5)),
                    ],
                  ),
                ),
              );
            },
            errorBuilder: (context, error, stack) => Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.image_not_supported_rounded, color: Color(0xFF8E96AD), size: 30),
                    const SizedBox(height: 8),
                    Text(
                      'Page ${i + 1} could not load',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Color(0xFFB7BED2), fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    _PillButton(label: 'Retry page', icon: Icons.refresh_rounded, onTap: () => setState(() => _pageRetry[i] = attempt + 1)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _footer(AtsuReadChapter read) {
    final prev = _prevChapter;
    final next = _nextChapter;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 10),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 3,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 14),
          Text('End of ${_label(_chapter)}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              if (prev != null) _PillButton(label: 'Previous chapter', icon: Icons.skip_previous_rounded, onTap: () => _goTo(prev)),
              if (next != null) _PillButton(label: 'Next chapter', icon: Icons.skip_next_rounded, onTap: () => _goTo(next)),
              if (prev == null && next == null) const Padding(padding: EdgeInsets.only(top: 4), child: Text('No other chapters are listed for this title.', style: TextStyle(color: Color(0xFF8E96AD), fontSize: 12.5))),
            ],
          ),
        ],
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _PillButton({required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      shape: const StadiumBorder(side: BorderSide(color: Color(0x33FFFFFF))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: Colors.white),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}
