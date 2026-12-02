#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_BUILD="$ROOT_DIR/.build-native/tests"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"
SDK="$("$ROOT_DIR/Scripts/select_sdk.sh")"

rm -rf "$TEST_BUILD"
mkdir -p "$TEST_BUILD"

cd "$ROOT_DIR"

swiftc -Onone -whole-module-optimization -swift-version 6 \
    -target "$TARGET" -sdk "$SDK" \
    -module-name GeminiSpeakCore \
    -emit-module -emit-module-path "$TEST_BUILD/GeminiSpeakCore.swiftmodule" \
    -emit-library -static -o "$TEST_BUILD/libGeminiSpeakCore.a" \
    -parse-as-library \
    Sources/GeminiSpeakCore/Models/*.swift \
    Sources/GeminiSpeakCore/Services/*.swift

swiftc -Onone -swift-version 6 -DSTANDALONE_TEST_RUNNER \
    -target "$TARGET" -sdk "$SDK" \
    -I "$TEST_BUILD" -L "$TEST_BUILD" -lGeminiSpeakCore \
    -parse-as-library \
    -framework AppKit \
    -framework AVFoundation \
    -framework Carbon \
    -framework ApplicationServices \
    -framework ServiceManagement \
    Tests/GeminiSpeakTests/GeminiSpeakTests.swift \
    -o "$TEST_BUILD/GeminiSpeakTests"

"$TEST_BUILD/GeminiSpeakTests"
