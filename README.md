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

- **At rest**, the tab bar is a clear, slightly dimmed glass capsule over the
  content. The selected tab sits on a soft pill tinted with the accent colour,
  and its icon and label are drawn in the accent colour; the other tabs stay
  white in dark mode (dark ink in light mode).
- **While moving**, the pill becomes a completely clear drop of liquid glass:
  no fill, no tint and no frost, just a hairline edge. It swells, stretches
  along the bar and thins out as the drag speeds up. It sits on top of the
  icons and labels, so its own lens magnifies and bends whatever passes under
  it, with chromatic dispersion and a full rainbow band around the rim
  (`rainbow` on `LiquidGlass`, zero on every other surface). The tab
  under the drop is highlighted in the accent colour live as it crosses each
  slot. On release the drop springs to the nearest slot with a gentle
  overshoot and hands back to the resting tinted pill.
- **The bar is drawn in Flutter on every platform**, so the moving drop can
  really refract the tabs and split its rim into colour. The earlier UIKit
  `UIGlassEffect` bar is still compiled into `ios/Runner/AppDelegate.swift` but is
  no longer used for the tab bar, because Apple's material cannot bend the
  icons underneath or produce the rainbow dispersion.
- **Liquid Glass off** (Settings > Customisation): every surface becomes a
  flat solid fill and no backdrop filter is drawn.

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
