# Athena

Athena is a calm Flutter reader app for iOS: read websites, light novels and any
text as spoken audio with natural voices. The app is built unsigned from this
repository by GitHub Actions (or on any Mac with Xcode).

## What is in here

- `lib/` - Flutter app source (screens, reader, voices, Liquid Glass widgets).
- `shaders/liquid_glass.frag` - the Flutter shader used for the glass surfaces
  and for the bottom tab bar on non-iOS-26 devices.
- `ios/` - the iOS Runner Xcode project, including the native Liquid Glass tab
  bar in `ios/Runner/AppDelegate.swift`.
- `android/` - the Android Runner.
- `scripts/build_unsigned_ipa.sh` - builds `Runner.app` with
  `flutter build ios --release --no-codesign` and zips it into
  `build/ios/ipa/Athena-<version>-unsigned.ipa`.
- `scripts/pack_source_zip.py` - refreshes `source.zip`, the archive the
  GitHub Actions workflow builds from.
- `test/` - Flutter widget and unit tests.

## Liquid Glass

Every surface in the app - the tab bar and its selector pill, cards and panels,
chips, tags, the segmented control and every button - is a clear, unfrosted
Liquid Glass lens: it gently magnifies and refracts the backdrop through
`shaders/liquid_glass.frag`, with the bend and the rim band spread evenly
around every edge and only a faint tint and a hairline rim on top. Nothing
paints a gloss, specular highlight, diagonal sheen or inner shade over the
glass.

- **The bottom bar** is a floating glass capsule with the sections Athena
  already had (Home, Library, Web, Atsu, Settings; each one can be hidden or
  reordered in Settings). Every section is drawn with its own solid 24px glyph
  above its label: the glyphs are original filled shapes painted in Flutter
  (`lib/widgets/tab_glyph.dart`), not copied artwork.
- **At rest**, the tab bar is a clear, slightly dimmed glass capsule over the
  content. The selected tab sits on a soft pill tinted with the accent colour,
  and its icon and label are drawn in the accent colour; the other tabs stay
  dimmed white in dark mode (dimmed dark ink in light mode).
- **While moving**, the pill becomes a clear drop of liquid glass: no fill, no
  tint and no frost, just a hairline edge. It swells slightly, stretches along
  the bar and settles back on release. It sits on top of the icons and labels,
  so its lens magnifies and bends whatever passes under it. The lens is
  deliberately gentle: a slight magnification (about 7 percent) and a soft
  bend that fades out towards the middle of the pill, and the rim runs evenly
  all the way round, not just along the bottom edge. Only a faint hairline
  fringe of colour follows the edge, so the pill never turns into a rainbow
  band. The tab under the drop is highlighted in the accent colour live as it
  crosses each slot. On release the drop springs to the nearest slot with a
  gentle overshoot and hands back to the resting tinted pill.
- **The bar is drawn in Flutter on every platform**, so the moving drop can
  really refract the tabs beneath it and carry its even rim. The earlier UIKit
  `UIGlassEffect` bar is still compiled into `ios/Runner/AppDelegate.swift` but is
  no longer used for the tab bar, because Apple's material cannot bend the
  icons underneath or shape the rim the way the shader does.
- **Liquid Glass off** (Settings > Customisation): every surface becomes a
  flat solid fill and no backdrop filter is drawn.

## Voices

- **NeuTTS Mini 1** is built in as a free cloud engine with all 20 of the
  model's built-in voices, grouped by language: Arthur and Nora (English),
  Jonas and Lena (German), Javier and Valeria (Spanish), Camille, Louis and
  Elise (French), Giulia and Luca (Italian), Haruka and Ren (Japanese), Minji
  and Junho (Korean), Rafael and Sofia (Portuguese), and Wei, Lin and Jun
  (Chinese). The Space only ships two built-in English voices, Arthur and
  Nora; the other 18 each speak another language. It runs on a public Hugging
  Face CPU Space and needs no key.
