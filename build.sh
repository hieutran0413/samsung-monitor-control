#!/bin/bash
set -euo pipefail

case "${1:-}" in
    "") BUILD_ONLY=false ;;
    --build-only) BUILD_ONLY=true ;;
    *) echo "Usage: $0 [--build-only]" >&2; exit 2 ;;
esac

cd "$(dirname "$0")"
APP_NAME="Samsung Monitor Control"
APP_FILENAME="${APP_NAME}.app"
BUILD_DIR="$PWD/build"
BUILT_APP="${BUILD_DIR}/${APP_FILENAME}"
TARGET_APP="/Applications/${APP_FILENAME}"

# Prefer the existing development signing requirement so macOS permissions can survive updates.
SIGNING_IDENTITY="${CODE_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ && !/REVOKED/ && !found {print $2; found=1}')}"
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"

echo "==> Biên dịch ứng dụng SwiftPM..."
xcrun swift build --configuration release --product SamsungMonitorControl
BIN_DIR="$(xcrun swift build --configuration release --show-bin-path)"
make -C vendor/m1ddc

mkdir -p "$BUILD_DIR"
STAGING_DIR="$(mktemp -d "${BUILD_DIR}/.stage.XXXXXX")"
INSTALL_DIR=""
cleanup() {
    if [ -n "$INSTALL_DIR" ]; then
        if [ -d "${INSTALL_DIR}/Previous.app" ] && [ ! -e "$TARGET_APP" ]; then
            if ! mv "${INSTALL_DIR}/Previous.app" "$TARGET_APP"; then
                echo "Bản trước còn tại ${INSTALL_DIR}/Previous.app" >&2
                return
            fi
        fi
        rm -rf "$INSTALL_DIR"
    fi
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

STAGED_APP="${STAGING_DIR}/${APP_FILENAME}"
CONTENTS_DIR="${STAGED_APP}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> Đóng gói ứng dụng và tài nguyên SettingsDesignKit..."
xcrun swiftc -O -target "$(uname -m)-apple-macosx14.0" Agent/main.swift DisplayControl.swift MonitorModel.swift -o "${MACOS_DIR}/${APP_NAME}"
install -m 755 "${BIN_DIR}/SamsungMonitorControl" "${MACOS_DIR}/SamsungMonitorUI"
install -m 755 samsung_ipc.py "${RESOURCES_DIR}/samsung_ipc.py"
install -m 755 vendor/m1ddc/m1ddc "${RESOURCES_DIR}/m1ddc"
install -m 644 vendor/m1ddc/LICENSE "${RESOURCES_DIR}/m1ddc-LICENSE"
cp -R "${BIN_DIR}/SettingsDesignKit_SettingsDesignKit.bundle" "$RESOURCES_DIR/"

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Samsung Monitor Control</string>
    <key>CFBundleIdentifier</key>
    <string>com.hieutran.samsungmonitorcontrol</string>
    <key>CFBundleName</key>
    <string>Samsung Monitor Control</string>
    <key>CFBundleDisplayName</key>
    <string>Samsung Monitor Control</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.1.0</string>
    <key>CFBundleVersion</key>
    <string>2.1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Ứng dụng cần kết nối mạng cục bộ để ghép nối và điều khiển Samsung ViewFinity S9.</string>
</dict>
</plist>
PLIST

echo "==> Ký và kiểm tra ứng dụng..."
codesign --force --sign "$SIGNING_IDENTITY" "${RESOURCES_DIR}/m1ddc"
codesign --force --identifier com.hieutran.samsungmonitorcontrol --sign "$SIGNING_IDENTITY" "${MACOS_DIR}/SamsungMonitorUI"
codesign --force --sign "$SIGNING_IDENTITY" "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"
rm -rf "$BUILT_APP"
mv "$STAGED_APP" "$BUILT_APP"

if "$BUILD_ONLY"; then
    echo "Đã đóng gói: $BUILT_APP"
    exit 0
fi

echo "==> Cài bản mới vào /Applications..."
INSTALL_DIR="$(mktemp -d "/Applications/.SamsungMonitorControl-install.XXXXXX")"
ditto "$BUILT_APP" "${INSTALL_DIR}/${APP_FILENAME}"
codesign --verify --deep --strict "${INSTALL_DIR}/${APP_FILENAME}"
killall SamsungMonitorUI 2>/dev/null || true
killall "$APP_NAME" 2>/dev/null || true
if [ -e "$TARGET_APP" ]; then
    mv "$TARGET_APP" "${INSTALL_DIR}/Previous.app"
fi
mv "${INSTALL_DIR}/${APP_FILENAME}" "$TARGET_APP"
if ! open "$TARGET_APP"; then
    # Launch Services may still be retiring the previous process.
    sleep 1
    open "$TARGET_APP"
fi
echo "Đã cài và khởi chạy: $TARGET_APP"
