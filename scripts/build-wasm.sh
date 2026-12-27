#!/bin/sh
# Builds the emulator core for browsers: build/wasm/vic.wasm, which
# retroplayground.org's player runs. It's the C interface in ffi/include as it
# is, on WASI, so files (ROMs, discs) come from whatever the page puts in
# front of it.
#
#   scripts/build-wasm.sh       needs: rustup target add wasm32-wasip1
set -e
cd "$(dirname "$0")/.."

rustup target list --installed | grep -qx wasm32-wasip1 || { echo "build-wasm: run rustup target add wasm32-wasip1 first" >&2; exit 1; }
export CARGO_PROFILE_RELEASE_DEBUG=0 CARGO_PROFILE_RELEASE_STRIP=symbols
export RUSTFLAGS="-C target-feature=+simd128,+bulk-memory -C link-arg=--export=malloc -C link-arg=--export=free"
cargo rustc -p vic-ffi --lib --release --target wasm32-wasip1 --crate-type cdylib
mkdir -p build/wasm
cp target/wasm32-wasip1/release/vic.wasm build/wasm/
ls -l build/wasm/vic.wasm
