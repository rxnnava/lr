import 'package:flutter/material.dart';

import '../core/scope.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import 'epub_import.dart';
import 'reader_screen.dart';

class TextImportScreen extends StatefulWidget {
  const TextImportScreen({super.key});

  @override
  State<TextImportScreen> createState() => _TextImportScreenState();
}

class _TextImportScreenState extends State<TextImportScreen> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _author = TextEditingController();
  final TextEditingController _body = TextEditingController();

  @override
  void initState() {
    super.initState();
    _body.addListener(_onChanged);
  }

  void _onChanged() => setState(() {});

  @override
  void dispose() {
    _body.removeListener(_onChanged);
    _title.dispose();
    _author.dispose();
    _body.dispose();
    super.dispose();
  }

  void _import() {
    final raw = _body.text.trim();
    final paragraphs = splitIntoParagraphs(raw);
    if (paragraphs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Paste or type some text first.')));
      return;
    }
    final scope = LumenScope.of(context);
    final firstLine = paragraphs.first.split(RegExp(r'(?<=[.!?])\s')).first.trim();
    var title = _title.text.trim();
    if (title.isEmpty) {
      title = firstLine.length > 64 ? '${firstLine.substring(0, 64).trim()}…' : firstLine;
    }
    final book = Book(
      id: 'text-${DateTime.now().microsecondsSinceEpoch}',
      title: title.isEmpty ? 'Untitled chapter' : title,
      author: _author.text.trim(),
      source: BookSource.text,
      paragraphs: paragraphs,
    );
    final saved = scope.app.addAndOpen(book);
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => ReaderScreen(bookId: saved.id)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final paragraphs = splitIntoParagraphs(_body.text);
    final enabled = paragraphs.isNotEmpty;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            ScreenHeader(
              title: 'Import text',
              subtitle: 'Paste a chapter, story or notes to read and listen',
              leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: () => Navigator.of(context).pop()),
              actions: [
                SoftButton(label: 'Import EPUB', icon: Icons.upload_file_rounded, onPressed: () => importEpubFile(context)),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GlassPanel(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _title,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: const InputDecoration(labelText: 'Title (optional)', hintText: 'Chapter 1 · The Beginning'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _author,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(labelText: 'Author (optional)', hintText: 'Unknown'),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _body,
                            minLines: 12,
                            maxLines: 24,
                            keyboardType: TextInputType.multiline,
                            textCapitalization: TextCapitalization.sentences,
                            style: const TextStyle(fontSize: 15, height: 1.5),
                            decoration: const InputDecoration(
                              labelText: 'Text',
                              hintText: 'Paste or type your text here…\n\nLeave a blank line between paragraphs, or put each paragraph on its own line.',
                              alignLabelWithHint: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(Icons.auto_stories_rounded, size: 16, color: c.accent),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            enabled ? '${paragraphs.length} paragraph${paragraphs.length == 1 ? '' : 's'} · ${_body.text.trim().length} characters' : 'Your text stays on this device.',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.subtext),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Athena stores the text locally and saves your reading position. Nothing is uploaded until you tap play with a cloud voice.',
                      style: TextStyle(fontSize: 12, height: 1.4, color: c.subtext),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
              child: SizedBox(
                width: double.infinity,
                child: GradientButton(
                  label: 'Import & read',
                  icon: Icons.auto_stories_rounded,
                  onPressed: enabled ? _import : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
