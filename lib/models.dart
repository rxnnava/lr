import 'dart:math' as math;

enum BookSource { text, web, atsuNovel, epub }

class ChapterRef {
  final String id;
  final String title;
  final double number;
  final int index;

  const ChapterRef({required this.id, required this.title, this.number = 0, this.index = 0});

  factory ChapterRef.fromJson(Map<String, dynamic> j) => ChapterRef(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? 'Chapter').toString(),
        number: (j['number'] as num?)?.toDouble() ?? 0,
        index: (j['index'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'number': number, 'index': index};
}

class Book {
  final String id;
  String title;
  String author;
  String siteName;
  final BookSource source;
  String? sourceUrl;
  String? coverUrl;
  String? atsuMangaId;
  String? currentChapterId;
  String? currentChapterTitle;
  double? currentChapterNumber;
  List<String> paragraphs;
  List<ChapterRef> chapters;
  int paragraphIndex;
  int characterOffset;

  /// Furthest paragraph reached by text-to-speech in the loaded chapter (-1 =
  /// nothing spoken yet). Paragraphs up to this index are shown as read.
  int listenedIndex;
  bool inLibrary;
  final DateTime createdAt;
  DateTime updatedAt;
  DateTime openedAt;

  Book({
    required this.id,
    required this.title,
    this.author = '',
    this.siteName = '',
    required this.source,
    this.sourceUrl,
    this.coverUrl,
    this.atsuMangaId,
    this.currentChapterId,
    this.currentChapterTitle,
    this.currentChapterNumber,
    List<String>? paragraphs,
    List<ChapterRef>? chapters,
    this.paragraphIndex = 0,
    this.characterOffset = 0,
    this.listenedIndex = -1,
    this.inLibrary = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? openedAt,
  })  : paragraphs = paragraphs ?? <String>[],
        chapters = chapters ?? <ChapterRef>[],
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        openedAt = openedAt ?? DateTime.now();

  int get length => paragraphs.length;

  double get progress {
    if (paragraphs.isEmpty) return 0;
    return ((paragraphIndex + 1) / paragraphs.length).clamp(0.0, 1.0);
  }

  ChapterRef? get nextChapter {
    final id = currentChapterId;
    if (id == null) return null;
    final sorted = [...chapters]..sort((a, b) => a.index.compareTo(b.index));
    final i = sorted.indexWhere((c) => c.id == id);
    if (i < 0 || i + 1 >= sorted.length) return null;
    return sorted[i + 1];
  }

  ChapterRef? get previousChapter {
    final id = currentChapterId;
    if (id == null) return null;
    final sorted = [...chapters]..sort((a, b) => a.index.compareTo(b.index));
    final i = sorted.indexWhere((c) => c.id == id);
    if (i <= 0) return null;
    return sorted[i - 1];
  }

  String get displayAuthor {
    if (author.trim().isNotEmpty) return author.trim();
    if (source == BookSource.atsuNovel) return 'Atsumaru light novel';
    if (source == BookSource.web && siteName.isNotEmpty) return siteName;
    if (source == BookSource.epub) return 'Imported EPUB';
    return source == BookSource.text ? 'Imported text' : 'Athena';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': author,
        'siteName': siteName,
        'source': source.name,
        'sourceUrl': sourceUrl,
        'coverUrl': coverUrl,
        'atsuMangaId': atsuMangaId,
        'currentChapterId': currentChapterId,
        'currentChapterTitle': currentChapterTitle,
        'currentChapterNumber': currentChapterNumber,
        'paragraphs': paragraphs,
        'chapters': chapters.map((c) => c.toJson()).toList(),
        'paragraphIndex': paragraphIndex,
        'characterOffset': characterOffset,
        'listenedIndex': listenedIndex,
        'inLibrary': inLibrary,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'openedAt': openedAt.toIso8601String(),
      };

  factory Book.fromJson(Map<String, dynamic> j) {
    final src = BookSource.values.firstWhere(
      (s) => s.name == j['source'],
      orElse: () => BookSource.text,
    );
    DateTime date(dynamic v, DateTime fallback) => DateTime.tryParse(v?.toString() ?? '') ?? fallback;
    final now = DateTime.now();
    return Book(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? 'Untitled').toString(),
      author: (j['author'] ?? '').toString(),
      siteName: (j['siteName'] ?? '').toString(),
      source: src,
      sourceUrl: j['sourceUrl']?.toString(),
      coverUrl: j['coverUrl']?.toString(),
      atsuMangaId: j['atsuMangaId']?.toString(),
      currentChapterId: j['currentChapterId']?.toString(),
      currentChapterTitle: j['currentChapterTitle']?.toString(),
      currentChapterNumber: (j['currentChapterNumber'] as num?)?.toDouble(),
      paragraphs: ((j['paragraphs'] as List?) ?? const []).map((e) => e.toString()).toList(),
      chapters: ((j['chapters'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => ChapterRef.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      paragraphIndex: (j['paragraphIndex'] as num?)?.toInt() ?? 0,
      characterOffset: (j['characterOffset'] as num?)?.toInt() ?? 0,
      listenedIndex: (j['listenedIndex'] as num?)?.toInt() ?? -1,
      inLibrary: j['inLibrary'] == true,
      createdAt: date(j['createdAt'], now),
      updatedAt: date(j['updatedAt'], now),
      openedAt: date(j['openedAt'], now),
    );
  }
}

class VoiceOption {
  final String id;
  final String name;
  final String locale;
  final String gender;
  final String description;
  final List<String> tags;
  final bool callumLike;
  final String? engine;

  const VoiceOption({
    required this.id,
    required this.name,
    this.locale = 'en-US',
    this.gender = '',
    this.description = '',
    this.tags = const [],
    this.callumLike = false,
    this.engine,
  });

  String get flag {
    final l = locale.toLowerCase();
    if (l.startsWith('en-gb')) return 'UK';
    if (l.startsWith('en-us')) return 'US';
    if (l.startsWith('en-au')) return 'AU';
    if (l.startsWith('en-ca')) return 'CA';
    if (l.startsWith('en-ie')) return 'IE';
    if (l.startsWith('en-nz')) return 'NZ';
    if (l.startsWith('en-in')) return 'IN';
    if (l.startsWith('en-za')) return 'ZA';
    if (l.startsWith('en-sg')) return 'SG';
    if (l.startsWith('en-ph')) return 'PH';
    if (l.startsWith('en-ke')) return 'KE';
    if (l.startsWith('en-ng')) return 'NG';
    if (l.startsWith('en-tz')) return 'TZ';
    if (l.startsWith('en-hk')) return 'HK';
    return locale.toUpperCase();
  }
}

/// Splits pasted or extracted text into readable paragraphs.
List<String> splitIntoParagraphs(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll('\u00a0', ' ');
  final blocks = normalized.split(RegExp(r'\n\s*\n+'));
  final out = <String>[];
  for (final block in blocks) {
    final t = block.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
    if (t.isNotEmpty) out.add(t);
  }
  if (out.length <= 1) {
    final lines = normalized.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (lines.length > 1) return lines;
  }
  return out;
}

String formatRelative(DateTime d) {
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes} min ago';
  if (diff.inDays < 1) return '${diff.inHours} h ago';
  if (diff.inDays == 1) return 'Yesterday';
  if (diff.inDays < 7) return '${diff.inDays} days ago';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.day}';
}

String formatCount(int n) {
  if (n < 1000) return '$n';
  final k = n / 1000;
  return '${k.toStringAsFixed(k >= 10 ? 0 : 1)}k';
}

double clampDouble(double v, double lo, double hi) => math.min(hi, math.max(lo, v));
