import 'package:flutter/material.dart';

import '../core/atsu_api.dart';
import '../theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/glass.dart';
import 'atsu_detail_screen.dart';

class AtsuScreen extends StatefulWidget {
  final VoidCallback onOpenSettings;
  const AtsuScreen({super.key, required this.onOpenSettings});

  @override
  State<AtsuScreen> createState() => _AtsuScreenState();
}

class _AtsuScreenState extends State<AtsuScreen> {
  static const _suggestions = ['Re:Zero', 'Overlord', 'Tensura', 'Spice and Wolf', 'Classroom of the Elite', 'The Beginning After the End'];

  static const int _pageSize = 24;

  final TextEditingController _search = TextEditingController(text: 'Re:Zero');
  String _mode = 'novel'; // novel | manga
  List<AtsuSeries> _results = [];
  bool _loading = true;
  bool _hasSearched = false;
  String? _error;
  int _requestId = 0;

  // Genre browsing: when [_genre] is set the grid shows that genre's most
  // popular titles instead of a search result.
  AtsuGenre? _genre;
  List<AtsuGenre> _genres = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _runSearch(name: 'Re:Zero'));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _runSearch({String? name}) async {
    if (name != null) _search.text = name;
    final q = _search.text.trim();
    FocusManager.instance.primaryFocus?.unfocus();
    if (q.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Type a light novel or manga title to search.')));
      return;
    }
    final id = ++_requestId;
    setState(() {
      _genre = null;
      _loading = true;
      _loadingMore = false;
      _error = null;
      _hasSearched = true;
      _page = 1;
      _hasMore = false;
    });
    try {
      final list = await AtsuApi.search(q);
      if (!mounted || id != _requestId) return;
      setState(() {
        _results = list;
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

  void _retry() {
    final genre = _genre;
    if (genre != null) {
      _loadGenre(genre);
    } else {
      _runSearch();
    }
  }

  Future<void> _openGenrePicker() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showModalBottomSheet<AtsuGenre>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _GenrePickerSheet(
        mode: _mode,
        selectedId: _genre?.id,
        initial: _genres,
        onLoaded: (list) => _genres = list,
      ),
    );
    if (picked == null || !mounted) return;
    await _loadGenre(picked);
  }

  Future<void> _loadGenre(AtsuGenre genre) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final id = ++_requestId;
    setState(() {
      _genre = genre;
      _loading = true;
      _loadingMore = false;
      _error = null;
      _hasSearched = false;
      _results = [];
      _page = 1;
      _hasMore = false;
    });
    try {
      final list = await AtsuApi.byGenre(genreId: genre.id, novel: _mode == 'novel', page: 1, limit: _pageSize);
      if (!mounted || id != _requestId) return;
      setState(() {
        _results = list;
        _loading = false;
        _page = 1;
        _hasMore = list.length >= _pageSize;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _loadMore() async {
    final genre = _genre;
    if (genre == null || _loading || _loadingMore || !_hasMore) return;
    final id = _requestId;
    final next = _page + 1;
    setState(() => _loadingMore = true);
    try {
      final list = await AtsuApi.byGenre(genreId: genre.id, novel: _mode == 'novel', page: next, limit: _pageSize);
      if (!mounted || id != _requestId) return;
      final seen = _results.map((s) => s.id).toSet();
      setState(() {
        _loadingMore = false;
        _page = next;
        _hasMore = list.length >= _pageSize;
        _results = [..._results, ...list.where((s) => seen.add(s.id))];
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not load more titles (${e.toString()})')));
    }
  }

  void _clearGenre() {
    final q = _search.text.trim();
    if (q.isNotEmpty) {
      _runSearch();
      return;
    }
    _requestId++;
    setState(() {
      _genre = null;
      _results = [];
      _loading = false;
      _loadingMore = false;
      _error = null;
      _hasSearched = false;
      _hasMore = false;
      _page = 1;
    });
  }

  void _openDetail(AtsuSeries s) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AtsuDetailScreen(series: s)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final filtered = _results.where((s) => _mode == 'novel' ? s.isNovel : !s.isNovel).toList();
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          ScreenHeader(
            title: 'Atsu',
            subtitle: 'Light novels read aloud & manga from Atsumaru',
            actions: [GlassIconButton(icon: Icons.settings_rounded, tooltip: 'Settings', onPressed: widget.onOpenSettings)],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: GlassSegmented<String>(
              values: const ['novel', 'manga'],
              selected: _mode,
              label: (v) => v == 'novel' ? 'Light novels' : 'Manga',
              onChanged: (v) {
                if (v == _mode) return;
                setState(() => _mode = v);
                final genre = _genre;
                if (genre != null) _loadGenre(genre);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _runSearch(),
                    decoration: InputDecoration(
                      hintText: 'Search Atsumaru titles',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() => _search.clear()),
                      ),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GradientButton(label: 'Search', icon: Icons.search_rounded, compact: true, onPressed: _loading ? null : () => _runSearch()),
              ],
            ),
          ),
          if (_genre != null)
            _genreBar(context, c)
          else
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: _suggestions.length + 1,
                separatorBuilder: (_, _) => const SizedBox(width: 7),
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return GlassChip(
                      onTap: _openGenrePicker,
                      radius: 11,
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.category_rounded, size: 14, color: c.accent),
                          const SizedBox(width: 5),
                          Text('Browse genres', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.accent)),
                        ],
                      ),
                    );
                  }
                  final s = _suggestions[i - 1];
                  return GlassChip(
                    onTap: () => _runSearch(name: s),
                    radius: 11,
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    child: Text(s, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.subtext)),
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 13, color: c.subtext),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Atsumaru is a third-party source and can be slow or blocked on some networks.',
                    style: TextStyle(fontSize: 11.2, color: c.subtext, height: 1.3),
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: _body(context, filtered)),
        ],
      ),
    );
  }

  Widget _genreBar(BuildContext context, LumenColors c) {
    final genre = _genre!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 2),
      child: Row(
        children: [
          Expanded(
            child: GlassPanel(
              radius: 13,
              blur: 12,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(Icons.category_rounded, size: 15, color: c.accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(genre.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: c.text)),
                  ),
                  Text('${_results.length}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.subtext)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          SoftButton(label: 'Change', icon: Icons.tune_rounded, onPressed: _loading ? null : _openGenrePicker),
          const SizedBox(width: 6),
          GlassIconButton(icon: Icons.close_rounded, tooltip: 'Clear genre', size: 38, onPressed: _clearGenre),
        ],
      ),
    );
  }

  Widget _footer(LumenColors c) {
    if (_loadingMore) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
          const SizedBox(width: 9),
          Text('Loading more…', style: TextStyle(fontSize: 12.5, color: c.subtext)),
        ],
      );
    }
    if (_hasMore) {
      return SoftButton(label: 'Load more', icon: Icons.expand_more_rounded, onPressed: _loadMore);
    }
    return Text('That is everything in ${_genre!.name}.', style: TextStyle(fontSize: 12.5, color: c.subtext));
  }

  Widget _body(BuildContext context, List<AtsuSeries> filtered) {
    final c = context.lc;
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2.5),
            const SizedBox(height: 12),
            Text(_genre != null ? 'Loading ${_genre!.name} titles…' : 'Searching Atsumaru…', style: TextStyle(fontSize: 13, color: c.subtext)),
          ],
        ),
      );
    }
    if (_error != null) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: 'Could not load Atsumaru',
        message: '$_error',
        actions: [SoftButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _retry)],
      );
    }
    if (filtered.isEmpty && _genre != null) {
      return EmptyState(
        icon: Icons.category_rounded,
        title: 'No ${_mode == 'novel' ? 'light novels' : 'manga'} in ${_genre!.name} yet',
        message: 'Try another genre, change the format above, or search for a title instead.',
        actions: [
          SoftButton(label: 'Change genre', icon: Icons.tune_rounded, onPressed: _openGenrePicker),
          SoftButton(label: 'Clear genre', icon: Icons.close_rounded, onPressed: _clearGenre),
        ],
      );
    }
    if (filtered.isEmpty) {
      return EmptyState(
        icon: _mode == 'novel' ? Icons.auto_stories_rounded : Icons.image_rounded,
        title: _mode == 'novel' ? 'No light novels found' : 'No manga found',
        message: _hasSearched
            ? 'Try another title, or switch between Light novels and Manga. Novel results are titles Atsumaru marks as “Novel”.'
            : 'Search for a title to begin.',
        actions: [
          if (_mode == 'novel') SoftButton(label: 'Switch to Manga', icon: Icons.swap_horiz_rounded, onPressed: () => setState(() => _mode = 'manga')),
          if (_mode == 'manga') SoftButton(label: 'Switch to Light novels', icon: Icons.swap_horiz_rounded, onPressed: () => setState(() => _mode = 'novel')),
        ],
      );
    }
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 210,
              mainAxisSpacing: 16,
              crossAxisSpacing: 14,
              childAspectRatio: 0.52,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) {
                final s = filtered[i];
                return _AtsuCard(series: s, onTap: () => _openDetail(s));
              },
              childCount: filtered.length,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: _genre == null
              ? const SizedBox(height: 126)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 126),
                  child: Center(child: _footer(c)),
                ),
        ),
      ],
    );
  }
}

