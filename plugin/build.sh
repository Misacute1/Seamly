#!/bin/bash
# Build Seamly.gnoixplugin: manifest.json + SeamlyPlugin.framework (arm64).
# The plugin links @rpath/GnoixPluginKit.framework, resolved at runtime to
# the host's embedded copy. A minimal stub of that module is compiled here
# for linking only and is not shipped in the package.
set -euo pipefail
cd "$(dirname "$0")/.."

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT="plugin/build"
rm -rf "$OUT"
mkdir -p "$OUT/stub/GnoixPluginKit.framework" "$OUT/pkg/SeamlyPlugin.framework"

echo "== stub GnoixPluginKit (link only) =="
xcrun swiftc \
  -emit-module -emit-library \
  -enable-library-evolution \
  -module-name GnoixPluginKit \
  -target arm64-apple-ios16.0 \
  -sdk "$SDK" \
  -swift-version 5 \
  -emit-module-path "$OUT/stub/GnoixPluginKit.swiftmodule" \
  -Xlinker -install_name -Xlinker @rpath/GnoixPluginKit.framework/GnoixPluginKit \
  -o "$OUT/stub/GnoixPluginKit.framework/GnoixPluginKit" \
  plugin/Stub/GnoixPluginKit.swift

echo "== SeamlyPlugin.framework =="
xcrun swiftc \
  -emit-library \
  -module-name SeamlyPlugin \
  -target arm64-apple-ios26.0 \
  -sdk "$SDK" \
  -swift-version 5 \
  -O \
  -D SEAMLY_PLUGIN \
  -I "$OUT/stub" \
  -F "$OUT/stub" \
  -framework GnoixPluginKit \
  -Xlinker -install_name -Xlinker @rpath/SeamlyPlugin.framework/SeamlyPlugin \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  -Xlinker -rpath -Xlinker @loader_path/Frameworks \
  -o "$OUT/pkg/SeamlyPlugin.framework/SeamlyPlugin" \
  plugin/Sources/SeamlyPlugin.swift \
  Sources/DesignSystem.swift \
  Sources/HistoryStore.swift \
  Sources/HistoryView.swift \
  Sources/HomeView.swift \
  Sources/PhotoPreview.swift \
  Sources/ScreenshotBatchStore.swift \
  Sources/SeamEngine.swift

cp Sources/Assets.xcassets/BrandIcon.imageset/brand-transparent.png "$OUT/pkg/SeamlyPlugin.framework/brand-transparent.png"

cat > "$OUT/pkg/SeamlyPlugin.framework/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>SeamlyPlugin</string>
	<key>CFBundleIdentifier</key>
	<string>com.seamly.yeye.plugin</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>SeamlyPlugin</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>2.1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>26.0</string>
</dict>
</plist>
PLIST

cat > "$OUT/pkg/manifest.json" <<'JSON'
{
  "id": "com.seamly.yeye",
  "name": "Seamly 拼图",
  "version": "2.1.0",
  "apiVersion": 1,
  "entryClass": "SeamlyPluginEntry",
  "binaryPath": "SeamlyPlugin.framework/SeamlyPlugin",
  "author": "Nai",
  "details": "识别连续截图（间隔一分钟内），自动折断不连续内容，合成为一张长图。选取、橡皮擦、历史记录与独立版一致。",
  "updateURL": null
}
JSON

echo "== package =="
(cd "$OUT/pkg" && zip -9 -X -r ../Seamly.gnoixplugin manifest.json SeamlyPlugin.framework)
ls -lh "$OUT/Seamly.gnoixplugin"
unzip -l "$OUT/Seamly.gnoixplugin"

echo "== verify =="
file "$OUT/pkg/SeamlyPlugin.framework/SeamlyPlugin"
otool -L "$OUT/pkg/SeamlyPlugin.framework/SeamlyPlugin"
# Entry class must be visible to the ObjC runtime under its manifest name.
nm -gU "$OUT/pkg/SeamlyPlugin.framework/SeamlyPlugin" | grep -i SeamlyPluginEntry || true
strings "$OUT/pkg/SeamlyPlugin.framework/SeamlyPlugin" | grep -x "SeamlyPluginEntry" | head -1
python3 -c "import json; m=json.load(open('$OUT/pkg/manifest.json')); assert m['apiVersion']==1 and m['entryClass']=='SeamlyPluginEntry'; print('manifest ok', m['id'], m['version'])"
