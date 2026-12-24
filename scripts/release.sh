#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build, sign with Developer ID, notarize and package Mynah as a DMG, signed for Sparkle updates.
#
#   scripts/release.sh 0.1.0             build + notarize + DMG + appcast.xml into dist/ (nothing is published)
#   scripts/release.sh 0.1.0 --publish   …then tag v0.1.0, create the GitHub Release with the DMG and
#                                         appcast.xml, and open a PR in the Homebrew tap with the new version
#   An optional docs/release-notes/<version>.md is put above the generated release notes.
#
# Needs (one-time, see README → Releasing):
#   - "Developer ID Application" identity in the login keychain
#   - notarytool keychain profile, named in a git-ignored .release.env: NOTARY_PROFILE=<profile>
#   - gh CLI logged in
#   - Sparkle EdDSA private key in the git-ignored file .sparkle-ed-key (R55); its public key is
#     SUPublicEDKey in resources/Info.plist. The original also sits in the login keychain (account "mynah"):
#     .build/artifacts/sparkle/Sparkle/bin/generate_keys --account mynah -x .sparkle-ed-key  (re-export)
#     A file, not the keychain, so signing needs no keychain "Allow" click. Never commit or print it.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/release.sh <version> [--publish]}"
PUBLISH="${2:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must look like 1.2.3" >&2; exit 1; }

SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')}"
[[ -n "$SIGN_ID" ]] || { echo "no 'Developer ID Application' identity in the keychain" >&2; exit 1; }
[[ -f .release.env ]] && source .release.env   # local, git-ignored: NOTARY_PROFILE=…
NOTARY_PROFILE="${NOTARY_PROFILE:?set NOTARY_PROFILE in .release.env}"
REPO="${REPO:-Artem-Babich/mynah}"
TAP_REPO="${TAP_REPO:-Artem-Babich/homebrew-tap}"
DIST=dist
APP=build/Mynah.app
DMG="$DIST/Mynah-$VERSION.dmg"
APPCAST="$DIST/appcast.xml"
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
SPARKLE_KEY="${SPARKLE_KEY:-.sparkle-ed-key}"
NOTES_FILE="docs/release-notes/$VERSION.md"

