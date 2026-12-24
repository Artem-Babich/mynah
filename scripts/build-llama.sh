#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build llama.cpp (MIT) for text polish (R58) as one dynamic library for Apple Silicon:
#   .build/llama/libllama.dylib  (arm64, Metal shaders embedded, exports only llama_*), linked by MynahEngine,
#                                copied into Mynah.app/Contents/Frameworks by build-app.sh
#   .build/llama/include/        llama.h + ggml headers (src/CLlama/module.modulemap)
#   .build/llama/LICENSE         MIT notice, copied into the app by build-app.sh
# A dylib, not a static library: its C++ unwinding would be a 4th personality routine in the app binary
# (next to two Rust ones and Objective-C), more than the linker's compact unwind can encode.
# Apple Silicon only: on Intel the polish switch is greyed out (PolishSupport), the x86_64 slice has no llama.
# The source is a pinned GitHub tarball checked against its SHA-256 (not vendored: ~40 MB, MIT needs no source copy).
set -euo pipefail
cd "$(dirname "$0")/.."
COMMIT=d05926e610eaa78888e7ef07e34e8c2d3faa8a6c  # llama.cpp tag v1.2.0
SHA256=b84aaf0b60519845d5a929d1fbb4bbd567d4a1fb0a43996a7400a86c025e0947
OUT=.build/llama
SRC=.build/llama-src/llama.cpp-$COMMIT
STAMP="$OUT/.commit"
if [[ -f "$OUT/libllama.dylib" && "$(cat "$STAMP" 2>/dev/null)" == "$COMMIT" ]]; then
  echo "llama.cpp $COMMIT already built ($OUT/libllama.dylib)"; exit 0
fi

if [[ ! -d "$SRC" ]]; then
  mkdir -p .build/llama-src
  TAR=.build/llama-src/$COMMIT.tar.gz
  curl -fsSL -o "$TAR" "https://github.com/ggml-org/llama.cpp/archive/$COMMIT.tar.gz"
  echo "$SHA256  $TAR" | shasum -a 256 -c - >/dev/null || { echo "llama.cpp tarball checksum mismatch" >&2; rm -f "$TAR"; exit 1; }
  tar xzf "$TAR" -C .build/llama-src
  rm -f "$TAR"
fi

BUILD=.build/llama-cmake
# GGML_NATIVE=OFF: no -mcpu=native, so the library runs on every Apple Silicon Mac, not only the build machine's.
cmake -S "$SRC" -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF \
  -DLLAMA_BUILD_COMMON=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_APP=OFF -DLLAMA_OPENSSL=OFF >/dev/null
cmake --build "$BUILD" --target llama >/dev/null

rm -rf "$OUT"
mkdir -p "$OUT/include"
libs=$(find "$BUILD" -name 'lib*.a' | sort)
printf '_llama_*\n' > "$BUILD/exported-symbols"
# shellcheck disable=SC2086
clang++ -dynamiclib -arch arm64 -mmacosx-version-min=14.0 -o "$OUT/libllama.dylib" \
  -install_name @rpath/libllama.dylib -Wl,-all_load $libs -Wl,-exported_symbols_list,"$BUILD/exported-symbols" \
  -framework Accelerate -framework Foundation -framework Metal -framework MetalKit
cp "$SRC"/include/llama.h "$SRC"/ggml/include/*.h "$OUT/include/"
cp "$SRC/LICENSE" "$OUT/LICENSE"
echo "$COMMIT" > "$STAMP"
rm -rf "$BUILD"
echo "built $OUT/libllama.dylib ($(lipo -archs "$OUT/libllama.dylib"))"
