import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/epub.dart';
import '../core/scope.dart';
import 'reader_screen.dart';

/// The bytes and name of a chosen EPUB file.
class EpubPick {
  final String name;
  final Uint8List bytes;

  const EpubPick(this.name, this.bytes);
}

/// Chooses an EPUB file and returns its contents, or null when cancelled.
typedef EpubPicker = Future<EpubPick?> Function();

Future<EpubPick?> pickEpubFile() async {
  final picked = await FilePicker.pickFile(
    dialogTitle: 'Choose an EPUB',
    type: FileType.custom,
    allowedExtensions: const ['epub'],
  );
  if (picked == null) return null;
  return EpubPick(picked.name, await picked.readAsBytes());
}

/// Lets the reader choose an EPUB, imports it into the Library and opens it.
///
/// Returns true when a book was imported and opened. Errors are shown as a
/// short snack bar instead of interrupting with a dialog.
Future<bool> importEpubFile(BuildContext context, {EpubPicker picker = pickEpubFile}) async {
  final app = LumenScope.of(context).app;
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final pick = await picker();
    if (pick == null) return false;
    final epub = parseEpub(pick.bytes, fileName: pick.name);
    final book = app.addEpubBook(epub);
    if (!context.mounted) return true;
    navigator.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(bookId: book.id)));
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text('Imported ${book.title} · ${book.length} paragraphs')));
    return true;
  } on EpubException catch (e) {
    if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(e.message)));
    return false;
  } catch (_) {
    if (context.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('That EPUB could not be imported. Try another file.')));
    }
    return false;
  }
}