if [[ "$PUBLISH" == "--publish" ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "working tree is not clean" >&2; exit 1; }
  [[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || { echo "publish from main" >&2; exit 1; }
  git fetch -q origin
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "main differs from origin/main" >&2; exit 1; }
  ! git rev-parse -q --verify "refs/tags/v$VERSION" >/dev/null || { echo "tag v$VERSION already exists" >&2; exit 1; }
elif [[ -n "$PUBLISH" ]]; then
  echo "unknown option: $PUBLISH" >&2; exit 1
fi

# notarytool exits 0 even when Apple rejects the upload, so check the final status explicitly.
notarize() {
  local out
  # Usually minutes; a new team's first submissions can take an hour or more.
  out=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --timeout "${NOTARY_TIMEOUT:-2h}" 2>&1) || true
  echo "$out" | grep -E "id:|status:" | tail -3 || true  # no match (e.g. missing profile) must reach the error below
  if ! echo "$out" | grep -q "status: Accepted"; then
    local id; id=$(echo "$out" | awk '/^ *id:/{print $2; exit}')
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    [[ -z "$id" ]] && echo "$out" | tail -3 >&2  # never submitted: show notarytool's own error
    echo "notarization failed for $1" >&2
    exit 1
  fi
}

[[ -f "$SPARKLE_KEY" ]] || { echo "no Sparkle private key file $SPARKLE_KEY (see header)" >&2; exit 1; }
swift package ${SWIFTPM_FLAGS:---disable-sandbox} resolve >/dev/null  # downloads Sparkle's tools

echo "▶ tests"
scripts/build-tinyasr.sh >/dev/null  # swift test links the tinyasr library
scripts/build-llama.sh >/dev/null    # … and the llama.cpp library (text polish)
swift test ${SWIFTPM_FLAGS:---disable-sandbox} 2>&1 | grep -E "Test run|error:" | tail -3

echo "▶ build $VERSION, signed with: $SIGN_ID"
VERSION="$VERSION" SIGN_ID="$SIGN_ID" scripts/build-app.sh | tail -1
rm -rf "$DIST" && mkdir -p "$DIST"

echo "▶ notarize the app (so it opens offline after being copied out of the DMG)"
ditto -c -k --keepParent "$APP" "$DIST/Mynah.zip"
notarize "$DIST/Mynah.zip"
xcrun stapler staple -q "$APP"
rm "$DIST/Mynah.zip"

echo "▶ DMG"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "Mynah $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
notarize "$DMG"
xcrun stapler staple -q "$DMG"

echo "▶ Gatekeeper check"
spctl --assess --type execute -vv "$APP" 2>&1 | head -2
spctl --assess --type open --context context:primary-signature -vv "$DMG" 2>&1 | head -2
SHA256=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
echo "✔ $DMG  sha256=$SHA256"

echo "▶ Sparkle signature + appcast"
ED_SIGNATURE=$("$SPARKLE_BIN/sign_update" --ed-key-file "$SPARKLE_KEY" -p "$DMG")
# Checked against the key built into the app: a wrong private key would ship an update nobody accepts.
swift scripts/check-ed-signature.swift "$(plutil -extract SUPublicEDKey raw resources/Info.plist)" "$DMG" "$ED_SIGNATURE"
sed -e "s/__VERSION__/$VERSION/g" -e "s|__ED_SIGNATURE__|$ED_SIGNATURE|" -e "s/__LENGTH__/$(stat -f%z "$DMG")/" \
  -e "s/__PUB_DATE__/$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')/" \
  resources/appcast.xml.template > "$APPCAST"
xmllint --noout "$APPCAST"
echo "✔ $APPCAST"

[[ "$PUBLISH" == "--publish" ]] || { echo "dry run: nothing published (add --publish)"; exit 0; }

echo "▶ GitHub Release v$VERSION"
git tag -a "v$VERSION" -m "Mynah $VERSION"
git push origin "v$VERSION"
NOTES=""; [[ -f "$NOTES_FILE" ]] && NOTES=$(cat "$NOTES_FILE")
# The appcast rides on the release: installed copies read releases/latest/download/appcast.xml (R55).
gh release create "v$VERSION" "$DMG" "$APPCAST" --repo "$REPO" --title "Mynah $VERSION" \
  --generate-notes --notes "$NOTES"

echo "▶ Homebrew tap PR"
TAP=$(mktemp -d)
gh repo clone "$TAP_REPO" "$TAP" -- -q
mkdir -p "$TAP/Casks"
sed -e "s/__VERSION__/$VERSION/" -e "s/__SHA256__/$SHA256/" resources/mynah.rb.template > "$TAP/Casks/mynah.rb"
git -C "$TAP" switch -q -c "mynah-$VERSION"
git -C "$TAP" add Casks/mynah.rb
# Renamed casks (old → new): drop the old file, let `brew` redirect via cask_renames.json.
if [[ -f resources/cask_renames.json ]]; then
  cp resources/cask_renames.json "$TAP/cask_renames.json"
  for old in $(python3 -c 'import json; print(" ".join(json.load(open("resources/cask_renames.json"))))'); do
    git -C "$TAP" rm -q --ignore-unmatch "Casks/$old.rb"
  done
  git -C "$TAP" add cask_renames.json
fi
git -C "$TAP" commit -q -m "mynah $VERSION"
git -C "$TAP" push -q origin "mynah-$VERSION"
gh pr create --repo "$TAP_REPO" --head "mynah-$VERSION" --title "mynah $VERSION" \
  --body "Release: https://github.com/$REPO/releases/tag/v$VERSION"
rm -rf "$TAP"
echo "✔ released v$VERSION — merge the tap PR to make 'brew install --cask' pick it up"
