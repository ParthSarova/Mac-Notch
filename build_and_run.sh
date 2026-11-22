#!/bin/bash
set -e

# Mac Notch — Build and Run Script
# Builds the standalone .app bundle using native swiftc and launches it.

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"

APP_NAME="MacNotch"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
# Build into a staging bundle first so a failed build never leaves the
# running app quit with nothing to replace it (this script is also run by
# the in-app updater).
STAGING_BUNDLE="$BUILD_DIR/staging/$APP_NAME.app"
FINAL_APP_BUNDLE="$APP_BUNDLE"
APP_BUNDLE="$STAGING_BUNDLE"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "🔨 Building $APP_NAME..."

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

# Record which commit and folder this build came from so the app can tell
# when a newer version is on GitHub and rebuild itself from this folder.
PLIST="$CONTENTS_DIR/Info.plist"
SOURCE_COMMIT=$(git -C "$PROJECT_DIR" rev-parse HEAD 2>/dev/null || echo "")
if [ -n "$(git -C "$PROJECT_DIR" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    SOURCE_DIRTY=true
else
    SOURCE_DIRTY=false
fi
plutil -replace MNSourceCommit -string "$SOURCE_COMMIT" "$PLIST"
plutil -replace MNSourceDirectory -string "$PROJECT_DIR" "$PLIST"
plutil -replace MNSourceDirty -bool "$SOURCE_DIRTY" "$PLIST"

# Keep a stable designated requirement across local rebuilds. Without this,
# ad-hoc signing binds TCC permissions to each build's cdhash, so permissions
# like Accessibility stop matching after the executable changes.
codesign --force --deep --sign - \
    --identifier "com.macnotch.app" \
    --requirements '=designated => identifier "com.macnotch.app"' \
    "$APP_BUNDLE"

# Quit the running instance only now that the new build is ready, then swap it in.
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 0.5
rm -rf "$FINAL_APP_BUNDLE"
mv "$APP_BUNDLE" "$FINAL_APP_BUNDLE"
APP_BUNDLE="$FINAL_APP_BUNDLE"

echo "✅ Built $APP_BUNDLE successfully!"
echo "🚀 Launching $APP_NAME..."

# Launch the app
open "$APP_BUNDLE"
