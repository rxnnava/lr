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

## Liquid Glass tab bar

The floating bottom tab bar is as clear as it can be: no frost and no fill, so
the content behind it stays visible while the lens magnifies and refracts it.

- **iOS 26 and newer, built with Xcode 26**: the bar is a real UIKit view using
  Apple's `UIGlassEffect` - a clear glass capsule for the bar and a regular
  glass pill for the selected tab, with SF Symbols and labels drawn on top. The
  pill can be tapped or dragged across the tabs and springs back to the nearest
  slot on release.
- **Everything else** (older iOS, other platforms, a build made with older
  Xcode, or when Liquid Glass is switched off in Settings > Customisation): the
  app uses its own Flutter shader bar, which behaves the same way.

The native bar lives entirely in `ios/Runner/AppDelegate.swift` and talks to
Dart through the `athena/native_glass` method channel and the
`athena/glass_tab_bar` platform view. The Dart side is
`lib/widgets/native_glass.dart`, and it falls back to the shader bar whenever
the native side is unavailable.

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
