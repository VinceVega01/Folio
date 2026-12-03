#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Folio"
BUNDLE_ID="io.github.vincevega01.folio"
VERSION_FILE="${PROJECT_DIR}/Sources/Folio/Core/AppVersion.swift"
VERSION="$(sed -nE 's/^[[:space:]]*public static let current = "([^"]+)"/\1/p' "${VERSION_FILE}" | head -n 1)"
BUILD_NUMBER="$(sed -nE 's/^[[:space:]]*public static let buildNumber = "([^"]+)"/\1/p' "${VERSION_FILE}" | head -n 1)"
if [[ -z "${VERSION}" || -z "${BUILD_NUMBER}" ]]; then
    echo "Error: Could not read VERSION/BUILD_NUMBER from ${VERSION_FILE}" >&2
    exit 1
fi
TARGET_APP="${TARGET_APP:-/Applications/${APP_NAME}.app}"
TMP_ICONSET="${PROJECT_DIR}/.build/AppIcon.iconset"
TMP_ICNS="${PROJECT_DIR}/.build/AppIcon.icns"

cd "${PROJECT_DIR}"

echo "==> Building ${APP_NAME} (Release, native arm64)..."
swift build -c release

BIN_PATH="${PROJECT_DIR}/.build/release/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: Binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Generating native macOS AppIcon.icns..."
rm -rf "${TMP_ICONSET}" "${TMP_ICNS}"
swift "${PROJECT_DIR}/scripts/generate_icon.swift" "${TMP_ICONSET}"
iconutil -c icns "${TMP_ICONSET}" -o "${TMP_ICNS}"

echo "==> Bundling ${TARGET_APP}..."
rm -rf "${TARGET_APP}"
mkdir -p "${TARGET_APP}/Contents/MacOS" "${TARGET_APP}/Contents/Resources"

cp "${BIN_PATH}" "${TARGET_APP}/Contents/MacOS/${APP_NAME}"
chmod +x "${TARGET_APP}/Contents/MacOS/${APP_NAME}"
cp "${TMP_ICNS}" "${TARGET_APP}/Contents/Resources/AppIcon.icns"

cat > "${TARGET_APP}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>de</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Folio benötigt Zugriff auf Apple Numbers, um dein Bücherinventar direkt als native .numbers-Tabelle zu speichern.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc code signing ${TARGET_APP}..."
codesign --force --deep --sign - "${TARGET_APP}"

echo "==> Cleaning temporary build artifacts to keep disk usage tiny..."
rm -rf "${TMP_ICONSET}" "${TMP_ICNS}"

echo "==> Done! Installed at ${TARGET_APP} ($(du -sh "${TARGET_APP}" | awk '{print $1}'))"
