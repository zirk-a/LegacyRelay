#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
. "$ROOT/BuildScripts/Select-Xcode.sh"
for tool in xcrun python3 codesign zip unzip; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing tool: $tool" >&2; exit 3; }
done
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
SWIFT="$(xcrun --find swiftc)"
LIBTOOL="$(xcrun --find swift-stdlib-tool)"
OUTPUT="$ROOT/BuildProducts"
mkdir -p "$OUTPUT"
TEMP="$(mktemp -d "${TMPDIR:-/tmp/}legacyrelay-webkit.XXXXXXXX")"
trap 'rm -rf "$TEMP"' EXIT
APP="$TEMP/Payload/LegacyRelay.app"
mkdir -p "$APP/Frameworks"
"$(xcrun --find clang)" -target arm64-apple-ios13.0 -isysroot "$SDK" -O2 \
  -c "$ROOT/Security/MGSessionV2.c" -o "$TEMP/MGSessionV2.o"
"$(xcrun --find clang)" -target arm64-apple-ios13.0 -isysroot "$SDK" -O2 -c "$ROOT/Security/MGXSender.c" -o "$TEMP/MGXSender.o"
"$SWIFT" -swift-version 5 -target arm64-apple-ios13.0 -sdk "$SDK" \
  -D LEGACYRELAY_WEBKIT_ONLY -O -module-name LegacyRelay \
  -framework UIKit -framework WebKit -framework Foundation -framework Security -framework AVFoundation \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  "$ROOT/Sources/AppDelegate.swift" \
  "$ROOT/Sources/SceneDelegate.swift" \
  "$ROOT/Sources/LegacyRelay.swift" \
  "$ROOT/Sources/LegacyRelayProtectedSession.swift" \
  "$ROOT/Sources/LegacyRelayMGXTransfer.swift" \
  "$TEMP/MGSessionV2.o" "$TEMP/MGXSender.o" -L "$ROOT/BuildSupport/Crypto" -lsodium \
  "$ROOT/WebKitOnly/LegacyRelayAppSettingsViewController.swift" \
  "$ROOT/Sources/main.swift" \
  -o "$APP/LegacyRelay"
"$LIBTOOL" --copy --scan-executable "$APP/LegacyRelay" \
  --platform iphoneos --destination "$APP/Frameworks" --resource-destination "$APP"
for resource in "$ROOT"/Resources/LegacyRelayIcon* "$ROOT"/Resources/LegacyInstagramCover.PNG "$ROOT"/Resources/LegacySnapchatCover.JPG; do
  [ -f "$resource" ] || continue
  cp "$resource" "$APP/"
done
python3 - "$ROOT/Info.plist" "$APP/Info.plist" <<'PY'
import plistlib,sys
with open(sys.argv[1],'rb') as f: info=plistlib.load(f)
info['CFBundleIdentifier']='com.zirka.legacyrelay'
info['CFBundleName']='LegacyRelay'
info['CFBundleDisplayName']='LegacyRelay'
info.pop('TSRootBinaries',None)
info.pop('UIBackgroundModes',None)  # Only Gecko needs to stay alive.
with open(sys.argv[2],'wb') as f: plistlib.dump(info,f,fmt=plistlib.FMT_XML,sort_keys=False)
PY
/usr/bin/codesign --force --sign - --timestamp=none "$APP"
/usr/bin/codesign --verify --strict "$APP"
PART="$OUTPUT/LegacyRelay-WebKit.ipa.part"
rm -f "$PART"
(cd "$TEMP" && zip -qry "$PART" Payload)
unzip -tq "$PART" >/dev/null
python3 - "$PART" <<'PY'
import plistlib,sys,zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
  names=z.namelist()
  path='Payload/LegacyRelay.app/'
  info=plistlib.loads(z.read(path+'Info.plist'))
  assert info['CFBundleIdentifier']=='com.zirka.legacyrelay'
  assert path+'LegacyRelay' in names
  assert not any('GeckoView' in name or name.endswith('/XUL') or 'Reynard Helper.appex' in name for name in names)
print('WEBKIT_PACKAGE_CHECK=PASS')
PY
mv -f "$PART" "$OUTPUT/LegacyRelay-WebKit.ipa"
echo "BUILT=$OUTPUT/LegacyRelay-WebKit.ipa"
