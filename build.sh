#!/usr/bin/env bash
# Build the GhostLock x86_64 port for Android (clone instance, API 28).
# Compile-only produces ./out/<name>; pushing/running on the instance is a
# separate, explicit step (see NOTES.md "going live").
set -euo pipefail
cd "$(dirname "$0")"

NDK="${ANDROID_NDK_HOME:-/c/Users/Keira/Desktop/android-ndk-r27d}"
CC="$NDK/toolchains/llvm/prebuilt/windows-x86_64/bin/x86_64-linux-android28-clang.cmd"
[ -x "$CC" ] || CC="$NDK/toolchains/llvm/prebuilt/windows-x86_64/bin/x86_64-linux-android28-clang"

mkdir -p out
TARGET="${1:-trigger}"

CFLAGS="-O2 -Wall -Wextra -pthread -fPIE -pie -Isrc"

echo "CC=$CC"
"$CC" $CFLAGS -o "out/$TARGET" "src/$TARGET.c"
echo "built: out/$TARGET"
file "out/$TARGET" 2>/dev/null || true
