#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build Mynah.app into ./build.
#   scripts/build-app.sh            build + sign
#   SIGN_ID="-" scripts/build-app.sh  ad-hoc signing (permissions reset on every rebuild)
#   VERSION=0.2.0 SIGN_ID="Developer ID Application: …" scripts/build-app.sh   release build (see release.sh)
set -euo pipefail
cd "$(dirname "$0")/.."

# A stable identity keeps Microphone/Accessibility grants across rebuilds.
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')}"
SIGN_ID="${SIGN_ID:--}"

# --disable-sandbox: SwiftPM's own sandbox can't nest inside an already sandboxed shell.
# Universal binary: Apple Silicon + Intel (FluidAudio runs on CPU/GPU where there is no Neural Engine).
# One build per arch + lipo: `--arch arm64 --arch x86_64` switches SwiftPM to the Xcode build system,
# which sandboxes the compiler and fails inside an already sandboxed shell.
scripts/build-tinyasr.sh  # speech engine library (Rust) linked into the app
scripts/build-llama.sh    # text polish engine (llama.cpp, R58): arm64 dylib, the x86_64 slice does not use it
for arch in arm64 x86_64; do
  swift build -c release --product Mynah --arch "$arch" ${SWIFTPM_FLAGS:---disable-sandbox}
done

APP=build/Mynah.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create .build/arm64-apple-macosx/release/Mynah .build/x86_64-apple-macosx/release/Mynah \
  -output "$APP/Contents/MacOS/Mynah"
cp resources/Info.plist "$APP/Contents/Info.plist"
cp resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"  # regenerate: swift scripts/make-icon.swift
if [[ -n "${VERSION:-}" ]]; then
  plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
  plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-$VERSION}" "$APP/Contents/Info.plist"
fi

# Notarization needs a secure timestamp; local dev builds skip the network round-trip.
if [[ "$SIGN_ID" == Developer\ ID* ]]; then TIMESTAMP=--timestamp; else TIMESTAMP=--timestamp=none; fi

# Media pause/resume helper (vendor/mediaremote-adapter, BSD-3): framework + perl script.
cmake -S vendor/mediaremote-adapter -B .build/mediaremote-adapter -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build .build/mediaremote-adapter --target MediaRemoteAdapter >/dev/null
MR="$APP/Contents/Resources/MediaRemote"
mkdir -p "$MR"
cp -R .build/mediaremote-adapter/MediaRemoteAdapter.framework "$MR/"
cp vendor/mediaremote-adapter/bin/mediaremote-adapter.pl "$MR/"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$MR/MediaRemoteAdapter.framework"

# Sparkle (R54, MIT): the framework from SwiftPM's build dir (already universal) into Contents/Frameworks,
# found via the executable's @executable_path/../Frameworks rpath (Package.swift). Nested helpers are
# re-signed with our identity, innermost first (Sparkle's documented order for Developer ID apps).
FW="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto .build/arm64-apple-macosx/release/Sparkle.framework "$FW"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE"  # MIT notice ships with the binary
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$FW/Versions/B/XPCServices/Installer.xpc"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" --preserve-metadata=entitlements \
  "$FW/Versions/B/XPCServices/Downloader.xpc"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$FW/Versions/B/Autoupdate"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$FW/Versions/B/Updater.app"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$FW"

# llama.cpp (R58, MIT): loaded by the arm64 slice via the same @executable_path/../Frameworks rpath.
cp .build/llama/libllama.dylib "$APP/Contents/Frameworks/libllama.dylib"
cp .build/llama/LICENSE "$APP/Contents/Resources/llama.cpp-LICENSE"
codesign --force --options runtime $TIMESTAMP --sign "$SIGN_ID" "$APP/Contents/Frameworks/libllama.dylib"

codesign --force --options runtime $TIMESTAMP --entitlements resources/Mynah.entitlements \
  --sign "$SIGN_ID" "$APP"
codesign --verify --strict --verbose=1 "$APP"
echo "built $APP (signed with: $SIGN_ID)"
