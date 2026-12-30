import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_reader/core/app_controller.dart';
import 'package:lumen_reader/core/atsu_api.dart';
import 'package:lumen_reader/core/playback.dart';
import 'package:lumen_reader/core/scope.dart';
import 'package:lumen_reader/models.dart';
import 'package:lumen_reader/screens/reader_screen.dart';
import 'package:lumen_reader/theme.dart';

Book _book(
  String id, {
  List<String>? paragraphs,
  String? chapterId,
}) =>
    Book(
      id: id,
      title: 'Book $id',
      source: BookSource.text,
      paragraphs: paragraphs ?? const ['One.', 'Two.', 'Three.'],
      currentChapterId: chapterId,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Accent colour', () {
    test('resolves theme accents per brightness and keeps pure black dark mode', () {
      expect(accentFor(Brightness.light, null), kDefaultLightAccent);
      expect(accentFor(Brightness.dark, null), kDefaultDarkAccent);
      const teal = Color(0xFF0E9F8A);
      expect(accentFor(Brightness.light, teal), teal);
      expect(accentFor(Brightness.dark, teal), Color.lerp(teal, Colors.white, 0.36));

      final light = buildLumenTheme(Brightness.light, accent: teal);
      expect(light.extension<LumenColors>()!.accent, teal);
      expect(light.extension<LumenColors>()!.bg, const Color(0xFFF6F6F8));
      expect(light.colorScheme.primary, teal);

      final dark = buildLumenTheme(Brightness.dark, accent: teal);
      expect(dark.extension<LumenColors>()!.accent, Color.lerp(teal, Colors.white, 0.36));
      expect(dark.extension<LumenColors>()!.bg, const Color(0xFF000000));
      expect(dark.scaffoldBackgroundColor, Colors.transparent);
      expect(dark.textTheme.bodyMedium!.decoration, TextDecoration.none);

      // Foreground on accent surfaces is whichever of white or near-black
      // contrasts more: amber and teal get dark text, indigo keeps white.
      final amber = buildLumenTheme(Brightness.light, accent: const Color(0xFFD98A1F));
      expect(amber.extension<LumenColors>()!.onAccent, const Color(0xFF111318));
      expect(light.extension<LumenColors>()!.onAccent, const Color(0xFF111318));
      expect(foregroundOn(const Color(0xFF0E9F8A)), const Color(0xFF111318));
      expect(foregroundOn(const Color(0xFF4F5BD5)), Colors.white);
      expect(buildLumenTheme(Brightness.light).extension<LumenColors>()!.onAccent, Colors.white);
      expect(buildLumenTheme(Brightness.dark).extension<LumenColors>()!.onAccent, const Color(0xFF111318));
      expect(kAccentPresets, hasLength(10));
    });

    test('reader palettes are tinted by the custom accent but keep their paper and black backgrounds', () {
      const pink = Color(0xFFD6457F);
      final paper = ReaderPalettes.resolve('paper', Brightness.light, customAccent: pink);
      expect(paper.accent, pink);
      expect(paper.bg, ReaderPalettes.paper.bg);
      expect(paper.text, ReaderPalettes.paper.text);

      final pure = ReaderPalettes.resolve('auto', Brightness.dark, customAccent: pink);
      expect(pure.id, 'pureDark');
      expect(pure.name, 'Pure Black');
      expect(pure.bg, const Color(0xFF000000));
      expect(pure.accent, Color.lerp(pink, Colors.white, 0.36));

      // Without a custom accent the built-in palette accents are untouched.
      expect(ReaderPalettes.resolve('sepia', Brightness.light).accent, ReaderPalettes.sepia.accent);
    });

    test('accent colour persists and resets to default', () async {
      final app = AppController();
      await app.load();
      expect(app.accentColor, isNull);
      expect(app.accentColorValue, isNull);
      app.setAccentColor(const Color(0xFFE0662B));
      expect(app.accentColorValue, const Color(0xFFE0662B));

      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.accentColorValue, const Color(0xFFE0662B));

      reloaded.setAccentColor(null);
      expect(reloaded.accentColor, isNull);
      final cleared = AppController();
      await cleared.load();
      expect(cleared.accentColor, isNull);

      app.dispose();
      reloaded.dispose();
      cleared.dispose();
    });
  });

  group('Pure Black theme', () {
    test('theme mode black persists and builds a flat #000000 theme', () async {
      final app = AppController();
      await app.load();
      expect(app.themeMode, 'system');
      app.setThemeMode('black');
      expect(app.themeMode, 'black');
      expect(app.materialThemeMode, ThemeMode.dark);

      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.themeMode, 'black');
      expect(reloaded.materialThemeMode, ThemeMode.dark);

      final pure = buildLumenTheme(Brightness.dark, pureBlack: true);
      final pc = pure.extension<LumenColors>()!;
      expect(pc.pureBlack, isTrue);
      expect(pc.bg, const Color(0xFF000000));
      expect(pc.text, const Color(0xFFFFFFFF));
      expect(pure.scaffoldBackgroundColor, Colors.transparent);
      expect(pure.textTheme.bodyMedium!.decoration, TextDecoration.none);

      // Regular dark mode keeps its soft grey-white ink and is not Pure Black.
      final dark = buildLumenTheme(Brightness.dark);
      expect(dark.extension<LumenColors>()!.pureBlack, isFalse);
      expect(dark.extension<LumenColors>()!.text, const Color(0xFFF2F2F4));
      // Pure Black is only honoured for the dark brightness.
      expect(buildLumenTheme(Brightness.light, pureBlack: true).extension<LumenColors>()!.pureBlack, isFalse);

      // Unknown modes are ignored, and Pure Black can be left again.
      reloaded.setThemeMode('neon');
      expect(reloaded.themeMode, 'black');
      reloaded.setThemeMode('system');
      expect(reloaded.themeMode, 'system');
      expect(reloaded.materialThemeMode, ThemeMode.system);
      reloaded.setThemeMode('dark');
      expect(reloaded.themeMode, 'dark');
      expect(reloaded.materialThemeMode, ThemeMode.dark);

      app.dispose();
      reloaded.dispose();
    });
  });

  group('Read-aloud shading', () {
    test('listenedIndex only advances with speech and is persisted', () async {
      final app = AppController();
      await app.load();
      final book = app.addAndOpen(_book('tts1', paragraphs: const ['a', 'b', 'c', 'd']));
      expect(book.listenedIndex, -1);

      app.updateProgress('tts1', 1, fromSpeech: true);
      expect(book.listenedIndex, 1);
      app.updateProgress('tts1', 2); // manual reading does not mark as listened
      expect(book.paragraphIndex, 2);
      expect(book.listenedIndex, 1);

      app.updateProgress('tts1', 3, fromSpeech: true);
      app.updateProgress('tts1', 0, fromSpeech: true); // replaying earlier text never moves it back
      expect(book.listenedIndex, 3);

      app.flush();
      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.bookById('tts1')!.listenedIndex, 3);

      app.dispose();
      reloaded.dispose();
    });

    test('changing chapter resets the read-aloud position, reopening the same chapter keeps it', () async {
      final app = AppController();
      await app.load();
      final first = app.putBook(_book('novel1', chapterId: 'ch1', paragraphs: const ['a', 'b', 'c']));
      app.updateProgress('novel1', 2, fromSpeech: true);
      expect(first.listenedIndex, 2);

      // Re-opening the same chapter keeps the shading.
      app.putBook(_book('novel1', chapterId: 'ch1', paragraphs: const ['a', 'b', 'c']));
      expect(app.bookById('novel1')!.listenedIndex, 2);

      // Opening another chapter starts with nothing read aloud.
      app.putBook(_book('novel1', chapterId: 'ch2', paragraphs: const ['x', 'y']));
      expect(app.bookById('novel1')!.listenedIndex, -1);
      expect(app.bookById('novel1')!.currentChapterId, 'ch2');
      app.dispose();
    });

    test('ttsShadingFor marks spoken paragraphs read, the current one partial and later ones unread', () {
      final read = ttsShadingFor(0, readUpTo: 1, partialChars: 4);
      expect(read.read, isTrue);
      expect(read.partial, isFalse);
      expect(ttsShadingFor(1, readUpTo: 1, partialChars: 4).read, isTrue);

      final partial = ttsShadingFor(2, readUpTo: 1, partialChars: 4);
      expect(partial.read, isFalse);
      expect(partial.partial, isTrue);
      expect(partial.spokenChars, 4);

      final unread = ttsShadingFor(3, readUpTo: 1, partialChars: 4);
      expect(unread.read, isFalse);
      expect(unread.partial, isFalse);

      // Before the first word of a freshly started paragraph nothing is read yet,
      // but that paragraph is still the partial one.
      expect(ttsShadingFor(0, readUpTo: -1, partialChars: 0).partial, isTrue);
      expect(ttsShadingFor(0, readUpTo: -1, partialChars: 0).read, isFalse);
      expect(ttsShadingFor(1, readUpTo: -1, partialChars: 0).partial, isFalse);

      // No speech in progress (paused/stopped): only completed paragraphs are read.
      final paused = ttsShadingFor(2, readUpTo: 1, partialChars: -1);
      expect(paused.read, isFalse);
      expect(paused.partial, isFalse);
      expect(ttsShadingFor(1, readUpTo: 1, partialChars: -1).read, isTrue);
      expect(TtsShading.readAll.read, isTrue);
      expect(TtsShading.unread.read, isFalse);
      expect(TtsShading.unread.partial, isFalse);
    });

    test('spokenTextColor is bright white on dark paper and unreadTextOpacity dims upcoming text', () {
      const ink = Color(0xFFE6E6E6);
      expect(spokenTextColor(ink, dark: true), Colors.white);
      expect(spokenTextColor(const Color(0xFF1A1A1A), dark: false), const Color(0xFF1A1A1A));
      // A custom reader text colour is respected even on dark paper.
      expect(spokenTextColor(const Color(0xFFB05A2A), dark: true, custom: true), const Color(0xFFB05A2A));
      expect(unreadTextOpacity(true), 0.34);
      expect(unreadTextOpacity(false), 0.36);
    });

    testWidgets('reader turns spoken paragraphs bright white and dims unread text on dark paper', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      final playback = PlaybackController(enableAudio: false);
      controller.addAndOpen(_book('r1', paragraphs: const ['Para zero.', 'Para one.', 'Para two.', 'Para three.']));
      controller.updateProgress('r1', 1, fromSpeech: true);

      await tester.pumpWidget(LumenScope(
        app: controller,
        playback: playback,
        child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'r1')),
      ));
      await tester.pumpAndSettle();

      // The palette ink is not pure white, so the white below comes from the
      // read-aloud shading and not from the reader palette.
      expect(ReaderPalettes.pureDark.text, isNot(Colors.white));
      Color? colorOf(String text) => DefaultTextStyle.of(tester.element(find.text(text))).style.color;
      final dim = Colors.white.withValues(alpha: unreadTextOpacity(true));
      expect(colorOf('Para zero.'), Colors.white);
      expect(colorOf('Para one.'), Colors.white);
      expect(colorOf('Para two.'), dim);
      expect(colorOf('Para three.'), dim);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('reader splits the paragraph being spoken at spokenChars', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      controller.setEngine('device');
      final playback = PlaybackController(enableAudio: false);
      final book = controller.addAndOpen(_book('r2', paragraphs: const ['Para zero.', 'Para one.', 'Para two.', 'Para three.']));

      // Speech is sitting in paragraph 2 with five characters spoken so far.
      await playback.startAt(controller, book, 2);
      playback.debugSetSpokenChars(5);

      await tester.pumpWidget(LumenScope(
        app: controller,
        playback: playback,
        child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'r2')),
      ));
      await tester.pumpAndSettle();

      final dim = Colors.white.withValues(alpha: unreadTextOpacity(true));
      final rich = tester.widget<RichText>(
        find.descendant(of: find.text('Para two.'), matching: find.byType(RichText)),
      );
      // RichText wraps our span with the paragraph style; unwrap it.
      final outer = (rich.text as TextSpan).children!.first as TextSpan;
      final parts = outer.children!.cast<TextSpan>();
      expect(parts.map((s) => s.text).toList(), ['Para ', 'two.']);
      expect(parts[0].style!.color, Colors.white);
      expect(parts[1].style!.color, dim);

      Color? colorOf(String text) => DefaultTextStyle.of(tester.element(find.text(text))).style.color;
      expect(colorOf('Para zero.'), Colors.white);
      expect(colorOf('Para one.'), Colors.white);
      expect(colorOf('Para three.'), dim);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('light paper dims unread text but keeps spoken text in normal ink', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('paper');
      final playback = PlaybackController(enableAudio: false);
      controller.addAndOpen(_book('r3', paragraphs: const ['Zero.', 'One.', 'Two.']));
      controller.updateProgress('r3', 0, fromSpeech: true);

      await tester.pumpWidget(LumenScope(
        app: controller,
        playback: playback,
        child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'r3')),
      ));
      await tester.pumpAndSettle();

      Color? colorOf(String text) => DefaultTextStyle.of(tester.element(find.text(text))).style.color;
      final ink = ReaderPalettes.paper.text;
      expect(colorOf('Zero.'), ink);
      expect(colorOf('One.'), ink.withValues(alpha: unreadTextOpacity(false)));
      expect(colorOf('Two.'), ink.withValues(alpha: unreadTextOpacity(false)));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });

    testWidgets('a book that never used read-aloud keeps its normal text colour', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      controller.setReaderTheme('pureDark');
      final playback = PlaybackController(enableAudio: false);
      controller.addAndOpen(_book('r4', paragraphs: const ['Listened once.', 'Also listened.']));
      controller.updateProgress('r4', 0, fromSpeech: true);
      final fresh = controller.addAndOpen(_book('r5', paragraphs: const ['Untouched one.', 'Untouched two.']));
      expect(fresh.listenedIndex, -1);

      await tester.pumpWidget(LumenScope(
        app: controller,
        playback: playback,
        child: MaterialApp(theme: buildLumenTheme(Brightness.light), home: const ReaderScreen(bookId: 'r5')),
      ));
      await tester.pumpAndSettle();

      Color? colorOf(String text) => DefaultTextStyle.of(tester.element(find.text(text))).style.color;
      final ink = ReaderPalettes.pureDark.text;
      expect(colorOf('Untouched one.'), ink);
      expect(colorOf('Untouched two.'), ink);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 800));
      controller.dispose();
      playback.dispose();
    });
  });

  group('Atsu genres', () {
    test('parseGenres keeps catalogue order and drops adult genres', () {
      final genres = AtsuApi.parseGenres({
        'genres': [
          {'id': '39', 'name': 'Action'},
          {'id': '46', 'name': 'Adult'},
          {'id': '37', 'name': 'Adventure'},
          {'id': '10', 'name': 'Hentai'},
          {'id': '41', 'name': 'Smut'},
          {'id': '36', 'name': 'Fantasy'},
          {'id': '', 'name': 'Broken'},
          {'id': '99'},
          'junk',
        ],
        'tags': [],
      });
      expect(genres.map((g) => g.name).toList(), ['Action', 'Adventure', 'Fantasy']);
      expect(genres.map((g) => g.id).toList(), ['39', '37', '36']);
      expect(AtsuApi.parseGenres(null), isEmpty);
      expect(AtsuApi.parseGenres({'genres': 'nope'}), isEmpty);
    });

    test('parseSeriesPage reads the same series shape used by search', () {
      final list = AtsuApi.parseSeriesPage({
        'items': [
          {
            'id': 'VUi9',
            'title': '<mark>Re</mark>:Zero',
            'medium': 'Novel',
            'type': 'Light Novel',
            'status': 'Ongoing',
            'year': 2014,
            'popularity': '125.7K',
            'poster': {'largeImage': 'posters/abc.jpg'},
            'authors': [
              {'name': 'Tappei Nagatsuki'},
            ],
          },
          {'title': 'No id'},
        ],
      });
      expect(list, hasLength(1));
      final s = list.first;
      expect(s.id, 'VUi9');
      expect(s.title, 'Re:Zero');
      expect(s.isNovel, isTrue);
      expect(s.poster, 'https://cdn.atsu.moe/static/posters/abc.jpg');
      expect(s.authors, ['Tappei Nagatsuki']);
      expect(s.popularity, '125.7K');
      expect(AtsuApi.parseSeriesPage({'items': 'nope'}), isEmpty);
    });
  });
}
