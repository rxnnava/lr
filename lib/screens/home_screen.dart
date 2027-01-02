import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/playback.dart';
import '../core/scope.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/glass.dart';
import '../widgets/voice_picker.dart';
import 'epub_import.dart';
import 'reader_screen.dart';
import 'text_import_screen.dart';

class HomeScreen extends StatelessWidget {
  final VoidCallback onOpenSettings;
  final ValueChanged<String> onNavigate;

  const HomeScreen({super.key, required this.onOpenSettings, required this.onNavigate});

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 5) return 'Still up reading';
    if (h < 12) return 'Good morning';
    if (h < 18) return 'Good afternoon';
    return 'Good evening';
  }

  void _openReader(BuildContext context, String bookId) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(bookId: bookId)));
  }

  void _goTab(BuildContext context, AppController app, String id) {
    if (app.visibleTabs.contains(id)) {
      onNavigate(id);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('The ${tabLabel(id)} tab is hidden. Turn it back on in Settings › Tabs.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = LumenScope.of(context);
    final app = scope.app;
    final playback = scope.playback;
    final recent = app.recentBooks;
    final library = app.libraryBooks;
    final c = context.lc;
    final activeBook = playback.bookId == null ? null : app.bookById(playback.bookId!);

    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: ScreenHeader(
              title: 'Athena',
              subtitle: _greeting(),
              actions: [GlassIconButton(icon: Icons.settings_rounded, tooltip: 'Settings', onPressed: onOpenSettings)],
            ),
          ),
          if (activeBook != null)
            SliverToBoxAdapter(child: _nowPlaying(context, app, activeBook, playback, _openReader)),
          SliverToBoxAdapter(child: _sectionTitle(context, 'Continue reading', library.isNotEmpty ? 'Library' : null, library.isNotEmpty ? () => _goTab(context, app, 'library') : null)),
          SliverToBoxAdapter(
            child: recent.isEmpty
                ? _emptyContinue(context)
                : SizedBox(
                    height: 214,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: recent.take(12).length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (_, i) => _RecentCard(book: recent[i], onTap: () => _openReader(context, recent[i].id)),
                    ),
                  ),
          ),
          if (library.isNotEmpty) ...[
            SliverToBoxAdapter(child: _sectionTitle(context, 'In your Library', 'See all', () => _goTab(context, app, 'library'))),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 186,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  itemCount: library.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final b = library[i];
                    return GestureDetector(
                      onTap: () => _openReader(context, b.id),
                      child: SizedBox(
                        width: 112,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            BookCover(book: b, width: 112, height: 142, radius: 12),
                            const SizedBox(height: 6),
                            Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                            Text(b.displayAuthor, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.subtext)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
          SliverToBoxAdapter(child: _sectionTitle(context, 'Start something new', null, null)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 120),
              child: Wrap(
                spacing: 9,
                runSpacing: 9,
                children: [
                  GradientButton(
                    label: 'Import EPUB',
                    icon: Icons.upload_file_rounded,
                    compact: true,
                    onPressed: () => importEpubFile(context),
                  ),
                  SoftButton(
                    label: 'Import text',
                    icon: Icons.edit_note_rounded,
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TextImportScreen())),
                  ),
                  SoftButton(label: 'Web', icon: Icons.public_rounded, onPressed: () => _goTab(context, app, 'web')),
                  SoftButton(label: 'Atsu', icon: Icons.menu_book_rounded, onPressed: () => _goTab(context, app, 'atsu')),
                  SoftButton(label: 'Voices', icon: Icons.record_voice_over_rounded, onPressed: () => showVoicePicker(context, app, playback)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nowPlaying(BuildContext context, AppController app, Book book, PlaybackController playback, void Function(BuildContext, String) openReader) {
    final c = context.lc;
    final active = playback.isActiveFor(book.id);
    final idx = active ? playback.index : book.paragraphIndex;
    final playing = active && playback.isPlaying;
    final loading = active && playback.isLoading;
    return GlassPanel(
      margin: const EdgeInsets.fromLTRB(20, 6, 20, 0),
      padding: const EdgeInsets.all(12),
      radius: 16,
      color: c.accent.withValues(alpha: c.isDark ? 0.16 : 0.08),
      borderColor: c.accent.withValues(alpha: 0.28),
      onTap: () => openReader(context, book.id),
      child: Row(
        children: [
          BookCover(book: book, width: 42, height: 54, radius: 8),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(loading ? 'Preparing voice…' : (playing ? 'Now playing' : 'Paused'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.accent)),
                const SizedBox(height: 2),
                Text(book.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text)),
                Text('${app.activeVoiceLabel} · ${idx + 1} of ${book.length}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.subtext)),
              ],
            ),
          ),
          const SizedBox(width: 6),
          GlassIconButton(
            icon: loading ? Icons.hourglass_top_rounded : (playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            tooltip: playing ? 'Pause' : 'Play',
            selected: true,
            onPressed: loading
                ? null
                : () {
                    if (active && playing) {
                      playback.pause();
                    } else if (active) {
                      playback.togglePlay(app, book, idx);
                    } else {
                      playback.startAt(app, book, idx);
                    }
                  },
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title, String? actionLabel, VoidCallback? onAction) {
    final c = context.lc;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 20, 16, 10),
      child: Row(
        children: [
          Expanded(child: Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.2))),
          if (actionLabel != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAction,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(actionLabel, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accent)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyContinue(BuildContext context) {
    final c = context.lc;
    return GlassPanel(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(Icons.headphones_rounded, color: c.accent, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nothing open yet', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.text)),
                const SizedBox(height: 2),
                Text('Import a chapter, open a web article or pick a light novel to see it here.', style: TextStyle(fontSize: 12.5, height: 1.4, color: c.subtext)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentCard extends StatelessWidget {
  final Book book;
  final VoidCallback onTap;
  const _RecentCard({required this.book, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 118,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BookCover(book: book, width: 118, height: 148, radius: 12),
            const SizedBox(height: 7),
            Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.2, fontWeight: FontWeight.w600, color: c.text)),
            const SizedBox(height: 3),
            Text(
              book.source == BookSource.atsuNovel && book.currentChapterTitle != null ? book.currentChapterTitle! : book.displayAuthor,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: c.subtext),
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: book.progress,
                minHeight: 3,
                backgroundColor: c.glassStrong,
                valueColor: AlwaysStoppedAnimation<Color>(c.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
