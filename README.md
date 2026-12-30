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
Liquid Glass lens: it magnifies and refracts the backdrop through
`shaders/liquid_glass.frag`, with only a faint tint and a hairline rim on
top. Nothing paints a gloss, specular highlight, diagonal sheen or inner shade
over the glass.

- **The selector pill** is the clearest piece: almost no tint, its own
  magnifying lens and rim, and liquid movement - it stretches along the bar and
  thins slightly as a drag speeds up, then springs to the nearest slot on
  release with a gentle overshoot that carries the flick's velocity.
- **The bar itself** is a little dimmer than the pill but still clear: a faint
  neutral shade sits under its lens, so the pill reads as the brighter drop of
  glass resting on it.
- **iOS 26 and newer, built with Xcode 26**: the bar is a real UIKit view using
  Apple's `UIGlassEffect` - regular glass with a faint neutral shade for the
  bar and clear glass for the pill, with SF Symbols and labels drawn on top.
  The pill can be tapped or dragged across the tabs; tab colours cross-fade as
  the selection changes.
- **Everything else** (older iOS, other platforms, a build made with older
  Xcode, or when Liquid Glass is switched off in Settings > Customisation): the
  app uses its own Flutter shader bar, which behaves the same way. With Liquid
  Glass off, every surface becomes a flat solid fill and no backdrop filter is
  drawn.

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

- The bundle identifier is `com.lumen.reader`. Existing installs keep their
  saved data when updated.
- The app icon is the teal skull artwork set in
  `ios/Runner/Assets.xcassets/AppIcon.appiconset` (opaque PNGs, all sizes).
