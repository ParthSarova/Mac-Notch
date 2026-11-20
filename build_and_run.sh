#!/bin/bash
set -e

# Mac Notch — Build and Run Script
# Builds the standalone .app bundle using native swiftc and launches it.

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

APP_NAME="MacNotch"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "🔨 Building $APP_NAME..."

# Quit any currently running instance before updating
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.2

# Clean and prepare directory structure
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

# Collect all Swift source files
SWIFT_FILES=$(find MacNotch -name "*.swift" | sort)

# Determine SDK
SDK_PATH=$(xcrun --show-sdk-path)

# Module cache in build directory
CACHE_DIR="$BUILD_DIR/cache"
mkdir -p "$CACHE_DIR"

# Compile executable
swiftc \
    -sdk "$SDK_PATH" \
    -target arm64-apple-macosx14.0 \
    -module-cache-path "$CACHE_DIR" \
    -O \
    -framework AppKit \
    -framework SwiftUI \
    -framework Combine \
    -framework AVFoundation \
    -framework EventKit \
    -framework CoreAudio \
    -framework CoreGraphics \
    -framework IOKit \
    -framework MediaPlayer \
    -framework GroupActivities \
    -framework CoreLocation \
    -framework ServiceManagement \
    -framework Carbon \
    -framework UserNotifications \
    -framework ApplicationServices \
    -framework Security \
    -o "$MACOS_DIR/$APP_NAME" \
    $SWIFT_FILES

# Copy Info.plist and resources
cp MacNotch/Resources/Info.plist "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"
if [ -f MacNotch/Resources/Localizable.strings ]; then
    cp MacNotch/Resources/Localizable.strings "$RESOURCES_DIR/Localizable.strings"
fi
cp -R MacNotch/Resources/Fonts "$RESOURCES_DIR/Fonts"

chmod +x "$MACOS_DIR/$APP_NAME"

# Keep a stable designated requirement across local rebuilds. Without this,
# ad-hoc signing binds TCC permissions to each build's cdhash, so permissions
# like Accessibility stop matching after the executable changes.
codesign --force --deep --sign - \
    --identifier "com.macnotch.app" \
    --requirements '=designated => identifier "com.macnotch.app"' \
    "$APP_BUNDLE"

echo "✅ Built $APP_BUNDLE successfully!"
echo "🚀 Launching $APP_NAME..."

# Launch the app
open "$APP_BUNDLE"
