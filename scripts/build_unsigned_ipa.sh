#!/usr/bin/env bash
# Builds Athena for iOS without code signing and packages the result as an
# unsigned .ipa for sideloading tools such as Sideloadly or AltStore.
#
# Requirements: macOS with Xcode 26 (needed for Apple's Liquid Glass tab bar on
# iOS 26+; older Xcode still builds, and the app then keeps its Flutter shader
# tab bar) and Flutter 3.44.7 or newer stable.
# Usage (from the repository root or anywhere):
#   bash scripts/build_unsigned_ipa.sh
#
# Output:
#   build/ios/ipa/Athena-<version>-unsigned.ipa
set -euo pipefail

cd "$(dirname "$0")/.."

if [ "$(uname -s)" != "Darwin" ]; then
  echo "iOS builds require macOS with Xcode. Run this script on a Mac or in CI." >&2
  exit 1
fi

VERSION_LINE="$(awk '/^version:[[:space:]]/ { print $2; exit }' pubspec.yaml)"
VERSION="${VERSION_LINE%%+*}"
if [ -z "$VERSION" ]; then
  echo "Could not read the version from pubspec.yaml." >&2
  exit 1
fi

echo "==> Toolchain"
xcodebuild -version
swift --version 2>&1 | head -n 1 || true
flutter --version

echo "==> Fetching Flutter packages"
flutter pub get

echo "==> Building Runner.app for iOS (release, no code signing)"
flutter build ios --release --no-codesign

APP_PATH="build/ios/iphoneos/Runner.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Expected build output not found: $APP_PATH" >&2
  exit 1
fi

OUT_DIR="build/ios/ipa"
IPA_NAME="Athena-${VERSION}-unsigned.ipa"
rm -rf "$OUT_DIR/Payload"
mkdir -p "$OUT_DIR/Payload"
cp -R "$APP_PATH" "$OUT_DIR/Payload/Runner.app"

echo "==> Packaging $IPA_NAME"
rm -f "$OUT_DIR/$IPA_NAME"
(cd "$OUT_DIR" && zip -qry "$IPA_NAME" Payload)

echo "Done: $OUT_DIR/$IPA_NAME"
