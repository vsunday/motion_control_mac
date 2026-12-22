#!/bin/sh
# Fallback build without opening Xcode.
# Requires Xcode Command Line Tools (swiftc). Produces an ad-hoc signed
# app bundle in build/. Note: ad-hoc signing means macOS may ask for
# Camera/Accessibility permission again after each rebuild.
set -eu

cd "$(dirname "$0")"

APP="build/MotionWindowControl.app"
ARCH="$(uname -m)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -parse-as-library \
    -target "${ARCH}-apple-macos13.0" \
    -o "$APP/Contents/MacOS/MotionWindowControl" \
    MotionWindowControl/*.swift

# Expand the build-setting placeholders in Info.plist.
sed \
    -e 's/$(DEVELOPMENT_LANGUAGE)/en/g' \
    -e 's/$(EXECUTABLE_NAME)/MotionWindowControl/g' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.yy.MotionWindowControl/g' \
    -e 's/$(PRODUCT_NAME)/MotionWindowControl/g' \
    -e 's/$(MARKETING_VERSION)/0.1.0/g' \
    -e 's/$(CURRENT_PROJECT_VERSION)/1/g' \
    -e 's/$(MACOSX_DEPLOYMENT_TARGET)/13.0/g' \
    MotionWindowControl/Info.plist > "$APP/Contents/Info.plist"

codesign --force --deep --sign - \
    --entitlements MotionWindowControl/MotionWindowControl.entitlements \
    --options runtime \
    "$APP"

echo "Built $APP"
echo "Run it with: open $APP"