- **Clone a voice for NeuTTS Mini 1** (voice picker > Clone a voice): record
  5 to 8 seconds of one person speaking clearly (20 seconds at most) or import
  a WAV, MP3 or M4A file, type exactly what the sample says and pick its
  language. The sample is copied into Athena's own documents folder and the
  cloned voice appears at the top of the NeuTTS list with a Cloned tag, ready
  to speak any language the model knows. It can be deleted at any time. The
  sample is sent to the free Space only when a paragraph is spoken with that
  voice; because the Space deletes uploads after about an hour, Athena uploads
  the stored sample again whenever it is needed. Only clone a voice you have
  the right to use.
- The other engines stay available: Edge (free), Kokoro, Kitten TTS 2,
  Supertonic 3, your own ElevenLabs voices (with your own key) and on-device
  system voices.
- ElevenLabs speech requests character timestamps with the audio, so the
  reader can follow that voice word by word in real time.

## Playback

- **Word highlighting stays in sync**: Edge, NeuTTS Mini 1 and ElevenLabs
  return real word timings, and the highlight follows those times instead of
  an estimate; the player position is also read more often, so the highlight
  no longer drifts behind or runs ahead of the voice. The CPU engines keep
  their weighted estimate, anchored to the audio clock. When a pronunciation
  changes a word, its timings are matched against the respelled word and the
  highlight still lands on the written word.
- **Jump to any word**: double-tap (double-click) a word in the reader to
  start playback at that word, on any paragraph including ones scrolled into
  view. When the paragraph is already loaded in the current playlist the
  player seeks straight to that word's time, even when the run began
  mid-paragraph; otherwise the run is reloaded from that word.
- **Pronunciation guide**: the spellcheck button in the reader toolbar opens
  a sheet where any word can be given a respelling (for example read -> red,
  either -> EYE-ther, GIF -> jif). Entries are stored on the device and sent
  to the chosen voice in place of the written word; the page, highlight and
  progress always stay on the original text. Changing the guide starts fresh
  audio for the affected paragraphs.
- Read-aloud with the cloud voices loads the paragraphs as **one audio
  playlist** instead of one clip at a time: the current paragraph and the
  prepared lookahead (up to six more) go into the player together, and each
  later clip is appended as soon as it has been synthesized. The player walks
  from one paragraph to the next by itself, so paragraphs run into each other
  without the pause and restart between them; Athena only follows the player's
  paragraph index to move the highlight and the page.
- Skipping forward or back inside the loaded run seeks within the playlist
  rather than reloading it. Choosing another voice stops the playlist from
  growing, and the next paragraph or skip is loaded afresh in the new voice.
- Sleep at end of paragraph trims the playlist back to the paragraph that is
  playing, so the player comes to rest at that paragraph's end; pressing play
  again starts a fresh run from the next paragraph.
- On-device (system) voices use the platform speech engine through
  `flutter_tts` and are not part of the clip playlist.

## Building

### GitHub Actions (no Mac needed)

The **Build unsigned iOS IPA** workflow builds the project packed in
`source.zip` at the repository root (the workflow file is kept as originally
uploaded). After changing anything in the project, refresh the archive:

```bash
python scripts/pack_source_zip.py
```

Then:

1. Open the **Actions** tab, choose **Build unsigned iOS IPA** and run the
   workflow on `main`.
2. When it finishes, download the `Lumen-Reader-unsigned-IPA` artifact; the
   file inside is `Athena-<version>-unsigned.ipa`. It is unsigned, so install
   it with a sideloading tool such as Sideloadly or AltStore.

Once the workflow is allowed to be edited (it needs the `workflow` permission
on the GitHub login), the zip step can be dropped and the workflow can build
straight from the repository root.

### On a Mac

```bash
bash scripts/build_unsigned_ipa.sh
```

This needs macOS, Xcode (26 or newer for the native Liquid Glass bar) and
Flutter 3.44.7 or newer.

## Tests

```bash
flutter pub get
flutter test
```

## Notes

- Athena needs iOS 14 or newer: importing a voice sample uses a document
  picker that requires it.
- Athena needs iOS 14 or newer: importing a voice sample uses a document
  picker that requires it.
- The bundle identifier is `com.lumen.reader`. Existing installs keep their
  saved data when updated.
- The app icon is the teal skull artwork set in
  `ios/Runner/Assets.xcassets/AppIcon.appiconset` (opaque PNGs, all sizes).
