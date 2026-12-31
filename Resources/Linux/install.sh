#!/bin/sh
# Installs MacVic for Linux from the folder this script is in (a release's
# .tar.xz, unpacked, or what scripts/install-linux.sh has built): for you
# alone in ~/.local (the default), or with --prefix for everyone (sudo,
# /usr/local). Uninstalls with --uninstall (and the same --prefix).
#
#   ./install.sh                         # ~/.local
#   sudo ./install.sh --prefix /usr/local
#   ./install.sh --uninstall
#
# It lays out:
#   PREFIX/lib/macvic/           MacVic, macvic-mcp, macvic-cli, and share/
#                                (its ROMs, programs, release notes and licences)
#   PREFIX/bin/                  macvic, macvic-mcp, macvic-cli (links)
#   PREFIX/share/applications, icons, mime, metainfo: the desktop's files
#
# --destdir DIR puts them in DIR as though it were / (a package's files: the
# .deb, by scripts/package-linux.sh), leaving the desktop's caches to the
# package manager.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)

PREFIX="$HOME/.local"
DESTDIR=
UNINSTALL=
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) PREFIX="$2"; shift 2 ;;
        --prefix=*) PREFIX="${1#*=}"; shift ;;
        --destdir) DESTDIR="$2"; shift 2 ;;
        --destdir=*) DESTDIR="${1#*=}"; shift ;;
        --uninstall) UNINSTALL=1; shift ;;
        *) echo "usage: $0 [--prefix DIR] [--uninstall]" >&2; exit 2 ;;
    esac
done
case "$PREFIX" in
    /*) ;;
    *) echo "install: the prefix must be a full path (not $PREFIX)" >&2; exit 2 ;;
esac

APP=com.accidentalfish.MacVic
LIB="$PREFIX/lib/macvic"
SHARE="$PREFIX/share"
SIZES="512x512 256x256 128x128 64x64 48x48"

update_caches() {
    [ -z "$DESTDIR" ] || return 0
    command -v update-desktop-database > /dev/null && update-desktop-database -q "$SHARE/applications" || true
    command -v update-mime-database > /dev/null && update-mime-database "$SHARE/mime" > /dev/null || true
    command -v gtk4-update-icon-cache > /dev/null && gtk4-update-icon-cache -q -t -f "$SHARE/icons/hicolor" || true
}

if [ -n "$UNINSTALL" ]; then
    rm -rf "$LIB"
    rm -f "$PREFIX/bin/macvic" "$PREFIX/bin/macvic-mcp" "$PREFIX/bin/macvic-cli"
    rm -f "$SHARE/applications/$APP.desktop" "$SHARE/metainfo/$APP.metainfo.xml" "$SHARE/mime/packages/$APP.xml"
    for s in $SIZES; do rm -f "$SHARE/icons/hicolor/$s/apps/$APP.png"; done
    rm -f "$SHARE/icons/hicolor/symbolic/apps/$APP-symbolic.svg"
    update_caches
    echo "Uninstalled MacVic from $PREFIX (your games, saves and settings in ~/.local/share/MacVic are kept)"
    exit 0
fi

[ -x "$HERE/lib/macvic/MacVic" ] || { echo "install: MacVic isn't beside this script (in $HERE/lib/macvic)" >&2; exit 1; }

rm -rf "$DESTDIR$LIB"
mkdir -p "$DESTDIR$PREFIX/lib" "$DESTDIR$PREFIX/bin"
cp -R "$HERE/lib/macvic" "$DESTDIR$PREFIX/lib/"
ln -sf "$LIB/MacVic" "$DESTDIR$PREFIX/bin/macvic"
ln -sf "$LIB/macvic-mcp" "$DESTDIR$PREFIX/bin/macvic-mcp"
ln -sf "$LIB/macvic-cli" "$DESTDIR$PREFIX/bin/macvic-cli"

# The desktop's files: the launcher, icons, file types, app store details.
mkdir -p "$DESTDIR$SHARE/applications" "$DESTDIR$SHARE/metainfo" "$DESTDIR$SHARE/mime/packages" "$DESTDIR$SHARE/icons"
sed "s|@EXEC@|$LIB/MacVic|g" "$HERE/share/applications/$APP.desktop" > "$DESTDIR$SHARE/applications/$APP.desktop"
cp "$HERE/share/metainfo/$APP.metainfo.xml" "$DESTDIR$SHARE/metainfo/"
cp "$HERE/share/mime/packages/$APP.xml" "$DESTDIR$SHARE/mime/packages/"
cp -R "$HERE/share/icons/hicolor" "$DESTDIR$SHARE/icons/"
update_caches

echo "Installed MacVic $(cat "$HERE/lib/macvic/share/version") in $DESTDIR$PREFIX: run macvic, or find MacVic in your applications"
