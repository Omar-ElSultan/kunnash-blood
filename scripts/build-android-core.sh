#!/usr/bin/env bash
set -euo pipefail

export PATH="$HOME/.blood/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CORE_DIR="$ROOT/blood_core"
DIST_DIR="$CORE_DIR/dist"
JNILIBS_ARM64="$ROOT/android_app/android/app/src/main/jniLibs/arm64-v8a"

NDK_WIN="${ANDROID_NDK_WIN:-}"
if [ -z "$NDK_WIN" ] || [ ! -d "$NDK_WIN/sysroot" ]; then
  echo "error: Set ANDROID_NDK_WIN to your Android NDK LLVM prebuilt directory (must contain sysroot/)" >&2
  echo "example: ANDROID_NDK_WIN=/mnt/c/Users/<user>/AppData/Local/Android/Sdk/ndk/<ver>/toolchains/llvm/prebuilt/windows-x86_64" >&2
  exit 1
fi
CLANG_RES="$(ls -d "$NDK_WIN/lib/clang/"* | head -n 1)"

SHIM="$(mktemp -d)"
trap 'rm -rf "$SHIM"' EXIT
BIN="$SHIM/toolchains/llvm/prebuilt/linux-x86_64/bin"
mkdir -p "$BIN"

cat > "$BIN/clang" <<EOF
#!/bin/sh
case "\$1" in
  --version|-v) exec /usr/bin/clang "\$@" ;;
esac
exec /usr/bin/clang --sysroot="$NDK_WIN/sysroot" -resource-dir="$CLANG_RES" -rtlib=compiler-rt -unwindlib=libunwind -fuse-ld=lld "\$@"
EOF
chmod +x "$BIN/clang"
ln -s /usr/bin/ld.lld "$BIN/ld.lld"
ln -s "$NDK_WIN/sysroot" "$SHIM/toolchains/llvm/prebuilt/linux-x86_64/sysroot"

mkdir -p "$DIST_DIR/arm64-v8a" "$JNILIBS_ARM64"

cd "$CORE_DIR"

echo "=== Building arm64-v8a (android-arm64) ==="
ANDROID_NDK_HOME="$SHIM" BLOOD_CC="$BIN/clang" \
  blood build --release --target aarch64-linux-android \
  --emit cdylib --emit-header "$DIST_DIR/kunnash_core.h" \
  -o "$DIST_DIR/arm64-v8a/libkunnash_core.so"

cp -f "$DIST_DIR/arm64-v8a/libkunnash_core.so" "$JNILIBS_ARM64/libkunnash_core.so"

echo "=== Verifying ELF output ==="
file "$DIST_DIR/arm64-v8a/libkunnash_core.so"
ls -lh "$DIST_DIR/arm64-v8a/libkunnash_core.so" "$JNILIBS_ARM64/libkunnash_core.so" "$DIST_DIR/kunnash_core.h"
