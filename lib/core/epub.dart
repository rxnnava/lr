import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart';

/// An EPUB that has been unpacked into plain, readable paragraphs.
class EpubBook {
  final String title;
  final String author;
  final String language;
  final List<String> paragraphs;

  /// How many spine documents contributed at least one paragraph.
  final int chapterCount;

  const EpubBook({
    required this.title,
    this.author = '',
    this.language = '',
    required this.paragraphs,
    this.chapterCount = 0,
  });
}

/// A problem with an EPUB file, with a message that can be shown to the reader.
class EpubException implements Exception {
  final String message;

  const EpubException(this.message);

  @override
  String toString() => message;
}

/// Largest EPUB accepted, to keep a huge or broken file from exhausting memory.
const int kEpubMaxBytes = 150 * 1024 * 1024;

const int _maxDocumentBytes = 16 * 1024 * 1024;
const Set<String> _htmlTypes = {
  'application/xhtml+xml',
  'text/html',
  'application/xml',
  'text/xml',
};

/// Reads an EPUB (a zip of XHTML documents plus an OPF package) into one book.
///
/// The chapters are flattened in spine order; headings and paragraphs become
/// individual paragraphs, script/style/nav content is skipped, and title,
/// author and language come from the OPF metadata. Throws [EpubException] when
/// the file is not a readable EPUB.
EpubBook parseEpub(Uint8List bytes, {String fileName = ''}) {
  if (bytes.isEmpty) throw const EpubException('That EPUB file is empty.');
  if (bytes.length > kEpubMaxBytes) {
    throw const EpubException('That EPUB file is too large to import (150 MB max).');
  }

  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: true);
  } catch (_) {
    throw const EpubException('That file could not be opened as an EPUB. It may be damaged or not an EPUB.');
  }

  // Zip paths are case-sensitive, but some tools write mismatched casing, so
  // lookups are done on a lower-cased index.
  final files = <String, ArchiveFile>{};
  for (final file in archive.files) {
    if (!file.isFile) continue;
    final path = _cleanZipPath(file.name);
    if (path.isEmpty) continue;
    files.putIfAbsent(path.toLowerCase(), () => file);
  }
  if (files.isEmpty) {
    throw const EpubException('That EPUB file has no contents.');
  }

  _checkEncryption(files);

  final opfPath = _findPackagePath(files);
  if (opfPath == null) {
    throw const EpubException('This EPUB is missing its package file, so it cannot be read.');
  }
  final opfFile = files[opfPath.toLowerCase()];
  if (opfFile == null) {
    throw const EpubException('This EPUB is missing its package file, so it cannot be read.');
  }

  final XmlDocument opf;
  try {
    opf = XmlDocument.parse(_decodeText(_readBytes(opfFile)));
  } catch (_) {
    throw const EpubException('This EPUB has a damaged package file and cannot be read.');
  }

  String meta(String local) {
    for (final e in _findAll(opf, local)) {
      final text = _cleanInline(e.innerText);
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  final metaTitle = meta('title');
  final title = metaTitle.isNotEmpty ? metaTitle : _titleFromFileName(fileName);
  final creators = <String>[];
  for (final e in _findAll(opf, 'creator')) {
    final name = _cleanInline(e.innerText);
    if (name.isNotEmpty && !creators.contains(name)) creators.add(name);
  }
  final author = creators.join(', ');
  final language = meta('language');

  final manifest = <String, _ManifestItem>{};
  for (final item in _findAll(opf, 'item')) {
    final id = _attr(item, 'id');
    final href = _attr(item, 'href');
    if (id == null || href == null) continue;
    manifest[id] = _ManifestItem(
      href: href,
      mediaType: (_attr(item, 'media-type') ?? '').trim().toLowerCase(),
      properties: (_attr(item, 'properties') ?? '').trim().toLowerCase(),
    );
  }

  final spineIds = <String>[];
  for (final ref in _findAll(opf, 'itemref')) {
    final idref = _attr(ref, 'idref');
    if (idref == null || idref.isEmpty) continue;
    if ((_attr(ref, 'linear') ?? '').toLowerCase() == 'no') continue;
    spineIds.add(idref);
  }
  // A damaged spine should not hide a readable book: fall back to every XHTML
  // item in manifest order.
  final orderedItems = <_ManifestItem>[];
  if (spineIds.isNotEmpty) {
    for (final id in spineIds) {
      final item = manifest[id];
      if (item != null && _isHtmlItem(item)) orderedItems.add(item);
    }
  }
  if (orderedItems.isEmpty) {
    for (final item in manifest.values) {
      if (_isHtmlItem(item)) orderedItems.add(item);
    }
  }

  final opfDir = _dirName(_cleanZipPath(opfPath));
  final paragraphs = <String>[];
  var chapters = 0;
  for (final item in orderedItems) {
    final path = _resolvePath(opfDir, item.href);
    final file = files[path.toLowerCase()];
    if (file == null) continue;
    if (file.size > _maxDocumentBytes) {
      throw const EpubException('This EPUB contains a document that is too large to import.');
    }
    final data = _readBytes(file);
    if (data.length > _maxDocumentBytes) {
      throw const EpubException('This EPUB contains a document that is too large to import.');
    }
    final markup = _decodeText(data);
    final blocks = _htmlParagraphs(markup);
    if (blocks.isEmpty) continue;
    chapters++;
    paragraphs.addAll(blocks);
  }

  if (paragraphs.isEmpty) {
    throw const EpubException('No readable text was found in this EPUB.');
  }

  return EpubBook(
    title: title.isEmpty ? 'Imported EPUB' : title,
    author: author,
    language: language,
    paragraphs: paragraphs,
    chapterCount: chapters,
  );
}

class _ManifestItem {
  final String href;
  final String mediaType;
  final String properties;

  const _ManifestItem({required this.href, required this.mediaType, required this.properties});
}

bool _isHtmlItem(_ManifestItem item) {
  // The navigation document is a table of contents, not part of the story.
  if (item.properties.split(RegExp(r'\s+')).contains('nav')) return false;
  final type = item.mediaType;
  if (type.isNotEmpty && !_htmlTypes.contains(type)) return false;
  if (type.isEmpty) {
    final path = item.href.toLowerCase();
    return path.endsWith('.xhtml') || path.endsWith('.html') || path.endsWith('.htm');
  }
  return true;
}

/// Font obfuscation is not copy protection: it only scrambles embedded fonts
/// and leaves the book text readable, so those EPUBs stay importable.
const Set<String> _fontObfuscationAlgorithms = {
  'http://www.idpf.org/2008/embedding',
  'http://ns.adobe.com/pdf/enc#rc',
};

/// Rejects copy-protected EPUBs (Adobe ADEPT, Readium LCP and similar) with a
/// clear message instead of importing scrambled text.
void _checkEncryption(Map<String, ArchiveFile> files) {
  final file = files['meta-inf/encryption.xml'];
  if (file == null) return;
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(_decodeText(_readBytes(file)));
  } catch (_) {
    // If the encryption record itself is unreadable, carry on and let the
    // normal chapter checks decide whether the book is readable.
    return;
  }
  for (final data in _findAll(doc, 'EncryptedData')) {
    var algorithm = '';
    for (final method in _findAll(data, 'EncryptionMethod')) {
      algorithm = (_attr(method, 'Algorithm') ?? '').trim().toLowerCase();
      break;
    }
    if (algorithm.isNotEmpty && _fontObfuscationAlgorithms.contains(algorithm)) continue;
    throw const EpubException('This EPUB is copy-protected (DRM) and cannot be imported.');
  }
}

