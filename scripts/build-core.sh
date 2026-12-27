#!/bin/sh
# Builds the Rust core as build/lib/libvic.a (and macvic-cli).
#   scripts/build-core.sh              this Mac's architecture
#   PROFILE=quick scripts/build-core.sh  the same, in seconds, and a little slower to run
#   UNIVERSAL=1 scripts/build-core.sh  Apple silicon and Intel
set -e
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
mkdir -p build/lib build/bin
if [ -n "$UNIVERSAL" ]; then
    for t in aarch64-apple-darwin x86_64-apple-darwin; do cargo build --release --target $t -p vic-ffi -p macvic-cli; done
    lipo -create target/aarch64-apple-darwin/release/libvic.a target/x86_64-apple-darwin/release/libvic.a -output build/lib/libvic.new
    lipo -create target/aarch64-apple-darwin/release/macvic-cli target/x86_64-apple-darwin/release/macvic-cli -output build/bin/macvic-cli
else
    PROFILE=${PROFILE:-release}
    cargo build --profile "$PROFILE" -p vic-ffi -p macvic-cli
    cp "target/$PROFILE/libvic.a" build/lib/libvic.new
    cp "target/$PROFILE/macvic-cli" build/bin/
fi
# SwiftPM doesn't notice when a library it links changes, so make it link again.
if cmp -s build/lib/libvic.new build/lib/libvic.a; then
    rm build/lib/libvic.new
else
    mv build/lib/libvic.new build/lib/libvic.a
    rm -f .build/out/Products/*/MacVic .build/out/Products/*/macvic-mcp
    rm -rf .build/out/Products/*/*.xctest
fi
