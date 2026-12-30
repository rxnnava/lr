import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/scope.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import 'reader_screen.dart';

class WebScreen extends StatefulWidget {
  final VoidCallback onOpenSettings;
  const WebScreen({super.key, required this.onOpenSettings});

  @override
  State<WebScreen> createState() => _WebScreenState();
}

class _WebScreenState extends State<WebScreen> {
  static const _home = 'https://www.google.com/';
  static const _quickLinks = <(String, String)>[
    ('Wikipedia', 'https://www.wikipedia.org/'),
    ('BBC News', 'https://www.bbc.com/news'),
    ('Hacker News', 'https://news.ycombinator.com/'),
    ('Gutenberg', 'https://www.gutenberg.org/'),
  ];

  late final TextEditingController _urlController;
  WebViewController? _controller;
  String _currentUrl = _home;
  String _title = '';
  bool _loading = true;
  bool _extracting = false;
  bool _canGoBack = false;
  bool _canGoForward = false;
  String? _errorText;
  String? _readabilityJs;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: _home);
    _initController();
  }

  void _initController() {
    try {
      final controller = WebViewController();
      controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              final uri = Uri.tryParse(request.url);
              final scheme = uri?.scheme.toLowerCase() ?? '';
              if (scheme == 'http' || scheme == 'https' || scheme == 'about') {
                return NavigationDecision.navigate;
              }
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Only web pages can be opened here.')));
              return NavigationDecision.prevent;
            },
            onPageStarted: (url) {
              if (!mounted) return;
              setState(() {
                _loading = true;
                _errorText = null;
                _currentUrl = url;
              });
              _urlController.text = url;
            },
            onPageFinished: (url) async {
              if (!mounted) return;
              String title = '';
              try {
                title = await controller.getTitle() ?? '';
              } catch (_) {}
              bool back = false;
              bool forward = false;
              try {
                back = await controller.canGoBack();
                forward = await controller.canGoForward();
              } catch (_) {}
              if (!mounted) return;
              setState(() {
                _loading = false;
                _currentUrl = url;
                _title = title;
                _canGoBack = back;
                _canGoForward = forward;
              });
            },
            onWebResourceError: (error) {
              if (!mounted || error.isForMainFrame == false) return;
              setState(() {
                _loading = false;
                _errorText = error.description;
              });
            },
          ),
        );
      controller.loadRequest(Uri.parse(_home));
      _controller = controller;
    } catch (e) {
      _errorText = 'The embedded browser could not start: $e';
      _loading = false;
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  String _normalizeInput(String input) {
    var s = input.trim();
    if (s.isEmpty) return _currentUrl;
    final lower = s.toLowerCase();
    if (lower.startsWith('http://') || lower.startsWith('https://')) return s;
    if (s.contains(' ') || !s.contains('.')) {
      return 'https://www.google.com/search?q=${Uri.encodeQueryComponent(s)}';
    }
    return 'https://$s';
  }

  Future<void> _go(String input) async {
    final controller = _controller;
    if (controller == null) return;
    final url = _normalizeInput(input);
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _errorText = null;
      _loading = true;
    });
    try {
      await controller.loadRequest(Uri.parse(url));
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _errorText = 'That address could not be opened. Check the URL and try again.';
        });
      }
    }
  }

  Future<void> _updateNavState() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      final back = await controller.canGoBack();
      final forward = await controller.canGoForward();
      if (mounted) {
        setState(() {
          _canGoBack = back;
          _canGoForward = forward;
        });
      }
    } catch (_) {}
  }

  Future<void> _back() async {
    final controller = _controller;
    if (controller == null) return;
    if (await controller.canGoBack()) {
      await controller.goBack();
      await _updateNavState();
    }
  }

  Future<void> _forward() async {
    final controller = _controller;
    if (controller == null) return;
    if (await controller.canGoForward()) {
      await controller.goForward();
      await _updateNavState();
    }
  }

  Future<void> _reload() async {
    final controller = _controller;
    if (controller == null) return;
    setState(() {
      _errorText = null;
      _loading = true;
    });
    try {
      await controller.reload();
    } catch (_) {}
  }

  dynamic _decodeJsResult(dynamic raw) {
    dynamic value = raw;
    for (var i = 0; i < 3 && value is String; i++) {
      final s = value.trim();
      if (!s.startsWith('{') && !s.startsWith('"')) break;
      try {
        value = jsonDecode(s);
      } catch (_) {
        break;
      }
    }
    return value;
  }

  Future<void> _extractArticle() async {
    final controller = _controller;
    final scope = LumenScope.of(context);
    if (controller == null || _extracting) return;
    setState(() => _extracting = true);
    try {
      _readabilityJs ??= await rootBundle.loadString('assets/readability.js');
      final script = '''(function(){try{
${_readabilityJs!}
var clone=document.cloneNode(true);
var article=new Readability(clone,{charThreshold:120,keepClasses:false}).parse();
if(!article){return JSON.stringify({error:'No readable article was found on this page. Open a specific article rather than a home page or search results.'});}
return JSON.stringify({title:article.title||document.title||'',byline:article.byline||'',siteName:article.siteName||'',textContent:article.textContent||'',length:article.length||0});
}catch(e){return JSON.stringify({error:String((e&&e.message)||e)});}})()''';
      final raw = await controller.runJavaScriptReturningResult(script);
      if (!mounted) return;
      final decoded = _decodeJsResult(raw);
      if (decoded is! Map) {
        throw const FormatException('The page did not return readable article data.');
      }
      final error = decoded['error']?.toString();
      if (error != null && error.isNotEmpty) throw FormatException(error);
      final text = decoded['textContent']?.toString() ?? '';
      final paragraphs = splitIntoParagraphs(text);
      if (paragraphs.isEmpty) throw const FormatException('No readable article text was found on this page.');
      final pageTitle = (decoded['title']?.toString() ?? '').trim();
      final host = Uri.tryParse(_currentUrl)?.host ?? '';
      final title = pageTitle.isNotEmpty ? pageTitle : (_title.isNotEmpty ? _title : (host.isNotEmpty ? host : 'Web article'));
      final byline = (decoded['byline']?.toString() ?? '').trim();
      final siteName = (decoded['siteName']?.toString() ?? '').trim();
      final hash = sha1.convert(utf8.encode(_currentUrl)).toString().substring(0, 16);
      final book = Book(
        id: 'web-$hash',
        title: title,
        author: byline,
        siteName: siteName.isNotEmpty ? siteName : host,
        source: BookSource.web,
        sourceUrl: _currentUrl,
        paragraphs: paragraphs,
      );
      final saved = scope.app.addAndOpen(book);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(bookId: saved.id)));
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('FormatException: ', '');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  Widget _toolIcon(IconData icon, String tooltip, VoidCallback? onTap) {
    final c = context.lc;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: GlassChip(
            onTap: onTap,
            width: 36,
            height: 38,
            padding: EdgeInsets.zero,
            child: Icon(icon, size: 19, color: onTap == null ? c.subtext.withValues(alpha: 0.35) : c.text),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = LumenScope.of(context).app;
    final c = context.lc;
    final bottomInset = app.visibleTabs.length > 1 ? 86.0 : 0.0;
    final subtitle = _title.isNotEmpty ? _title : 'Open an article, then tap Read article';
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          children: [
            ScreenHeader(
              title: 'Web',
              subtitle: subtitle,
              actions: [GlassIconButton(icon: Icons.settings_rounded, tooltip: 'Settings', onPressed: widget.onOpenSettings)],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
              child: Row(
                children: [
                  _toolIcon(Icons.arrow_back_rounded, 'Back', _canGoBack ? _back : null),
                  const SizedBox(width: 5),
                  _toolIcon(Icons.arrow_forward_rounded, 'Forward', _canGoForward ? _forward : null),
                  const SizedBox(width: 5),
                  _toolIcon(Icons.refresh_rounded, 'Reload', _reload),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.go,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: const TextStyle(fontSize: 13.5),
                      onSubmitted: _go,
                      decoration: InputDecoration(
                        hintText: 'Search or enter a URL',
                        prefixIcon: Icon(Icons.language_rounded, size: 18, color: c.subtext),
                        prefixIconConstraints: const BoxConstraints(minWidth: 34),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  _toolIcon(Icons.arrow_forward_rounded, 'Go', () => _go(_urlController.text)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 14, 6),
              child: Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final link in _quickLinks)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: GlassChip(
                                onTap: () => _go(link.$2),
                                radius: 11,
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                                child: Text(link.$1, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.subtext)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GradientButton(
                    label: _extracting ? 'Reading…' : 'Read article',
                    icon: Icons.auto_stories_rounded,
                    compact: true,
                    onPressed: (_extracting || _controller == null || _loading) ? null : _extractArticle,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c.isDark ? const Color(0xFF0B0B0D) : Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: c.border)),
                    child: Stack(
                      children: [
                        if (_controller != null)
                          Positioned.fill(child: WebViewWidget(controller: _controller!))
                        else
                          Positioned.fill(
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Text(_errorText ?? 'The browser is not available.', textAlign: TextAlign.center, style: TextStyle(color: c.subtext)),
                              ),
                            ),
                          ),
                        if (_loading && _errorText == null) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2.5)),
                        if (_errorText != null && _controller != null)
                          Positioned.fill(
                            child: ColoredBox(
                              color: (c.isDark ? const Color(0xFF0B0B0D) : Colors.white).withValues(alpha: 0.92),
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: GlassPanel(
                                    padding: const EdgeInsets.all(20),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.wifi_off_rounded, size: 34, color: c.subtext),
                                        const SizedBox(height: 10),
                                        Text('Could not load this page', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: c.text)),
                                        const SizedBox(height: 6),
                                        Text(_errorText!, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.4, color: c.subtext)),
                                        const SizedBox(height: 12),
                                        SoftButton(label: 'Try again', icon: Icons.refresh_rounded, onPressed: _reload),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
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
}
