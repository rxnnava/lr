import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';

class AtsuSeries {
  final String id;
  final String title;
  final String poster;
  final String medium;
  final String type;
  final String status;
  final String year;
  final List<String> authors;
  final double rating;
  final String popularity;
  final String synopsis;

  const AtsuSeries({
    required this.id,
    required this.title,
    this.poster = '',
    this.medium = '',
    this.type = '',
    this.status = '',
    this.year = '',
    this.authors = const [],
    this.rating = 0,
    this.popularity = '',
    this.synopsis = '',
  });

  bool get isNovel => medium.toLowerCase() == 'novel';

  String get authorLine => authors.isEmpty ? 'Unknown author' : authors.take(2).join(', ');
}

class AtsuChapter {
  final String id;
  final String title;
  final double number;
  final int index;

  const AtsuChapter({required this.id, required this.title, this.number = 0, this.index = 0});

  ChapterRef toRef() => ChapterRef(id: id, title: title, number: number, index: index);
}

class AtsuNovelChapter {
  final String id;
  final String title;
  final double number;
  final List<String> paragraphs;

  const AtsuNovelChapter({required this.id, required this.title, this.number = 0, required this.paragraphs});
}

class AtsuMangaPage {
  final String image;
  final double aspectRatio;
  final int width;
  final int height;

  const AtsuMangaPage({required this.image, this.aspectRatio = 0.7, this.width = 0, this.height = 0});
}

class AtsuReadChapter {
  final String title;
  final double number;
  final List<AtsuMangaPage> pages;

  const AtsuReadChapter({required this.title, this.number = 0, required this.pages});
}

/// A browse category returned by Atsumaru's genre filter list.
class AtsuGenre {
  final String id;
  final String name;

  const AtsuGenre({required this.id, required this.name});
}

class AtsuApi {
  static const baseUrl = 'https://atsu.moe';
  static const _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

  static Map<String, String> get _headers => {
        'User-Agent': _ua,
        'Accept': 'application/json, text/plain, */*',
        'Referer': '$baseUrl/',
      };

  /// Headers required when loading chapter page images directly.
  static Map<String, String> get imageHeaders => const {'User-Agent': _ua, 'Referer': '$baseUrl/'};

  static const cdnUrl = 'https://cdn.atsu.moe';

  /// Resolves an Atsumaru asset path (poster, chapter page) to the CDN host.
  ///
  /// The API hands back page and poster paths on the main site
  /// (`https://atsu.moe/static/...`), which answers 410 Gone; the same paths
  /// are served from `https://cdn.atsu.moe/static/...`.
  static String cdnAsset(String? path) {
    var p = (path ?? '').trim();
    if (p.isEmpty) return '';
    if (p.startsWith('http://') || p.startsWith('https://')) {
      for (final host in ['$baseUrl/static/', 'https://www.atsu.moe/static/']) {
        if (p.startsWith(host)) return '$cdnUrl/static/${p.substring(host.length)}';
      }
      return p;
    }
    if (p.startsWith('/static/')) return '$cdnUrl$p';
    if (p.startsWith('static/')) return '$cdnUrl/$p';
    p = p.replaceFirst(RegExp(r'^/+'), '');
    if (p.isEmpty) return '';
    return '$cdnUrl/static/$p';
  }

  static String _posterFrom(dynamic raw) {
    if (raw is Map) {
      return cdnAsset((raw['largeImage'] ?? raw['mediumImage'] ?? raw['image'] ?? raw['smallImage'] ?? '').toString());
    }
    return cdnAsset(raw?.toString() ?? '');
  }

  static String _stripMarks(String input) => input.replaceAll(RegExp(r'</?mark>', caseSensitive: false), '');

  static String _plain(String input) {
    var s = input.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    s = s.replaceAll(RegExp(r'<[^>]+>'), '');
    return s
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }

  static List<String> _stringList(dynamic value) {
    if (value is List) {
      return value.map((e) {
        if (e is Map) return (e['name'] ?? e['title'] ?? '').toString().trim();
        return e.toString().trim();
      }).where((e) => e.isNotEmpty).toList();
    }
    if (value is String && value.trim().isNotEmpty) return [value.trim()];
    return const [];
  }

