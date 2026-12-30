import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_reader/core/app_controller.dart';
import 'package:lumen_reader/core/atsu_api.dart';
import 'package:lumen_reader/core/edge_drm.dart';
import 'package:lumen_reader/core/edge_tts.dart';
import 'package:lumen_reader/core/playback.dart';
import 'package:lumen_reader/main.dart';
import 'package:lumen_reader/models.dart';
import 'package:lumen_reader/screens/settings_screen.dart';
import 'package:lumen_reader/theme.dart';

Book _book(String id, {List<String>? paragraphs}) => Book(
      id: id,
      title: 'Test Book $id',
      author: 'Tester',
      source: BookSource.text,
      paragraphs: paragraphs ?? const ['First paragraph.', 'Second paragraph.', 'Third paragraph.'],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AppController', () {
    test('starts with five visible tabs, system theme and the free Callum-like default', () async {
      final app = AppController();
      await app.load();
      expect(app.visibleTabs, kAllTabs);
      expect(app.themeMode, 'system');
      expect(app.materialThemeMode, ThemeMode.system);
      expect(app.engine, 'edge');
      expect(app.edgeVoice, 'en-GB-RyanNeural');
      expect(app.edgeVoiceLabel, contains('Callum-like'));
      expect(app.kokoroVoice, 'bm_george');
      expect(app.kokoroVoiceLabel, contains('Callum-like'));
      expect(app.readerTheme, 'auto');
      expect(app.readerTextColor, isNull);
      expect(app.hasCallum, isFalse);
      app.dispose();
    });

    test('opened books are not in the Library until explicitly added, and survive a reload', () async {
      final app = AppController();
      await app.load();
      final saved = app.addAndOpen(_book('t1'));
      expect(saved.id, 't1');
      expect(app.libraryBooks, isEmpty);
      expect(app.recentBooks.map((b) => b.id), ['t1']);

      app.toggleLibrary('t1');
      expect(app.libraryBooks.map((b) => b.id), ['t1']);
      app.updateProgress('t1', 2);
      expect(app.bookById('t1')!.paragraphIndex, 2);
      app.flush();

      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.bookById('t1'), isNotNull);
      expect(reloaded.bookById('t1')!.inLibrary, isTrue);
      expect(reloaded.bookById('t1')!.paragraphIndex, 2);
      expect(reloaded.libraryCount, 1);

      reloaded.removeFromLibrary('t1');
      expect(reloaded.libraryBooks, isEmpty);
      expect(reloaded.bookById('t1'), isNotNull);

      final removed = reloaded.deleteBook('t1');
      expect(removed, isNotNull);
      expect(reloaded.bookById('t1'), isNull);
      reloaded.restoreBook(removed!);
      expect(reloaded.bookById('t1'), isNotNull);

      app.dispose();
      reloaded.dispose();
    });

    test('hiding tabs keeps at least one content tab and Settings can be hidden and restored', () async {
      final app = AppController();
      await app.load();

      expect(app.toggleTab('settings', false), isTrue);
      expect(app.visibleTabs, ['home', 'library', 'web', 'atsu']);

      expect(app.toggleTab('library', false), isTrue);
      expect(app.toggleTab('web', false), isTrue);
      expect(app.toggleTab('atsu', false), isTrue);
      expect(app.visibleTabs, ['home']);

      // The last content tab cannot be hidden.
      expect(app.toggleTab('home', false), isFalse);
      expect(app.visibleTabs, ['home']);

      expect(app.toggleTab('settings', true), isTrue);
      expect(app.visibleTabs, ['home', 'settings']);

      // Re-enabled content tabs are inserted before Settings.
      expect(app.toggleTab('library', true), isTrue);
      expect(app.visibleTabs, ['home', 'library', 'settings']);

      app.moveTab(0, 1);
      expect(app.visibleTabs, ['library', 'home', 'settings']);
      app.moveTab(0, -1);
      expect(app.visibleTabs, ['library', 'home', 'settings']);
      app.moveTab(2, 1);
      expect(app.visibleTabs, ['library', 'home', 'settings']);

      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.visibleTabs, ['library', 'home', 'settings']);

      app.dispose();
      reloaded.dispose();
    });

    test('appearance and reader text colour persist', () async {
      final app = AppController();
      await app.load();
      app.setThemeMode('dark');
      app.setReaderTheme('sepia');
      app.setReaderTextColor(0xFFB05A2A, custom: true);
      app.setFontSize(24);
      app.setLineHeight(1.9);
      app.setHorizontalMargin(34);
      app.setJustify(true);
      app.setBoldText(true);
      app.setAutoScroll(false);
      app.setFont('georgia');

      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.themeMode, 'dark');
      expect(reloaded.materialThemeMode, ThemeMode.dark);
      expect(reloaded.readerTheme, 'sepia');
      expect(reloaded.readerTextColor, 0xFFB05A2A);
      expect(reloaded.readerTextColorCustom, isTrue);
      expect(reloaded.fontSize, 24);
      expect(reloaded.lineHeight, 1.9);
      expect(reloaded.horizontalMargin, 34);
      expect(reloaded.justify, isTrue);
      expect(reloaded.boldText, isTrue);
      expect(reloaded.autoScroll, isFalse);
      expect(reloaded.fontId, 'georgia');

      reloaded.setReaderTextColor(null);
      expect(reloaded.readerTextColor, isNull);
      expect(reloaded.readerTextColorCustom, isFalse);

      app.dispose();
      reloaded.dispose();
    });

    test('Callum is only surfaced when it exists in the user\'s own ElevenLabs voice list', () async {
      final app = AppController();
      await app.load();
      expect(app.hasCallum, isFalse);
      expect(app.callumVoice, isNull);

      app.setElevenVoices([
        {'id': 'v1', 'name': 'Rachel'},
        {'id': 'v2', 'name': 'Callum'},
      ]);
      expect(app.hasCallum, isTrue);
      expect(app.callumVoice!['id'], 'v2');

      app.selectElevenVoice('v2', 'Callum');
      expect(app.engine, 'eleven');
      expect(app.elevenVoiceName, 'Callum');
      expect(app.activeVoiceLabel, 'Callum');

      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.engine, 'eleven');
      expect(reloaded.elevenVoiceId, 'v2');
      expect(reloaded.hasCallum, isTrue);

      // Without Callum in the account the app falls back to the free engines.
      SharedPreferences.setMockInitialValues({});
      final fresh = AppController();
      await fresh.load();
      fresh.setElevenVoices([
        {'id': 'v1', 'name': 'Rachel'},
      ]);
      expect(fresh.hasCallum, isFalse);
      expect(fresh.engine, 'edge');

      app.dispose();
      reloaded.dispose();
      fresh.dispose();
    });

    test('New York typeface can be selected, persisted, and unknown ids are ignored', () async {
      final app = AppController();
      await app.load();
      expect(app.fontId, 'newsreader');
      app.setFont('newyork');
      expect(app.fontId, 'newyork');
      app.setFont('comic-sans');
      expect(app.fontId, 'newyork');
      app.setFont('newsreader');

      app.setFont('newyork');
      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.fontId, 'newyork');
      expect(reloaded.fontId, AppController.allowedFontIds.contains('newyork') ? 'newyork' : 'missing');

      app.dispose();
      reloaded.dispose();
    });

    test('pitch maps to Edge Hz and on-device multipliers, and only where supported', () async {
      final app = AppController();
      await app.load();
      expect(app.engineSupportsPitch, isTrue);
      expect(app.edgePitchHz, 0);
      expect(app.pitchLabel, '0 Hz');

      app.setPitchLevel(0.4);
      expect(app.edgePitchHz, 20);
      expect(app.pitchLevel, closeTo(0.4, 0.001));
      expect(app.pitchLabel, '+20 Hz');

      app.setPitchLevel(-1.0);
      expect(app.edgePitchHz, -50);
      expect(app.pitchLabel, '-50 Hz');

      // Clamped to the supported range.
      app.setPitchLevel(3.0);
      expect(app.edgePitchHz, 50);

      // Persisted across reloads.
      final reloaded = AppController();
      await reloaded.load();
      expect(reloaded.edgePitchHz, 50);
      expect(reloaded.pitchLabel, '+50 Hz');

      // On-device maps onto flutter_tts setPitch (0.5 - 1.5 around 1.0).
      reloaded.setEngine('device');
      expect(reloaded.engineSupportsPitch, isTrue);
      reloaded.setPitchLevel(-1.0);
      expect(reloaded.devicePitch, closeTo(0.5, 0.001));
      expect(reloaded.pitchLabel, '0.50×');
      reloaded.setPitchLevel(0.5);
      expect(reloaded.devicePitch, closeTo(1.25, 0.001));
      expect(reloaded.pitchLabel, '1.25×');

      // Kokoro and ElevenLabs have no pitch parameter.
      reloaded.setEngine('kokoro');
      expect(reloaded.engineSupportsPitch, isFalse);
      expect(reloaded.pitchLabel, 'Not supported');
      reloaded.setPitchLevel(1.0);
      expect(reloaded.devicePitch, closeTo(1.25, 0.001), reason: 'device pitch untouched');

      reloaded.setEngine('eleven');
      expect(reloaded.engineSupportsPitch, isFalse);
      expect(reloaded.pitchLabel, 'Not supported');

      app.dispose();
      reloaded.dispose();
    });

    test('speech speed maps to each engine\'s own units', () async {
      final app = AppController();
      await app.load();
      expect(app.activeSpeed, closeTo(1.0, 0.001));
      app.setActiveSpeed(1.2);
      expect(app.edgeRatePercent, 20);
      expect(app.activeSpeed, closeTo(1.2, 0.001));

      app.setEngine('kokoro');
      app.setActiveSpeed(1.5);
      expect(app.kokoroSpeed, 1.5);
      expect(app.activeSpeed, closeTo(1.5, 0.001));

      app.setEngine('device');
      app.setActiveSpeed(0.8);
      expect(app.deviceRate, closeTo(0.4, 0.001));
      expect(app.activeSpeed, closeTo(0.8, 0.001));

      app.setEngine('eleven');
      app.setActiveSpeed(0.75);
      expect(app.elevenSpeed, 0.75);
      expect(app.activeSpeed, closeTo(0.75, 0.001));

      app.dispose();
    });
  });

  group('splitIntoParagraphs', () {
    test('splits on blank lines and trims whitespace', () {
      final out = splitIntoParagraphs('  First   line.  \n\n\nSecond paragraph.\r\n\r\nThird.  ');
      expect(out, ['First line.', 'Second paragraph.', 'Third.']);
    });

    test('falls back to single newlines when there are no blank lines', () {
      expect(splitIntoParagraphs('Line one\nLine two\n\nLine three'), ['Line one\nLine two', 'Line three']);
      expect(splitIntoParagraphs('Line one\nLine two\n   \n'), ['Line one', 'Line two']);
    });

    test('handles empty text', () {
      expect(splitIntoParagraphs('   \n\n  '), isEmpty);
    });
  });

  group('Reader chapter navigation', () {
    test('nextChapter and previousChapter follow chapter order, not list order', () {
      final book = Book(
        id: 'atsu-novel-x',
        title: 'X',
        source: BookSource.atsuNovel,
        currentChapterId: 'b',
        chapters: const [
          ChapterRef(id: 'c', title: 'Three', index: 2),
          ChapterRef(id: 'a', title: 'One', index: 0),
          ChapterRef(id: 'b', title: 'Two', index: 1),
        ],
      );
      expect(book.previousChapter!.id, 'a');
      expect(book.nextChapter!.id, 'c');
      book.currentChapterId = 'c';
      expect(book.nextChapter, isNull);
      expect(book.previousChapter!.id, 'b');
    });
  });

  group('Edge Sec-MS-GEC v2', () {
    test('matches the reference tokens at fixed timestamps', () {
      final cases = <int, String>{
        1798563350000: 'D0A163706F67AD01-70E6727D9DBDF54214C4C6577702FB3C14085A4FF0EA1A0D7A34DA89572F6F94',
        1798563350500: 'D0A163706F67AD01-70E6727D9DBDF54214C4C6577702FB3C14085A4FF0EA1A0D7A34DA89572F6F94',
        1767225599000: '51E6B697CEBD13D7-EA2508760AB3BFDB0BBD30F65D80CF299642FA4018B40FB8F58C2946C2B080E7',
        1767225600000: '723A6EBC411B23BB-214991EA6B1E401F3D777A699DDDEE75E29740EA7A5DCD1007366FA1090DD267',
      };
      cases.forEach((ms, expected) {
        final at = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
        expect(generateSecMsGecV2(at), expected, reason: 'timestamp $ms');
      });
    });

    test('tokens stay fixed inside the same five-minute window', () {
      final a = generateSecMsGecV2(DateTime.utc(2026, 1, 1, 0, 1, 20));
      final b = generateSecMsGecV2(DateTime.utc(2026, 1, 1, 0, 4, 59));
      final c = generateSecMsGecV2(DateTime.utc(2026, 1, 1, 0, 5, 0));
      expect(a, b);
      expect(b, isNot(c));
    });

    test('Edge URL uses the v2 signature version and token shape', () {
      final url = EdgeTts.buildUrl(now: DateTime.utc(2026, 1, 1));
      expect(url, contains('Sec-MS-GEC-Version=2-143.0.3650.75'));
      final gec = Uri.parse(url).queryParameters['Sec-MS-GEC']!;
      expect(RegExp(r'^[0-9A-F]{16}-[0-9A-F]{64}$').hasMatch(gec), isTrue, reason: gec);
    });
  });

  group('Edge SSML', () {
    test('embeds the requested prosody pitch and clamps it to the supported range', () {
      final plain = EdgeTts.buildSsml(text: 'Hello & <world>', voice: 'en-GB-RyanNeural');
      expect(plain, contains('pitch="+0Hz"'));
      expect(plain, contains('rate="+0%"'));
      expect(plain, contains('Hello &amp; &lt;world&gt;'));

      final higher = EdgeTts.buildSsml(text: 'Hi', voice: 'en-GB-RyanNeural', ratePercent: 10, pitchHz: 25);
      expect(higher, contains('pitch="+25Hz"'));
      expect(higher, contains('rate="+10%"'));

      final lower = EdgeTts.buildSsml(text: 'Hi', voice: 'en-GB-RyanNeural', pitchHz: -40);
      expect(lower, contains('pitch="-40Hz"'));

      final clamped = EdgeTts.buildSsml(text: 'Hi', voice: 'en-GB-RyanNeural', pitchHz: 999);
      expect(clamped, contains('pitch="+50Hz"'));
    });
  });

  group('Theme', () {
    test('dark theme is pure black and Auto reader resolves to Pure Black', () {
      final dark = buildLumenTheme(Brightness.dark);
      expect(dark.extension<LumenColors>()!.bg, const Color(0xFF000000));
      expect(dark.scaffoldBackgroundColor, Colors.transparent);
      expect(dark.textTheme.bodyMedium!.decoration, TextDecoration.none);

      final light = buildLumenTheme(Brightness.light);
      expect(light.extension<LumenColors>()!.bg, const Color(0xFFF6F6F8));
      expect(light.textTheme.bodyMedium!.decoration, TextDecoration.none);

      expect(ReaderPalettes.resolve('auto', Brightness.dark).id, 'pureDark');
      expect(ReaderPalettes.resolve('auto', Brightness.dark).bg, const Color(0xFF000000));
      expect(ReaderPalettes.resolve('auto', Brightness.dark).name, 'Pure Black');
      expect(ReaderPalettes.resolve('auto', Brightness.light).id, 'paper');
      expect(ReaderPalettes.resolve('', Brightness.dark).id, 'pureDark');
      expect(ReaderPalettes.resolve('midnight', Brightness.light).id, 'midnight');
    });
  });

  group('Atsu asset URLs', () {
    test('rewrites main-site static paths to the CDN that actually serves them', () {
      expect(
        AtsuApi.cdnAsset('https://atsu.moe/static/pages/sVC2A/FbEUjY8c/0.webp'),
        'https://cdn.atsu.moe/static/pages/sVC2A/FbEUjY8c/0.webp',
      );
      expect(
        AtsuApi.cdnAsset('/static/posters/qp33UK6whoY69nrR.jpg'),
        'https://cdn.atsu.moe/static/posters/qp33UK6whoY69nrR.jpg',
      );
      expect(
        AtsuApi.cdnAsset('static/pages/x/1.avif'),
        'https://cdn.atsu.moe/static/pages/x/1.avif',
      );
      expect(
        AtsuApi.cdnAsset('posters/qp33UK6whoY69nrR-large.avif'),
        'https://cdn.atsu.moe/static/posters/qp33UK6whoY69nrR-large.avif',
      );
      expect(
        AtsuApi.cdnAsset('https://cdn.atsu.moe/static/pages/a/b.webp'),
        'https://cdn.atsu.moe/static/pages/a/b.webp',
      );
      expect(AtsuApi.cdnAsset(''), '');
    });
  });

  group('LumenApp', () {
    testWidgets('renders Home, opens the Settings tab and switches the whole app to dark mode', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController();
      await controller.load();
      final playback = PlaybackController(enableAudio: false);

      await tester.pumpWidget(LumenApp(controller: controller, playback: playback));
      await tester.pumpAndSettle();

      expect(find.text('Athena'), findsWidgets);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      // The root shell is a Scaffold, so tab text never falls back to Flutter's
      // yellow double-underlined error style.
      expect(find.byType(Scaffold), findsWidgets);
      final homeStyle = DefaultTextStyle.of(tester.element(find.text('Home').first)).style;
      expect(homeStyle.decoration, anyOf(isNull, TextDecoration.none));

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      // The account card is gone: Appearance is the first card on Settings.
      expect(find.text('ACCOUNT & SYNC'), findsNothing);
      expect(find.text('Sync server not set up yet'), findsNothing);
      expect(find.text('APPEARANCE'), findsOneWidget);

      final before = Theme.of(tester.element(find.text('APPEARANCE'))).brightness;
      expect(before, Brightness.light);
      expect(tester.element(find.text('APPEARANCE')).lc.bg, const Color(0xFFF6F6F8));

      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();

      expect(controller.themeMode, 'dark');
      expect(Theme.of(tester.element(find.text('APPEARANCE'))).brightness, Brightness.dark);
      final darkColors = tester.element(find.text('APPEARANCE')).lc;
      expect(darkColors.pureBlack, isFalse);
      expect(darkColors.bg, const Color(0xFF000000));
      expect(darkColors.text, const Color(0xFFF2F2F4));

      // Pure Black is a separate option: flat #000000 with pure white ink.
      // (The reader-theme chips further down also have a "Pure Black" chip,
      // so take the first match, which is the Appearance control.)
      final pureBlackOption = find.text('Pure Black').first;
      await tester.ensureVisible(pureBlackOption);
      await tester.pumpAndSettle();
      await tester.tap(pureBlackOption);
      await tester.pumpAndSettle();
      expect(controller.themeMode, 'black');
      expect(controller.materialThemeMode, ThemeMode.dark);
      final pureColors = tester.element(find.text('APPEARANCE')).lc;
      expect(pureColors.pureBlack, isTrue);
      expect(pureColors.bg, const Color(0xFF000000));
      expect(pureColors.text, const Color(0xFFFFFFFF));
      expect(find.text('Pure Black uses a #000000 background with flat, glow-free surfaces.'), findsOneWidget);

      // Back to regular dark mode before checking the accent swatches.
      await tester.ensureVisible(find.text('Dark'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(controller.themeMode, 'dark');

      // Accent swatches restyle the whole app and reset back to the default.
      final teal = find.byTooltip('Teal');
      await tester.ensureVisible(teal);
      await tester.pumpAndSettle();
      await tester.tap(teal);
      await tester.pumpAndSettle();
      expect(controller.accentColorValue, const Color(0xFF0E9F8A));
      final accented = tester.element(find.text('APPEARANCE')).lc;
      expect(accented.accent, accentFor(Brightness.dark, const Color(0xFF0E9F8A)));
      expect(accented.bg, const Color(0xFF000000));
      expect(accented.pureBlack, isFalse);

      final reset = find.text('Reset to default');
      await tester.ensureVisible(reset);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(controller.accentColor, isNull);
      expect(tester.element(find.text('APPEARANCE')).lc.accent, kDefaultDarkAccent);

      // Sections below the fold stay reachable.
      await tester.dragUntilVisible(find.text('TABS'), find.byType(SettingsScreen), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(find.text('TABS'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      playback.dispose();
    });
  });
}
