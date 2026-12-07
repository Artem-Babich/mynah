#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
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
# FluidAudio links its own Rust library, so two Rust runtimes meet in one binary and clash on
# unmangled symbols (rust_eh_personality). Merge tinyasr into one object that exports only tinyasr_*.
printf '_tinyasr_*\n' > "$OUT/exported-symbols"
libs=()
for triple in aarch64-apple-darwin x86_64-apple-darwin; do
  arch=${triple%%-*}; [[ $arch == aarch64 ]] && arch=arm64
  cargo build --quiet --release --features c-api --manifest-path vendor/tinyasr/Cargo.toml \
    --target "$triple" --target-dir "$TARGET_DIR"
  ld -r -S -arch "$arch" -platform_version macos "$MACOSX_DEPLOYMENT_TARGET" "$MACOSX_DEPLOYMENT_TARGET" \
    -all_load "$TARGET_DIR/$triple/release/libtinyasr.a" \
    -exported_symbols_list "$OUT/exported-symbols" -o "$TARGET_DIR/tinyasr-$arch.o"
  libtool -static -o "$TARGET_DIR/libtinyasr-$arch.a" "$TARGET_DIR/tinyasr-$arch.o"
  libs+=("$TARGET_DIR/libtinyasr-$arch.a")
done
lipo -create "${libs[@]}" -output "$OUT/libtinyasr.a"
# Keep only the result: intermediate cargo artifacts are large and rebuilt in seconds.
rm -rf "$TARGET_DIR"
echo "built $OUT/libtinyasr.a ($(lipo -archs "$OUT/libtinyasr.a"))"