  static Future<Map<String, dynamic>> _getJson(String path, Map<String, String> query) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final client = http.Client();
    try {
      final r = await client.get(uri, headers: _headers).timeout(const Duration(seconds: 30));
      if (r.statusCode == 404) throw const AtsuApiException('Not found on Atsumaru.');
      if (r.statusCode == 429) throw const AtsuApiException('Atsumaru is rate-limiting requests. Wait a moment and try again.');
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw AtsuApiException('Atsumaru request failed (HTTP ${r.statusCode}).');
      }
      dynamic decoded;
      try {
        decoded = jsonDecode(r.body);
      } catch (_) {
        throw const AtsuApiException('Atsumaru returned an unexpected response.');
      }
      if (decoded is! Map) throw const AtsuApiException('Atsumaru returned an unexpected response.');
      return Map<String, dynamic>.from(decoded);
    } on AtsuApiException {
      rethrow;
    } on TimeoutException {
      throw const AtsuApiException('Atsumaru timed out. Check your connection and try again.');
    } on http.ClientException catch (e) {
      throw AtsuApiException('Could not connect to Atsumaru (${e.message}).');
    } catch (e) {
      throw AtsuApiException('Could not connect to Atsumaru. Check your internet connection and try again.');
    } finally {
      client.close();
    }
  }

  static AtsuSeries _seriesFrom(dynamic raw) {
    final m = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final marked = m['marked'] is Map ? m['marked'] as Map : const {};
    final rawTitle = (marked['title'] ?? m['title'] ?? 'Untitled').toString();
    double d(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
    return AtsuSeries(
      id: (m['id'] ?? m['mangaId'] ?? '').toString(),
      title: _stripMarks(rawTitle),
      poster: _posterFrom(m['poster'] ?? m['posterMedium'] ?? m['posterSmall']),
      medium: (m['medium'] ?? '').toString(),
      type: (m['type'] ?? '').toString(),
      status: (m['status'] ?? '').toString(),
      year: (m['year'] ?? '').toString(),
      authors: _stringList(m['authors']),
      rating: d(m['mbRating'] ?? m['rating']),
      popularity: (m['popularity'] ?? '').toString(),
      synopsis: _plain((m['synopsis'] ?? m['description'] ?? '').toString()),
    );
  }

  static Future<List<AtsuSeries>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final json = await _getJson('/api/rs/search/series', {'q': q});
    return parseSeriesPage(json);
  }

  /// Genre names that are never offered in the browse picker.
  static const hiddenGenreNames = {'adult', 'hentai', 'smut'};

  /// Parses the genre list from `/api/explore/availableFilters`, skipping
  /// adult-only categories while keeping the site's order.
  static List<AtsuGenre> parseGenres(dynamic json) {
    if (json is! Map) return const [];
    final raw = json['genres'];
    if (raw is! List) return const [];
    final out = <AtsuGenre>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString().trim();
      final name = (item['name'] ?? '').toString().trim();
      if (id.isEmpty || name.isEmpty) continue;
      if (hiddenGenreNames.contains(name.toLowerCase())) continue;
      out.add(AtsuGenre(id: id, name: name));
    }
    return out;
  }

  /// Parses the `items` array of a `/api/rs/search/series` response.
  static List<AtsuSeries> parseSeriesPage(dynamic json) {
    if (json is! Map) return const [];
    final items = json['items'];
    if (items is! List) return const [];
    return items.map(_seriesFrom).where((s) => s.id.isNotEmpty).toList();
  }

  /// Loads the genres available for browsing.
  static Future<List<AtsuGenre>> genres() async {
    final json = await _getJson('/api/explore/availableFilters', const {});
    return parseGenres(json);
  }

  /// Loads one page of a genre, most popular first. `/api/rs/search/series`
  /// returns the same series shape as a search, filtered by `genres` and
  /// `mediums` (Novel for light novels, Comic for manga).
  static Future<List<AtsuSeries>> byGenre({
    required String genreId,
    required bool novel,
    int page = 1,
    int limit = 24,
  }) async {
    final id = genreId.trim();
    if (id.isEmpty) return const [];
    final json = await _getJson('/api/rs/search/series', {
      'genres': id,
      'mediums': novel ? 'Novel' : 'Comic',
      'sort': 'popularity',
      'limit': '$limit',
      'page': '$page',
    });
    return parseSeriesPage(json);
  }

  static Future<AtsuSeries> seriesPage(String id) async {
    final json = await _getJson('/api/manga/page', {'id': id});
    final page = json['mangaPage'];
    if (page is! Map) throw const AtsuApiException('Could not load this title from Atsumaru.');
    final m = Map<String, dynamic>.from(page);
    // Some payloads nest a series record or use slightly different keys.
    final nested = m['series'] is Map ? Map<String, dynamic>.from(m['series'] as Map) : <String, dynamic>{};
    final merged = <String, dynamic>{...nested, ...m};
    if (merged['title'] == null && merged['englishTitle'] != null) merged['title'] = merged['englishTitle'];
    if (merged['poster'] == null && merged['cover'] != null) merged['poster'] = merged['cover'];
    final s = _seriesFrom(merged);
    return AtsuSeries(
      id: s.id.isEmpty ? id : s.id,
      title: s.title,
      poster: s.poster.isNotEmpty ? s.poster : _posterFrom(nested['poster'] ?? m['poster']),
      medium: s.medium,
      type: s.type,
      status: s.status,
      year: s.year,
      authors: s.authors,
      rating: s.rating,
      popularity: s.popularity,
      synopsis: _plain((m['synopsis'] ?? m['description'] ?? nested['synopsis'] ?? '').toString()),
    );
  }

  static Future<List<AtsuChapter>> chapters(String mangaId) async {
    final json = await _getJson('/api/manga/allChapters', {'mangaId': mangaId});
    final raw = json['chapters'];
    if (raw is! List) return const [];
    double d(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
    final out = <AtsuChapter>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      final id = (item['id'] ?? '').toString();
      if (id.isEmpty) continue;
      out.add(AtsuChapter(
        id: id,
        title: _plain((item['title'] ?? 'Chapter').toString()),
        number: d(item['number']),
        index: (item['index'] as num?)?.toInt() ?? i,
      ));
    }
    return out;
  }

  static Future<AtsuNovelChapter> novelChapter(String mangaId, String chapterId) async {
    final json = await _getJson('/api/read/novelChapter', {'mangaId': mangaId, 'chapterId': chapterId});
    final raw = json['readNovelChapter'];
    if (raw is! Map) throw const AtsuApiException('Could not load this chapter from Atsumaru.');
    final paragraphsRaw = raw['paragraphs'];
    final paragraphs = <String>[];
    if (paragraphsRaw is List) {
      for (final p in paragraphsRaw) {
        final text = _plain(p.toString());
        if (text.isNotEmpty) paragraphs.add(text);
      }
    }
    if (paragraphs.isEmpty) throw const AtsuApiException('This chapter has no readable text yet.');
    double toDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
    return AtsuNovelChapter(
      id: (raw['id'] ?? chapterId).toString(),
      title: _plain((raw['title'] ?? 'Chapter').toString()),
      number: toDouble(raw['number']),
      paragraphs: paragraphs,
    );
  }

  static Future<AtsuReadChapter> readChapter(String mangaId, String chapterId) async {
    final json = await _getJson('/api/read/chapter', {'mangaId': mangaId, 'chapterId': chapterId});
    final raw = json['readChapter'];
    if (raw is! Map) throw const AtsuApiException('Could not load chapter pages from Atsumaru.');
    final pagesRaw = raw['pages'];
    final pages = <AtsuMangaPage>[];
    if (pagesRaw is List) {
      for (final item in pagesRaw) {
        if (item is! Map) continue;
        final image = cdnAsset((item['image'] ?? item['url'] ?? '').toString());
        if (image.isEmpty) continue;
        final w = (item['width'] as num?)?.toInt() ?? 0;
        final h = (item['height'] as num?)?.toInt() ?? 0;
        final ar = (item['aspectRatio'] as num?)?.toDouble() ?? (w > 0 && h > 0 ? w / h : 0.7);
        pages.add(AtsuMangaPage(image: image, aspectRatio: ar > 0 ? ar : 0.7, width: w, height: h));
      }
    }
    if (pages.isEmpty) throw const AtsuApiException('No pages were returned for this chapter.');
    double toDouble(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
    return AtsuReadChapter(
      title: _plain((raw['title'] ?? 'Chapter').toString()),
      number: toDouble(raw['number']),
      pages: pages,
    );
  }
}

class AtsuApiException implements Exception {
  final String message;
  const AtsuApiException(this.message);
  @override
  String toString() => message;
}