/// Finds the OPF package path declared in META-INF/container.xml, falling back
/// to the first .opf entry in the archive.
String? _findPackagePath(Map<String, ArchiveFile> files) {
  final container = files['meta-inf/container.xml'];
  if (container != null) {
    try {
      final doc = XmlDocument.parse(_decodeText(_readBytes(container)));
      for (final rootfile in _findAll(doc, 'rootfile')) {
        final fullPath = _attr(rootfile, 'full-path');
        if (fullPath != null && fullPath.trim().isNotEmpty) {
          return _resolvePath('', fullPath.trim());
        }
      }
    } catch (_) {
      // Fall through to the archive scan below.
    }
  }
  for (final path in files.keys) {
    if (path.endsWith('.opf')) return path;
  }
  return null;
}

String _titleFromFileName(String fileName) {
  var name = fileName.replaceAll('\\', '/');
  final slash = name.lastIndexOf('/');
  if (slash >= 0) name = name.substring(slash + 1);
  if (name.toLowerCase().endsWith('.epub')) name = name.substring(0, name.length - 5);
  return _cleanInline(name);
}

Uint8List _readBytes(ArchiveFile file) {
  try {
    final content = file.content;
    if (content is Uint8List) return content;
    if (content is List<int>) return Uint8List.fromList(content);
    return Uint8List(0);
  } catch (_) {
    throw const EpubException('This EPUB is damaged and some of its text cannot be read.');
  }
}

