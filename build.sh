#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT/build"
APP_NAME="AffinityTouchBar"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"

SOURCES=(
  "$ROOT/Sources/PresetModels.swift"
  "$ROOT/Sources/TouchBarBridge.swift"
  "$ROOT/Sources/HUDOverlay.swift"
  "$ROOT/Sources/ActionExecutor.swift"
  "$ROOT/Sources/AffinityMonitor.swift"
  "$ROOT/Sources/HotKeyManager.swift"
  "$ROOT/Sources/TouchBarController.swift"
  "$ROOT/Sources/CustomizerWindowController.swift"
  "$ROOT/Sources/MenuBarController.swift"
  "$ROOT/Sources/main.swift"
)

# Detect whether the active Swift toolchain includes x86_64 compatibility static libs (needed for macOS <13.0 on Intel)
DEV_DIR="$(xcode-select -p)"
COMPAT_LIB=""
for candidate in \
  "$DEV_DIR/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx/libswiftCompatibility56.a" \
  "$DEV_DIR/usr/lib/swift/macosx/libswiftCompatibility56.a"; do
  if [[ -f "$candidate" ]]; then
    COMPAT_LIB="$candidate"
    break
  fi
done

HAS_X86_COMPAT=0
if [[ -n "$COMPAT_LIB" ]] && lipo -archs "$COMPAT_LIB" 2>/dev/null | grep -q "x86_64"; then
  HAS_X86_COMPAT=1
fi

ARM_MIN_OS="${ARM_MIN_OS:-${MIN_OS:-11.0}}"
if [[ -n "${MIN_OS:-}" ]]; then
  X86_MIN_OS="$MIN_OS"
elif [[ "$HAS_X86_COMPAT" -eq 1 ]]; then
  X86_MIN_OS="10.15"
else
  X86_MIN_OS="13.0"
fi

echo "==> Cleaning build directory..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

FRAMEWORKS=(
  -framework AppKit
  -framework ApplicationServices
  -framework Carbon
  -framework WebKit
  -Xlinker -weak_framework -Xlinker UniformTypeIdentifiers
)

echo "==> Compiling arm64 slice (Apple Silicon M1/M2, min macOS ${ARM_MIN_OS})..."
swiftc -O -swift-version 5 -target "arm64-apple-macosx${ARM_MIN_OS}" \
  "${FRAMEWORKS[@]}" \
  "${SOURCES[@]}" -o "$BUILD_DIR/${APP_NAME}-arm64"

echo "==> Compiling x86_64 slice (Intel MacBook Pro, min macOS ${X86_MIN_OS})..."
swiftc -O -swift-version 5 -target "x86_64-apple-macosx${X86_MIN_OS}" \
  "${FRAMEWORKS[@]}" \
  "${SOURCES[@]}" -o "$BUILD_DIR/${APP_NAME}-x86_64"

echo "==> Creating Universal Binary with lipo..."
lipo -create "$BUILD_DIR/${APP_NAME}-arm64" "$BUILD_DIR/${APP_NAME}-x86_64" \
  -output "$MACOS_DIR/$APP_NAME"
rm -f "$BUILD_DIR/${APP_NAME}-arm64" "$BUILD_DIR/${APP_NAME}-x86_64"

echo "==> Generating AppIcon.icns..."
swift "$ROOT/assets/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "==> Copying Info.plist, customizer UI, AffinityScripts, and default presets..."
cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Presets/default_presets.json" "$RES_DIR/default_presets.json"
cp "$ROOT/assets/customizer.html" "$RES_DIR/customizer.html"
cp -R "$ROOT/AffinityScripts" "$RES_DIR/AffinityScripts"

# Record exact per-architecture minimum OS in Info.plist
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $X86_MIN_OS" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Delete :LSMinimumSystemVersionByArchitecture" "$CONTENTS/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersionByArchitecture dict" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersionByArchitecture:arm64 string $ARM_MIN_OS" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersionByArchitecture:x86_64 string $X86_MIN_OS" "$CONTENTS/Info.plist"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q "AffinityTouchBar Local Dev"; then
    SIGN_IDENTITY="AffinityTouchBar Local Dev"
  else
    SIGN_IDENTITY="-"
  fi
fi
echo "==> Code signing bundle (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "==> Verifying binary architectures..."
lipo -info "$MACOS_DIR/$APP_NAME"

DO_ZIP=0
DO_DMG=0
DO_RUN=0
for arg in "$@"; do
  case "$arg" in
    --zip) DO_ZIP=1 ;;
    --dmg) DO_DMG=1 ;;
    --run) DO_RUN=1 ;;
  esac
done

if [[ "$DO_ZIP" -eq 1 ]]; then
  echo "==> Packaging release zip..."
  ditto -c -k --keepParent "$APP_BUNDLE" "$BUILD_DIR/${APP_NAME}-Universal-macOS.zip"
  echo "Release archive: $BUILD_DIR/${APP_NAME}-Universal-macOS.zip"
fi

if [[ "$DO_DMG" -eq 1 ]]; then
  echo "==> Packaging release dmg..."
  DMG_STAGE="$BUILD_DIR/dmg_staging"
  DMG_PATH="$BUILD_DIR/${APP_NAME}-Universal-macOS.dmg"
  rm -rf "$DMG_STAGE" "$DMG_PATH"
  mkdir -p "$DMG_STAGE"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/"
  ln -s /Applications "$DMG_STAGE/Applications"
  hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH"
  rm -rf "$DMG_STAGE"
  echo "Release DMG: $DMG_PATH"
fi

if [[ "$DO_RUN" -eq 1 ]]; then
  echo "==> Launching $APP_NAME..."
  pkill -x "$APP_NAME" 2>/dev/null || true
  open "$APP_BUNDLE"
fi

echo "Done! App bundle ready at: $APP_BUNDLE"
