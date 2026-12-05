#!/bin/sh
# 配布用の DMG を作る。Apple Silicon と Intel の両方で動く universal 版を詰め、
# Developer ID で署名して公証（notarization）を受ける。
#   scripts/dmg.sh
# 環境変数:
#   APUS_VERSION         バージョン（既定 0.1.0）
#   APUS_SIGN_IDENTITY   署名に使う証明書（既定: キーチェーンの最初の "Developer ID Application"）
#   APUS_NOTARY_PROFILE  notarytool の資格情報プロファイル名（既定 apus-notary）
#                        作り方: xcrun notarytool store-credentials apus-notary --apple-id <Apple ID> --team-id <Team ID>
# 出力: build/Apus-<version>.dmg
set -eu
cd "$(dirname "$0")/.."
VERSION="${APUS_VERSION:-0.1.0}"
PROFILE="${APUS_NOTARY_PROFILE:-apus-notary}"
IDENTITY="${APUS_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)}"
if [ -z "$IDENTITY" ]; then
  echo "Developer ID Application の証明書が見つかりません" >&2
  exit 1
fi
# 時間のかかるビルドの前に、公証の資格情報があるか確かめる
if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "notarytool のプロファイル '$PROFILE' がありません。次で作ってください:" >&2
  echo "  xcrun notarytool store-credentials $PROFILE --apple-id <Apple ID> --team-id <Team ID>" >&2
  exit 1
fi

APUS_VERSION="$VERSION" APUS_SIGN_IDENTITY="$IDENTITY" scripts/bundle.sh universal

# アプリ単体も公証してチケットを貼る。DMG から /Applications へコピーした後も、
# オフラインで初回起動できるようにするため
ZIP=build/Apus-notarize.zip
ditto -c -k --keepParent build/Apus.app "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
rm -f "$ZIP"
xcrun stapler staple build/Apus.app

STAGE=build/dmg
DMG="build/Apus-$VERSION.dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R build/Apus.app "$STAGE/"
# ドラッグでインストールできるよう /Applications へのリンクを置く
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Apus $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

# DMG も公証に出し、チケットを DMG に貼る（オフラインでも開ける）
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature -v "$DMG"
echo "$DMG  ($(du -h "$DMG" | cut -f1))"
