#!/bin/sh
# Builds a signed, notarised MacVic release in build/releases/VERSION:
#   MacVic-VERSION.dmg   (stapled; drag MacVic to Applications)
#   MacVic-VERSION.zip   (the stapled app, for Sparkle)
#   appcast.xml              (the update feed, including earlier releases)
#   notes.md                 (this release's section of WHATSNEW.md)
#
#   scripts/release.sh VERSION
#   scripts/release.sh VERSION --publish    …then tag and make a GitHub release
#   NOTARISE=0 scripts/release.sh VERSION   no credentials: a universal build and disk
#                                           image, signed with SIGN_IDENTITY (default ad hoc)
#
# Needs APPLE_ID, APPLE_APP_SPECIFIC_PASSWORD, APPLE_TEAM_ID and CSC_NAME (the
# Developer ID Application identity), in the environment or an env file: the one
# MACVIC_ENV_FILE names, .env.local, or the .env.local in the folder above.
# REPO (the GitHub repository, as owner/name) is where origin is, unless it's set.
#
# The Sparkle signing key lives in the login keychain under the account
# "macvic"; create it once with:
#   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account macvic
# Keep a backup: without it, installed copies can't verify updates.
set -e
cd "$(dirname "$0")/.."

VERSION=$1
[ -n "$VERSION" ] || { echo "usage: scripts/release.sh VERSION [--publish]" >&2; exit 2; }
PUBLISH=
[ "$2" = "--publish" ] && PUBLISH=1

ENV_FILE=${MACVIC_ENV_FILE:-.env.local}
[ -f "$ENV_FILE" ] || ENV_FILE=../.env.local
if [ -f "$ENV_FILE" ]; then
    set -a
    case "$ENV_FILE" in /*) . "$ENV_FILE" ;; *) . "./$ENV_FILE" ;; esac
    set +a
fi
[ -n "$REPO" ] || REPO=$(git remote get-url origin 2>/dev/null | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#; s#\.git$##')
if [ "$NOTARISE" = "0" ]; then
    [ -z "$PUBLISH" ] || { echo "release: only notarised builds are published" >&2; exit 2; }
    IDENTITY=${SIGN_IDENTITY:--}
else
    for name in APPLE_ID APPLE_APP_SPECIFIC_PASSWORD APPLE_TEAM_ID CSC_NAME REPO; do
        eval "value=\$$name"
        [ -n "$value" ] || { echo "release: $name isn't set" >&2; exit 1; }
    done
    case "$CSC_NAME" in
        "Developer ID Application:"*) IDENTITY=$CSC_NAME ;;
        *) IDENTITY="Developer ID Application: $CSC_NAME" ;;
    esac
fi

# This release's notes: its section of WHATSNEW.md, without the heading.
NOTES=$(awk -v v="$VERSION" '
    /^<!--/ { comment = 1 } comment { if (/-->/) comment = 0; next }
    /^## / { on = ($2 == v); next }
    on' WHATSNEW.md | sed -e '/./,$!d')
[ -n "$NOTES" ] || { echo "release: WHATSNEW.md has no \"## $VERSION\" section" >&2; exit 1; }

SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
[ -x "$SPARKLE_BIN/generate_keys" ] || swift package resolve
# Unnotarised builds have no key or feed, so they don't check for updates.
if [ "$NOTARISE" != "0" ]; then
    SPARKLE_PUBLIC_KEY=$("$SPARKLE_BIN/generate_keys" --account macvic -p) || {
        echo "release: no Sparkle key; run $SPARKLE_BIN/generate_keys --account macvic" >&2
        exit 1
    }
    SPARKLE_FEED_URL="https://github.com/$REPO/releases/latest/download/appcast.xml"
fi
if [ -n "$PUBLISH" ] && [ -n "$(git status --porcelain)" ]; then
    echo "release: commit your changes before publishing" >&2
    exit 1
fi

OUT=build/releases/$VERSION
rm -rf "$OUT"
mkdir -p "$OUT/sparkle"
printf '%s\n' "$NOTES" > "$OUT/notes.md"

BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
export UNIVERSAL=1 SIGN_IDENTITY="$IDENTITY" VERSION BUILD_NUMBER SPARKLE_PUBLIC_KEY SPARKLE_FEED_URL
scripts/licences.sh
scripts/build-app.sh
APP=build/MacVic.app

notarise() {
    xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD" --team-id "$APPLE_TEAM_ID" --wait
}
if [ "$NOTARISE" != "0" ]; then
    ditto -c -k --keepParent "$APP" "$OUT/notarise.zip"
    notarise "$OUT/notarise.zip"
    rm "$OUT/notarise.zip"
    xcrun stapler staple "$APP"
fi
ZIP="$OUT/MacVic-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

STAGING="$OUT/dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/MacVic.app"
ln -s /Applications "$STAGING/Applications"
DMG="$OUT/MacVic-$VERSION.dmg"
hdiutil create -quiet -volname "MacVic $VERSION" -srcfolder "$STAGING" -format UDZO "$DMG"
rm -rf "$STAGING"
if [ "$NOTARISE" = "0" ]; then
    echo "Built $OUT (not notarised: Gatekeeper will ask before it first opens)"
    exit 0
fi
codesign --sign "$IDENTITY" --timestamp "$DMG"
notarise "$DMG"
xcrun stapler staple "$DMG"

# Start from the published feed, so earlier releases stay listed.
gh release download --repo "$REPO" --pattern appcast.xml --dir "$OUT/sparkle" 2>/dev/null || true
cp "$ZIP" "$OUT/sparkle/"
cp "$OUT/notes.md" "$OUT/sparkle/MacVic-$VERSION.md"
"$SPARKLE_BIN/generate_appcast" --account macvic --embed-release-notes \
    --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/" "$OUT/sparkle"
cp "$OUT/sparkle/appcast.xml" "$OUT/appcast.xml"
spctl --assess --type open --context context:primary-signature -v "$DMG"
spctl --assess --type execute -v "$APP"
echo "Built $OUT"

if [ -n "$PUBLISH" ]; then
    git tag "v$VERSION"
    git push origin "v$VERSION"
    gh release create "v$VERSION" --repo "$REPO" --title "MacVic $VERSION" --notes-file "$OUT/notes.md" "$DMG" "$ZIP" "$OUT/appcast.xml"
    echo "Published https://github.com/$REPO/releases/tag/v$VERSION"
fi
