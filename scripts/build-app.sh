#!/usr/bin/env bash
set -euo pipefail

# Ensure Xcode's developer directory is used when xcode-select points to Command Line Tools
# (needed for SwiftUIMacros / Swift Testing).
if [[ -z "${DEVELOPER_DIR:-}" ]] && [[ "$(xcode-select -p 2>/dev/null || true)" == *CommandLineTools* ]] && [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"

DEFAULT_VERSION="0.1.0"
if [[ -f "$ROOT_DIR/VERSION" ]]; then
  DEFAULT_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
fi

APP_NAME="${APP_NAME:-Biseo}"
BUNDLE_ID="${BUNDLE_ID:-com.knightlightdigital.biseo}"
APP_VERSION="${APP_VERSION:-$DEFAULT_VERSION}"
APP_BUILD="${APP_BUILD:-1}"
APP_CATEGORY="${APP_CATEGORY:-public.app-category.productivity}"
ICON_SRC="$ROOT_DIR/assets/biseo_icon.png"

UNIVERSAL=0

for arg in "$@"; do
  case "$arg" in
    --universal)
      UNIVERSAL=1
      ;;
    -h|--help)
      echo "Usage: $0 [--universal]"
      echo "  --universal  Build universal (arm64 + x86_64) Swift binary"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

BUNDLE="$DIST_DIR/${APP_NAME}.app"

echo "==> Building ${APP_NAME} (release)..."
if [[ "$UNIVERSAL" -eq 1 ]]; then
  (cd "$ROOT_DIR" && swift build -c release --arch arm64 --arch x86_64)
  BIN_DIR="$(cd "$ROOT_DIR" && swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
  (cd "$ROOT_DIR" && swift build -c release)
  BIN_DIR="$(cd "$ROOT_DIR" && swift build -c release --show-bin-path)"
fi

BIN_PATH="${BIN_DIR}/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: Compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Assembling ${BUNDLE}..."
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS" "${BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${BUNDLE}/Contents/MacOS/${APP_NAME}"

# Copy SwiftPM resource bundles (CSS themes + icon)
for resource_bundle in "${BIN_DIR}"/*.bundle; do
  if [[ -d "${resource_bundle}" ]]; then
    cp -R "${resource_bundle}" "${BUNDLE}/Contents/Resources/"
  fi
done

# Generate multi-resolution macOS AppIcon.icns from assets/biseo_icon.png
ICON_PLIST_ENTRY=""
if [[ -f "${ICON_SRC}" ]]; then
  echo "==> Generating macOS AppIcon.icns from ${ICON_SRC}..."
  TMP_DIR="$(mktemp -d)"
  ICONSET_DIR="${TMP_DIR}/AppIcon.iconset"
  mkdir -p "${ICONSET_DIR}"

  for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "${size}" "${size}" "${ICON_SRC}" --out "${ICONSET_DIR}/icon_${size}x${size}.png" >/dev/null
    sips -z "${double}" "${double}" "${ICON_SRC}" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" >/dev/null
  done

  iconutil -c icns "${ICONSET_DIR}" -o "${BUNDLE}/Contents/Resources/AppIcon.icns"
  rm -rf "${TMP_DIR}"

  if [[ -f "${BUNDLE}/Contents/Resources/AppIcon.icns" ]]; then
    ICON_PLIST_ENTRY=$'    <key>CFBundleIconFile</key>\n    <string>AppIcon</string>'
  fi
fi

cat > "${BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
${ICON_PLIST_ENTRY}
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>${APP_CATEGORY}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 David Knighton, Knightlight Digital LLC. PolyForm Noncommercial License 1.0.0.</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>Biseo uses Reminders access when the Apple Reminders plugin is enabled to sync tasks two-way between your Markdown notes and macOS Reminders.app.</string>
    <key>NSRemindersUsageDescription</key>
    <string>Biseo uses Reminders access when the Apple Reminders plugin is enabled to sync tasks two-way between your Markdown notes and macOS Reminders.app.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Biseo uses Automation access when the Apple Mail plugin is enabled to capture selected emails and attachments from macOS Mail.app into your Markdown notes.</string>
</dict>
</plist>
EOF

echo "==> Built: ${BUNDLE}"
echo "    Bundle ID: ${BUNDLE_ID}"
echo "    App Name:  ${APP_NAME}"
echo "    Version:   ${APP_VERSION} (${APP_BUILD})"
echo "    Size:      $(du -sh "${BUNDLE}" | awk '{print $1}')"
echo "    Launch:    open \"${BUNDLE}\""
