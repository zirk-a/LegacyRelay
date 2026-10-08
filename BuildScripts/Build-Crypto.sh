#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
OUTPUT="$ROOT/BuildSupport/Crypto/libsodium.a"
if [ -s "$OUTPUT" ]; then
  /usr/bin/lipo -info "$OUTPUT" | /usr/bin/grep -q arm64 || { echo 'Incompatible crypto library architecture' >&2; exit 2; }
  exit 0
fi
. "$ROOT/BuildScripts/Select-Xcode.sh"
for tool in curl xcrun make tar shasum; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing: $tool" >&2; exit 2; }
done
TMP="$(mktemp -d "${TMPDIR:-/tmp/}legacyrelay-crypto.XXXXXXXX")"
trap 'rm -rf "$TMP"' EXIT
SRC="$TMP/libsodium.tar.gz"
curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 12 --max-time 120 --retry 1 \
  'https://download.libsodium.org/libsodium/releases/libsodium-1.0.20.tar.gz' -o "$SRC"
ACTUAL="$(shasum -a 256 "$SRC" | awk '{print $1}')"
[ "$ACTUAL" = 'ebb65ef6ca439333c2bb41a0c1990587288da07f6c7fd07cb3a18cc18d30ce19' ] || {
  echo 'libsodium source hash mismatch' >&2;exit 2;
}
tar -xzf "$SRC" -C "$TMP"
mkdir -p "$TMP/build"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CLANG="$(xcrun --find clang)"
(
  cd "$TMP/build"
  env CC="$CLANG" CFLAGS="-target arm64-apple-ios13.0 -isysroot $SDK -O2" \
    LDFLAGS="-target arm64-apple-ios13.0 -isysroot $SDK" \
    ../libsodium-1.0.20/configure --build=arm-apple-darwin --host=aarch64-apple-darwin \
    --disable-shared --enable-static --disable-dependency-tracking
  make -j2
)
LIB="$TMP/build/src/libsodium/.libs/libsodium.a"
[ -s "$LIB" ] || { echo 'libsodium archive missing' >&2; exit 2; }
/usr/bin/lipo -info "$LIB" | /usr/bin/grep -q arm64 || { echo 'libsodium architecture mismatch' >&2;exit 2; }
mkdir -p "$(dirname "$OUTPUT")"
cp "$LIB" "$OUTPUT.part"
mv "$OUTPUT.part" "$OUTPUT"
echo "CRYPTO_LIBRARY=$OUTPUT"
