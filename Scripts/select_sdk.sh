#!/usr/bin/env bash
set -euo pipefail

# Prints the path to a macOS SDK compatible with the active swiftc toolchain.
test_sdk() {
    local sdk="$1"
    [[ -d "$sdk" ]] || return 1
    echo 'import Foundation' | swiftc -typecheck -sdk "$sdk" - >/dev/null 2>&1
}

DEFAULT_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
if [[ -n "$DEFAULT_SDK" ]] && test_sdk "$DEFAULT_SDK"; then
    echo "$DEFAULT_SDK"
    exit 0
fi

SDK_ROOT="/Library/Developer/CommandLineTools/SDKs"
if [[ -d "$SDK_ROOT" ]]; then
    # Prefer versioned SDKs (highest compatible first)
    while IFS= read -r candidate; do
        if test_sdk "$candidate"; then
            echo "$candidate"
            exit 0
        fi
    done < <(find "$SDK_ROOT" -maxdepth 1 -type d -name "MacOSX*.sdk" | sort -rV)
fi

echo "Error: Could not find a macOS SDK compatible with $(swiftc --version | head -n1)" >&2
exit 1
