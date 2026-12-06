#!/usr/bin/env bash
# Builds "PDF Viewer.app" and the `pdfparse` command-line tool into ./build.
#
#   scripts/build-app.sh               # release build for this Mac's architecture
#   scripts/build-app.sh --universal   # Apple silicon + Intel
#   scripts/build-app.sh --install     # also copy the app to /Applications
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="PDF Viewer"
EXECUTABLE="PDFViewer"
CONFIGURATION="release"
UNIVERSAL=0
INSTALL=0

usage() {
  sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    --debug) CONFIGURATION="debug" ;;
    --install) INSTALL=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; usage >&2; exit 2 ;;
  esac
done

BUILD_ARGS=(-c "$CONFIGURATION")
if [[ $UNIVERSAL == 1 ]]; then
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi

echo "==> Building ($CONFIGURATION)…"
swift build "${BUILD_ARGS[@]}" --product "$EXECUTABLE"
swift build "${BUILD_ARGS[@]}" --product pdfparse
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

OUT_DIR="$ROOT/build"
APP="$OUT_DIR/$APP_NAME.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
if [[ -f "$ROOT/Support/AppIcon.icns" ]]; then
  cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist"
fi
cp "$BIN_DIR/pdfparse" "$OUT_DIR/pdfparse"

# Ad-hoc signature so the app runs on Apple silicon without a developer ID.
codesign --force --sign - "$APP"
codesign --force --sign - "$OUT_DIR/pdfparse"

echo "==> Done"
echo "    App: $APP"
echo "    CLI: $OUT_DIR/pdfparse"

if [[ $INSTALL == 1 ]]; then
  DEST="/Applications"
  if [[ ! -w "$DEST" ]]; then
    DEST="$HOME/Applications"
    mkdir -p "$DEST"
  fi
  rm -rf "$DEST/$APP_NAME.app"
  cp -R "$APP" "$DEST/"
  echo "==> Installed to $DEST/$APP_NAME.app"
fi
