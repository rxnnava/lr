# Athena

Athena is a calm Flutter reader app for iOS: import EPUB books or your own
text, read websites and light novels, and listen as spoken audio with natural
voices. The app is built unsigned from this repository by GitHub Actions (or on
any Mac with Xcode).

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

## Importing books

- **EPUB**: In Library, tap the **+** button and choose **Import EPUB** (or use
  the **Import EPUB** button on an empty Library or Home screen), then pick an
  `.epub` file from Files. Athena reads the title, author and language from the
  book's metadata, follows the EPUB reading order and turns the chapters into
  paragraphs the reader and voices can use. Headings, paragraphs and list items
  each become a paragraph; scripts, styles, the table of contents and images
  are skipped. The book is saved to the Library and opens in the reader right
  away. Files up to 150 MB are accepted. Copy-protected EPUBs (Adobe ADEPT,
  Readium LCP and similar) are refused with a clear message; EPUBs whose fonts
  are only obfuscated still import normally.
- **Plain text**: In Library, tap **+** and choose **Import text** (or
  **Import text** on an empty screen) to paste or type a chapter, story or
  notes. The text import screen also has an **Import EPUB** shortcut.
- Imported books are stored on this device alongside everything else in the
  Library and Recents.

## Liquid Glass

Glass surfaces in the app - the tab bar and its selector pill, cards and
panels, chips, tags, the segmented control and buttons - use a calm, neutral
take on Apple's Liquid Glass: `shaders/liquid_glass.frag` gently frosts,
magnifies and refracts the backdrop through the pane, with a restrained
red/green/blue dispersion, a soft organic wobble and a neutral white specular
rim along the lit edge. There is no green/purple prism, no rainbow sheen and
no gloss painted over the glass; it stays colour-neutral over any background.

- **The bottom bar** is a floating Apple Books-style capsule with the sections
  Athena already had (Home, Library, Web, Atsu, Settings; each one can be
  hidden or reordered in Settings). Every section is drawn with its own solid
  24px glyph above its label: the glyphs are original filled shapes painted
  in Flutter (`lib/widgets/tab_glyph.dart`), not copied artwork.
- **On iOS 26 and newer**, the bar is rendered with Apple's own
  `UIGlassEffect` through a `UiKitView` bridge (`lib/widgets/native_glass.dart`
  and `ios/Runner/AppDelegate.swift`), so it gets real Liquid Glass refraction,
  lit edge and touch response. It is styled like the Apple Books tab bar: a
  neutral frosted capsule with a neutral selected-tab pill, the selected tab
  in the accent colour and the other tabs in a quieter ink.
- **Everywhere else** (older iOS, Android, desktop, tests, when Liquid Glass
  is turned off, or if the native view is unavailable) the bar is drawn in
  Flutter with the same neutral capsule and pill. At rest the selected tab sits
  on the neutral pill. While dragging, a clear drop lens swells and follows
  the finger, gently magnifying and bending the icons beneath it before
  springing onto the nearest slot. The lens keeps the same calm, neutral glass:
  low dispersion, a soft bend and an even hairline rim all the way round.
- **Liquid Glass off** (Settings > Customisation): every surface becomes a
  flat solid fill and no backdrop filter is drawn.

## Voices

- **NeuTTS family** - four free Public Spaces from Neuphonic, all ready to use:
  - **NeuTTS Mini 1** (CPU, no key needed): all 20 built-in voices, grouped by
    language - Arthur and Nora (English), Jonas and Lena (German), Javier and
    Valeria (Spanish), Camille, Louis and Elise (French), Giulia and Luca
    (Italian), Haruka and Ren (Japanese), Minji and Junho (Korean), Rafael and
    Sofia (Portuguese), and Wei, Lin and Jun (Chinese) - with word-level
    timings for the reader highlight.
  - **NeuTTS Nano** (GPU): built-in reference voices Jo (English), Mateo
    (Spanish), Greta (German) and Juliette (French), and voice cloning in
    those four languages.
  - **NeuTTS Air** (GPU): fast English voice cloning only; no built-in voices.
  - **NeuTTS 2E** (GPU): 28 expressive English voices - four speakers (Emily,
    Paul, Sophie, Steven) across seven emotions (neutral, angry, sad, happy,
    surprised, disgusted, fearful).
  - The GPU models use the free ZeroGPU quota; adding your own free Hugging
    Face token in Settings raises the quota. Mini 1 works without one.
