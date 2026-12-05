#!/bin/sh
# Xcode を使わずに Apus.app を組み立てる。
#   scripts/bundle.sh            # このマシンの CPU 向け
#   scripts/bundle.sh universal  # Apple Silicon と Intel の両方
# 出力: build/Apus.app（アドホック署名。APUS_SIGN_IDENTITY を渡すとその証明書で署名する）
set -eu
cd "$(dirname "$0")/.."
VERSION="${APUS_VERSION:-0.1.0}"
# -Osize: 速さはほぼ変わらず、バイナリが小さくなる。dead_strip で使わないコードを捨てる
FLAGS="-c release -Xswiftc -Osize -Xlinker -dead_strip"
if [ "${1:-}" = "universal" ]; then
  # --arch を複数渡すと xcbuild（Xcode）が要る。Command Line Tools だけで済むよう、
  # アーキテクチャごとにビルドして lipo で 1 つにまとめる
  BINS=""
  for ARCH in arm64 x86_64; do
    swift build $FLAGS --triple "$ARCH-apple-macosx14.0"
    BINS="$BINS $(swift build $FLAGS --triple "$ARCH-apple-macosx14.0" --show-bin-path)/Apus"
  done
  BIN=build/Apus-universal
  mkdir -p build
  lipo -create $BINS -output "$BIN"
else
  swift build $FLAGS
  BIN="$(swift build $FLAGS --show-bin-path)/Apus"
fi

APP=build/Apus.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Apus"
strip -x "$APP/Contents/MacOS/Apus"
[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift .
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Apus</string>
  <key>CFBundleDisplayName</key><string>Apus</string>
  <key>CFBundleIdentifier</key><string>io.github.karamage.Apus</string>
  <key>CFBundleExecutable</key><string>Apus</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Swift Source</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSItemContentTypes</key><array><string>public.swift-source</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

IDENTITY="${APUS_SIGN_IDENTITY:--}"
if [ "$IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP" >/dev/null
else
  # 公証には Hardened Runtime と安全なタイムスタンプが要る
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi
echo "$APP  ($(du -sh "$APP" | cut -f1), binary $(du -h "$APP/Contents/MacOS/Apus" | cut -f1))"