/// Bottom sheet listing Atsumaru genres. Pops with the chosen [AtsuGenre].
class _GenrePickerSheet extends StatefulWidget {
  final String mode;
  final String? selectedId;
  final List<AtsuGenre> initial;
  final ValueChanged<List<AtsuGenre>> onLoaded;

  const _GenrePickerSheet({required this.mode, required this.selectedId, required this.initial, required this.onLoaded});

  @override
  State<_GenrePickerSheet> createState() => _GenrePickerSheetState();
}

class _GenrePickerSheetState extends State<_GenrePickerSheet> {
  late List<AtsuGenre> _genres;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _genres = widget.initial;
    if (_genres.isEmpty) _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await AtsuApi.genres();
      if (!mounted) return;
      widget.onLoaded(list);
      setState(() {
        _genres = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Browse by genre', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: c.text)),
                        const SizedBox(height: 2),
                        Text(
                          widget.mode == 'novel' ? 'Most popular light novels in each genre' : 'Most popular manga in each genre',
                          style: TextStyle(fontSize: 12.5, color: c.subtext),
                        ),
                      ],
                    ),
                  ),
                  GlassIconButton(icon: Icons.close_rounded, tooltip: 'Close', size: 36, onPressed: () => Navigator.of(context).pop()),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(child: _content(c)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(LumenColors c) {
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(strokeWidth: 2.5),
              const SizedBox(height: 12),
              Text('Loading genres…', style: TextStyle(fontSize: 13, color: c.subtext)),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Could not load genres', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text)),
            const SizedBox(height: 4),
            Text(_error!, style: TextStyle(fontSize: 12.5, height: 1.4, color: c.subtext)),
            const SizedBox(height: 12),
            SoftButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _load),
          ],
        ),
      );
    }
    if (_genres.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text('No genres are available right now.', style: TextStyle(fontSize: 13, color: c.subtext)),
      );
    }
    return SingleChildScrollView(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final g in _genres) _chip(c, g)],
      ),
    );
  }

  Widget _chip(LumenColors c, AtsuGenre g) {
    final active = g.id == widget.selectedId;
    return Semantics(
      button: true,
      selected: active,
      label: '${g.name} genre',
      child: GlassChip(
        selected: active,
        onTap: () => Navigator.of(context).pop(g),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        child: Text(
          g.name,
          style: TextStyle(fontSize: 13, fontWeight: active ? FontWeight.w700 : FontWeight.w600, color: active ? c.onAccent : c.text),
        ),
      ),
    );
  }
}

class _AtsuCard extends StatelessWidget {
  final AtsuSeries series;
  final VoidCallback onTap;
  const _AtsuCard({required this.series, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(child: CoverArt(title: series.title, imageUrl: series.poster, radius: 18)),
                if (series.medium.isNotEmpty) Positioned(left: 8, top: 8, child: GlassTag(text: series.medium, color: Colors.white)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(series.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.2, fontWeight: FontWeight.w800, color: c.text)),
          const SizedBox(height: 2),
          Text(series.authorLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.subtext)),
          const SizedBox(height: 4),
          Row(
            children: [
              if (series.rating > 0) ...[
                const Icon(Icons.star_rounded, size: 13, color: Color(0xFFF2B33D)),
                const SizedBox(width: 2),
                Text(series.rating.toStringAsFixed(1), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.subtext)),
                const SizedBox(width: 8),
              ],
              if (series.popularity.isNotEmpty)
                Flexible(child: Text(series.popularity, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.subtext))),
            ],
          ),
        ],
      ),
    );
  }
}