- **Clone a voice for NeuTTS** (voice picker > Clone a voice): record 5 to 8
  seconds of one person speaking clearly (20 seconds at most) or import a WAV,
  MP3 or M4A file, type exactly what the sample says and pick its language.
  Recordings are saved as lossless 24 kHz mono WAV. The sample is copied into
  Athena's own documents folder and the cloned voice appears at the top of the
  matching model's voice list with a Cloned tag. Clones are routed
  automatically to the model that speaks their language: English to Air,
  Spanish, German and French to Nano, everything else to Mini 1. Adding or
  selecting a clone switches to that model, and a clone can be deleted at any
  time. Only clone a voice you have the right to use.
- **Lag-free cloning**: the sample is uploaded once per model and kept in a
  short-lived upload cache (about 55 minutes) shared across paragraphs and
  sentences, so only the text is sent for each new chunk. If the Space has
  forgotten or deleted the sample, Athena uploads it again once automatically.
  The Nano built-in references refresh themselves through the Space's
  `update_defaults` endpoint if they ever go stale.
- The other engines stay available: Edge (free), Kokoro, Kitten TTS 2,
  Supertonic 3, Chatterbox Turbo, your own ElevenLabs voices (with your own
  key) and on-device system voices.
- ElevenLabs speech requests character timestamps with the audio, so the
  reader can follow that voice word by word in real time.

## Playback

- **Word highlighting stays in sync**: Edge, NeuTTS Mini 1 and ElevenLabs
  return real word timings, and the highlight follows those times instead of
  an estimate; the player position is also read more often, so the highlight
  no longer drifts behind or runs ahead of the voice. The CPU engines and the
  GPU NeuTTS models (Air, Nano and 2E, which return audio only) keep their
  weighted estimate, anchored to the audio clock. When a pronunciation
  changes a word, its timings are matched against the respelled word and the
  highlight still lands on the written word.
- **Jump to any word**: double-tap (double-click) a word in the reader to
  start playback at that word, on any paragraph including ones scrolled into
  view. When the paragraph is already loaded in the current playlist the
  player seeks straight to that word's time, even when the run began
  mid-paragraph; otherwise the run is reloaded from that word.
- **Pronunciation guide**: the spellcheck button in the reader toolbar opens
  a sheet where any word can be given a respelling (for example read -> red,
  either -> EYE-ther, GIF -> jif). Special characters are kept exactly as
  typed: IPA letters and stress marks (`/ˈrɛd/`, `ə`, `ð`, `dʒɪf`), hyphens and
  apostrophes, and symbols a voice reads aloud (`%`, `&`, `+`) all work, and
  so do words that contain them (`well-known`, `R&B`, `C++`, `#hashtag`,
  `3.14`, accented words such as `café`). Entries are stored on the device and
  sent to the chosen voice in place of the written word; the page, highlight
  and progress always stay on the original text. Changing the guide starts
  fresh audio for the affected paragraphs.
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
   file inside is `Athena-<version>-unsigned.ipa` (currently
   `Athena-1.8.0-unsigned.ipa`). It is unsigned, so install it with a
   sideloading tool such as Sideloadly or AltStore.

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
- The bundle identifier is `com.lumen.reader`. Existing installs keep their
  saved data when updated.
- The app icon is the teal skull artwork set in
  `ios/Runner/Assets.xcassets/AppIcon.appiconset` (opaque PNGs, all sizes).
