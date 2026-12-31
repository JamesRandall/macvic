#!/bin/sh
# Builds MacVic for Linux and installs it: for you alone in ~/.local (the
# default), or with --prefix somewhere else. Uninstalls with --uninstall.
#
#   scripts/install-linux.sh                    # ~/.local
#   scripts/install-linux.sh --uninstall
#   scripts/install-linux.sh --stage DIR        # builds it into DIR only, and then, for everyone:
#   sudo DIR/install.sh --prefix /usr/local     # (so that root needs no Swift or Rust)
#
# It builds optimised, with Swift's own libraries linked in (so it runs
# without Swift), lays the files out in .build/linux/stage as a release's
# .tar.xz has them, then installs them with Resources/Linux/install.sh
# (which says where they go).
set -e
CALLER=$(pwd)
cd "$(dirname "$0")/.."

PREFIX=
STAGE=
UNINSTALL=
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --prefix=*) PREFIX="${1#*=}"; shift ;;
        --uninstall) UNINSTALL=1; shift ;;
        --stage) STAGE="$2"; shift 2 ;;
        --stage=*) STAGE="${1#*=}"; shift ;;
        *) echo "usage: $0 [--prefix DIR] [--uninstall] [--stage DIR]" >&2; exit 2 ;;
    esac
done

# Runs the installer, with the prefix if one was given.
installer() {
    if [ -n "$PREFIX" ]; then "$@" --prefix "$PREFIX"; else "$@"; fi
}

if [ -n "$UNINSTALL" ]; then
    installer Resources/Linux/install.sh --uninstall
    exit
fi

INSTALL=
if [ -z "$STAGE" ]; then
    STAGE=.build/linux/stage
    INSTALL=1
else
    case "$STAGE" in /*) ;; *) STAGE="$CALLER/$STAGE" ;; esac
    # (It's emptied first: only if it's empty already, or an earlier stage.)
    if [ -d "$STAGE" ] && [ ! -f "$STAGE/install.sh" ] && [ -n "$(ls -A "$STAGE")" ]; then
        echo "install-linux: $STAGE isn't empty" >&2
        exit 1
    fi
fi

# (The newest in the release notes, if it isn't said.)
VERSION="${VERSION:-$(grep -m1 '^## [0-9]' WHATSNEW.md | cut -d' ' -f2)}"

scripts/build-core.sh
for product in MacVic macvic-mcp; do
    swift build -c release --static-swift-stdlib --product "$product"
done
BIN=$(swift build -c release --static-swift-stdlib --show-bin-path)

LIB="$STAGE/lib/macvic"
rm -rf "$STAGE"
mkdir -p "$LIB/share/Licences"
cp Resources/Linux/install.sh "$STAGE/"
cp "$BIN/MacVic" "$BIN/macvic-mcp" build/bin/macvic-cli "$LIB/"
# (Without their symbols and debugging information, a third of their size.)
strip "$LIB/MacVic" "$LIB/macvic-mcp" "$LIB/macvic-cli"

cp -R resources/roms resources/programs "$LIB/share/"
cp WHATSNEW.md "$LIB/share/"
cp -R Licences/. "$LIB/share/Licences/"
cp LICENSE "$LIB/share/Licences/MacVic.txt"
echo "$VERSION" > "$LIB/share/version"

# The desktop's files (the launcher's @EXEC@ is filled in as it's installed).
APP=com.accidentalfish.MacVic
mkdir -p "$STAGE/share/applications" "$STAGE/share/metainfo" "$STAGE/share/mime/packages"
cp "Resources/Linux/$APP.desktop" "$STAGE/share/applications/"
cp "Resources/Linux/$APP.metainfo.xml" "$STAGE/share/metainfo/"
cp "Resources/Linux/$APP.xml" "$STAGE/share/mime/packages/"
cp -R Resources/Linux/icons "$STAGE/share/"

if [ -n "$INSTALL" ]; then
    installer "$STAGE/install.sh"
else
    echo "Built MacVic $VERSION in $STAGE"
fi
