#!/usr/bin/env bash
# Build the vendored tinyasr (Rust, GPL-3.0-or-later) as one universal static library:
#   .build/tinyasr/libtinyasr.a   (arm64 + x86_64), linked by the MynahEngine target.
# Needs a Rust toolchain with both targets: rustup target add aarch64-apple-darwin x86_64-apple-darwin
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.cargo/bin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=14.0  # same floor as Package.swift
OUT=.build/tinyasr
TARGET_DIR=.build/tinyasr-cargo     # one cargo target dir for both architectures
mkdir -p "$OUT"
libs=()
for triple in aarch64-apple-darwin x86_64-apple-darwin; do
  cargo build --quiet --release --features c-api --manifest-path vendor/tinyasr/Cargo.toml \
    --target "$triple" --target-dir "$TARGET_DIR"
  libs+=("$TARGET_DIR/$triple/release/libtinyasr.a")
done
lipo -create "${libs[@]}" -output "$OUT/libtinyasr.a"
# Keep only the result: intermediate cargo artifacts are large and rebuilt in seconds.
rm -rf "$TARGET_DIR"
echo "built $OUT/libtinyasr.a ($(lipo -archs "$OUT/libtinyasr.a"))"