String _cleanZipPath(String raw) {
  final parts = <String>[];
  for (final seg in raw.replaceAll('\\', '/').split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

String _dirName(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// Resolves an OPF href against [baseDir], dropping the fragment/query and
/// decoding percent escapes, so it matches the archive entry name.
String _resolvePath(String baseDir, String href) {
  var h = href;
  final hash = h.indexOf('#');
  if (hash >= 0) h = h.substring(0, hash);
  final query = h.indexOf('?');
  if (query >= 0) h = h.substring(0, query);
  try {
    h = Uri.decodeFull(h);
  } catch (_) {
    // Keep the raw href when it contains a stray percent sign.
  }
  final parts = <String>[];
  if (!h.startsWith('/')) {
    for (final seg in baseDir.split('/')) {
      if (seg.isNotEmpty) parts.add(seg);
    }
  }
  for (final seg in h.replaceAll('\\', '/').split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

String _cleanInline(String raw) => raw.replaceAll('\u00A0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String? _attr(XmlElement element, String local) {
  for (final a in element.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

void _collectLocal(XmlNode node, String local, List<XmlElement> out) {
  if (node is XmlElement && node.name.local == local) out.add(node);
  if (node is XmlDocument) {
    for (final child in node.children) {
      _collectLocal(child, local, out);
    }
  } else if (node is XmlElement) {
    for (final child in node.children) {
      _collectLocal(child, local, out);
    }
  }
}

List<XmlElement> _findAll(XmlNode root, String local) {
  final out = <XmlElement>[];
  _collectLocal(root, local, out);
  return out;
}

String _decodeText(List<int> bytes) {
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _utf16(bytes.sublist(2), littleEndian: true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _utf16(bytes.sublist(2), littleEndian: false);
  }
  final utf = utf8.decode(bytes, allowMalformed: true);
  final bad = '\uFFFD'.allMatches(utf).length;
  // A handful of bad bytes in a mostly UTF-8 document stay as replacement
  // characters; a document that is largely unreadable is probably Latin-1 or
  // Windows-1252.
  if (bad > 0 && bad * 50 > utf.length) return _cp1252(bytes);
  return utf;
}

String _utf16(List<int> bytes, {required bool littleEndian}) {
  final units = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    units.add(littleEndian ? (bytes[i] | (bytes[i + 1] << 8)) : ((bytes[i] << 8) | bytes[i + 1]));
  }
  return String.fromCharCodes(units);
}

const Map<int, String> _cp1252Punctuation = {
  0x80: '\u20AC',
  0x82: '\u201A',
  0x83: '\u0192',
  0x84: '\u201E',
  0x85: '\u2026',
  0x86: '\u2020',
  0x87: '\u2021',
  0x88: '\u02C6',
  0x89: '\u2030',
  0x8A: '\u0160',
  0x8B: '\u2039',
  0x8C: '\u0152',
  0x8E: '\u017D',
  0x91: '\u2018',
  0x92: '\u2019',
  0x93: '\u201C',
  0x94: '\u201D',
  0x95: '\u2022',
  0x96: '\u2013',
  0x97: '\u2014',
  0x98: '\u02DC',
  0x99: '\u2122',
  0x9A: '\u0161',
  0x9B: '\u203A',
  0x9C: '\u0153',
  0x9E: '\u017E',
  0x9F: '\u0178',
};

String _cp1252(List<int> bytes) {
  final out = StringBuffer();
  for (final b in bytes) {
    if (b >= 0x80 && b <= 0x9F) {
      out.write(_cp1252Punctuation[b] ?? String.fromCharCode(b));
    } else {
      out.writeCharCode(b);
    }
  }
  return out.toString();
}

const Set<String> _skipTags = {
  'script',
  'style',
  'head',
  'title',
  'nav',
  'noscript',
  'template',
  'svg',
  'math',
  'audio',
  'video',
  'object',
  'iframe',
  'canvas',
  'rt',
  'rp',
};

const Set<String> _blockTags = {
  'p',
  'div',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'li',
  'blockquote',
  'pre',
  'section',
  'article',
  'header',
  'footer',
  'aside',
  'main',
  'address',
  'figure',
  'figcaption',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'td',
  'th',
  'caption',
  'ul',
  'ol',
  'dl',
  'dt',
  'dd',
  'hr',
  'form',
  'fieldset',
};

/// Extracts paragraphs from one XHTML/HTML chapter, in document order.
List<String> _htmlParagraphs(String markup) {
  final out = <String>[];
  try {
    final doc = html_parser.parse(markup);
    final root = doc.body ?? doc.documentElement;
    if (root != null) {
      final buf = StringBuffer();
      _walkHtml(root, buf, out);
      _flushBlock(buf, out);
    }
  } catch (_) {
    out.clear();
  }
  if (out.isNotEmpty) return out;

  // Last resort for markup the HTML parser could not handle: strip tags and
  // scripts, then split on line breaks.
  var text = markup.replaceAll(
    RegExp(r'<(script|style|head|nav|svg)\b[^>]*>[\s\S]*?</\1\s*>', caseSensitive: false),
    ' ',
  );
  text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'</(p|div|h[1-6]|li|blockquote|tr|section|article)\s*>', caseSensitive: false), '\n');
  text = text.replaceAll(RegExp(r'<[^>]*>'), ' ');
  for (final line in text.split('\n')) {
    final clean = _cleanInline(_decodeBasicEntities(line));
    if (clean.isNotEmpty) out.add(clean);
  }
  return out;
}

void _walkHtml(dom.Node node, StringBuffer buf, List<String> out) {
  if (node is dom.Text) {
    buf.write(node.data);
    return;
  }
  if (node is! dom.Element) return;
  final tag = node.localName?.toLowerCase() ?? '';
  if (_skipTags.contains(tag)) return;
  if (tag == 'br') {
    buf.write('\n');
    return;
  }
  final isBlock = _blockTags.contains(tag);
  if (isBlock) _flushBlock(buf, out);
  for (final child in node.nodes) {
    _walkHtml(child, buf, out);
  }
  if (isBlock) _flushBlock(buf, out);
}

void _flushBlock(StringBuffer buf, List<String> out) {
  if (buf.isEmpty) return;
  final raw = buf.toString().replaceAll('\u00A0', ' ');
  buf.clear();
  for (final line in raw.split('\n')) {
    final clean = line.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isNotEmpty) out.add(clean);
  }
}

String _decodeBasicEntities(String text) {
  return text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&mdash;', '\u2014')
      .replaceAll('&ndash;', '\u2013')
      .replaceAll('&hellip;', '\u2026');
}
