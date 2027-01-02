import 'package:flutter/material.dart';

import '../core/app_controller.dart';
import '../core/scope.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/book_cover.dart';
import '../widgets/glass.dart';
import 'epub_import.dart';
import 'reader_screen.dart';
import 'text_import_screen.dart';

class LibraryScreen extends StatefulWidget {
  final VoidCallback onOpenSettings;
  final ValueChanged<String> onNavigate;

  const LibraryScreen({super.key, required this.onOpenSettings, required this.onNavigate});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  String _sort = 'recent';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openReader(String id) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(bookId: id)));
  }

  void _goTab(BuildContext context, AppController app, String id) {
    if (app.visibleTabs.contains(id)) {
      widget.onNavigate(id);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('The ${tabLabel(id)} tab is hidden. Turn it back on in Settings › Tabs.')),
      );
    }
  }

  Future<void> _showImportOptions() async {
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        final c = sheetContext.lc;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  leading: Icon(Icons.edit_note_rounded, color: c.accent),
                  title: Text('Import text', style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
                  subtitle: Text('Paste or type a chapter, story or notes', style: TextStyle(fontSize: 12, color: c.subtext)),
                  onTap: () => Navigator.of(sheetContext).pop('text'),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  leading: Icon(Icons.upload_file_rounded, color: c.accent),
                  title: Text('Import EPUB', style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
                  subtitle: Text('Choose an .epub book from Files', style: TextStyle(fontSize: 12, color: c.subtext)),
                  onTap: () => Navigator.of(sheetContext).pop('epub'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'text') {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TextImportScreen()));
    } else if (action == 'epub') {
      await importEpubFile(context);
    }
  }

  Future<void> _showActions(Book book) async {
    final scope = LumenScope.of(context);
    final app = scope.app;
    final c = context.lc;
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    BookCover(book: book, width: 46, height: 62, radius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Manage book', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.subtext)),
                          const SizedBox(height: 2),
                          Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: c.text)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  leading: Icon(Icons.bookmark_remove_outlined, color: c.accent),
                  title: Text('Remove from Library', style: TextStyle(fontWeight: FontWeight.w700, color: c.text)),
                  subtitle: Text('Keeps its reading progress in Recents', style: TextStyle(fontSize: 12, color: c.subtext)),
                  onTap: () => Navigator.of(sheetContext).pop('remove'),
                ),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  leading: Icon(Icons.delete_outline_rounded, color: c.danger),
                  title: Text('Delete forever', style: TextStyle(fontWeight: FontWeight.w700, color: c.danger)),
                  subtitle: Text('Removes the book, cover data and progress from this device', style: TextStyle(fontSize: 12, color: c.subtext)),
                  onTap: () => Navigator.of(sheetContext).pop('delete'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    if (action == 'remove') {
      app.removeFromLibrary(book.id);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Removed “${book.title}” from Library'),
          action: SnackBarAction(label: 'Undo', textColor: Colors.white, onPressed: () => app.toggleLibrary(book.id)),
        ),
      );
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Delete this book?', style: TextStyle(fontWeight: FontWeight.w800)),
          content: Text('“${book.title}” and its saved progress will be removed from this device. This cannot be undone after the Undo banner disappears.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: context.lc.danger, foregroundColor: Colors.white),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Delete forever'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final removed = app.deleteBook(book.id);
      if (removed == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Deleted “${removed.title}”'),
          action: SnackBarAction(label: 'Undo', textColor: Colors.white, onPressed: () => app.restoreBook(removed)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = LumenScope.of(context);
    final app = scope.app;
    final c = context.lc;
    final all = app.libraryBooks;
    final q = _query.trim().toLowerCase();
    final books = all.where((b) => q.isEmpty || b.title.toLowerCase().contains(q) || b.displayAuthor.toLowerCase().contains(q)).toList();
    switch (_sort) {
      case 'title':
        books.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        break;
      case 'progress':
        books.sort((a, b) => b.progress.compareTo(a.progress));
        break;
      default:
        books.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          ScreenHeader(
            title: 'Library',
            subtitle: all.isEmpty ? 'Books you keep live here' : '${all.length} kept · tap a cover to read',
            actions: [
              GlassIconButton(icon: Icons.add_rounded, tooltip: 'Import book', onPressed: _showImportOptions),
              const SizedBox(width: 6),
              GlassIconButton(icon: Icons.settings_rounded, tooltip: 'Settings', onPressed: widget.onOpenSettings),
            ],
          ),
          if (all.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Search your Library',
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isEmpty ? null : IconButton(icon: const Icon(Icons.close_rounded, size: 18), onPressed: () { _search.clear(); setState(() => _query = ''); }),
                  isDense: true,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Row(
                children: [
                  Text('Sort', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.subtext)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final s in const [('recent', 'Recent'), ('title', 'A–Z'), ('progress', 'Progress')])
                            Padding(
                              padding: const EdgeInsets.only(right: 7),
                              child: GlassChip(
                                selected: _sort == s.$1,
                                onTap: () => setState(() => _sort = s.$1),
                                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                                child: Text(s.$2, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _sort == s.$1 ? c.onAccent : c.subtext)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Expanded(
            child: all.isEmpty
                ? EmptyState(
                    icon: Icons.collections_bookmark_rounded,
                    title: 'Your Library is empty',
                    message: 'Import an EPUB or some text, or open a web article or Atsu chapter and tap the bookmark in the reader to keep it here. Removing a book never deletes it from Recents.',
                    actions: [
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
                      SoftButton(label: 'Browse Atsu', icon: Icons.menu_book_rounded, onPressed: () => _goTab(context, app, 'atsu')),
                      SoftButton(label: 'Open Web', icon: Icons.public_rounded, onPressed: () => _goTab(context, app, 'web')),
                    ],
                  )
                : books.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('No saved books match “${_query.trim()}”.', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: c.subtext)),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 124),
                            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 210,
                              mainAxisSpacing: 16,
                              crossAxisSpacing: 14,
                              childAspectRatio: 0.53,
                            ),
                            itemCount: books.length,
                            itemBuilder: (_, i) {
                              final b = books[i];
                              return _LibraryCard(
                                book: b,
                                onTap: () => _openReader(b.id),
                                onMore: () => _showActions(b),
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _LibraryCard extends StatelessWidget {
  final Book book;
  final VoidCallback onTap;
  final VoidCallback onMore;
  const _LibraryCard({required this.book, required this.onTap, required this.onMore});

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
                Positioned.fill(child: BookCover(book: book, radius: 18)),
                Positioned(
                  right: 7,
                  top: 7,
                  child: GlassIconButton(
                    icon: Icons.more_horiz_rounded,
                    tooltip: 'Manage ${book.title}',
                    size: 32,
                    onPressed: onMore,
                  ),
                ),
                if (book.source == BookSource.atsuNovel)
                  const Positioned(left: 8, top: 8, child: GlassTag(text: 'Atsu', color: Colors.white)),
                if (book.source == BookSource.epub)
                  const Positioned(left: 8, top: 8, child: GlassTag(text: 'EPUB', color: Colors.white)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.2, fontWeight: FontWeight.w800, color: c.text)),
          const SizedBox(height: 2),
          Text(book.displayAuthor, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.subtext)),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: book.progress,
                    minHeight: 3,
                    backgroundColor: c.glassStrong,
                    valueColor: AlwaysStoppedAnimation<Color>(c.accent),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Text('${(book.progress * 100).round()}%', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c.subtext)),
            ],
          ),
        ],
      ),
    );
  }
}
