#!/bin/bash
# 探してドンをこのフォルダ内に作成します。
# data.json がこのフォルダにあれば、あわせて
#   ~/Library/Application Support/app-purpose-search/data.json
# へ配置します（既存の data.json がある場合は日付入りの控えを残します）。
# data.json がなくても、初回起動時の案内から自分の一覧を作れます。
# /Applications の既存アプリには触れません。動作確認後に手で置き換えてください。
#
# 配布用（dmg）を作る場合は make_dmg.sh を使ってください。
# 環境変数:
#   UNIVERSAL=1  Apple Silicon と Intel の両方で動く形にする
#   SKIP_DATA=1  data.json の配置をしない（配布用）
set -euo pipefail
cd "$(dirname "$0")"

APP="探してドン.app"
DATA_DIR="$HOME/Library/Application Support/app-purpose-search"
DATA_FILE="$DATA_DIR/data.json"

for f in main.swift index.html Info.plist common-apps.json sample-data.json \
         ja.lproj/InfoPlist.strings ja.lproj/Localizable.strings; do
  if [ ! -f "$f" ]; then
    echo "必要なファイルがありません: $f"
    exit 1
  fi
done
if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc が見つかりません。次を実行してから、もう一度お試しください:"
  echo "  xcode-select --install"
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ja.lproj"

if [ "${UNIVERSAL:-0}" = "1" ]; then
  TMPBIN="$(mktemp -d)"
  swiftc -O -target arm64-apple-macos12.0 -o "$TMPBIN/AppSearch-arm64" \
    main.swift -framework Cocoa -framework WebKit
  swiftc -O -target x86_64-apple-macos12.0 -o "$TMPBIN/AppSearch-x86_64" \
    main.swift -framework Cocoa -framework WebKit
  lipo -create "$TMPBIN/AppSearch-arm64" "$TMPBIN/AppSearch-x86_64" \
    -output "$APP/Contents/MacOS/AppSearch"
  rm -rf "$TMPBIN"
else
  swiftc -O -o "$APP/Contents/MacOS/AppSearch" main.swift \
    -framework Cocoa -framework WebKit
fi

cp index.html "$APP/Contents/Resources/index.html"
cp common-apps.json "$APP/Contents/Resources/common-apps.json"
cp sample-data.json "$APP/Contents/Resources/sample-data.json"
cp Info.plist "$APP/Contents/Info.plist"
cp ja.lproj/InfoPlist.strings ja.lproj/Localizable.strings \
  "$APP/Contents/Resources/ja.lproj/"
if [ -f AppIcon.png ] && command -v iconutil >/dev/null 2>&1; then
  # icns は Mac の iconutil で作る（手作り icns は小さい表示で崩れる場合がある）
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for spec in "16 icon_16x16" "32 icon_16x16@2x" "32 icon_32x32" "64 icon_32x32@2x" \
              "128 icon_128x128" "256 icon_128x128@2x" "256 icon_256x256" \
              "512 icon_256x256@2x" "512 icon_512x512" "1024 icon_512x512@2x"; do
    set -- $spec
    sips -z "$1" "$1" AppIcon.png --out "$ICONSET/$2.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
elif [ -f AppIcon.icns ]; then
  cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# 簡易署名（Developer ID による署名・公証はしていない。
# 配布した dmg から入れた場合は、初回に「このまま開く」の手順が要る）
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

if [ "${SKIP_DATA:-0}" = "1" ]; then
  echo "data.json の配置はしませんでした（SKIP_DATA=1）。"
elif [ -f data.json ]; then
  mkdir -p "$DATA_DIR"
  if [ -f "$DATA_FILE" ]; then
    cp -a "$DATA_FILE" "$DATA_FILE.bak-$(date +%Y%m%d-%H%M%S)"
    echo "既存の data.json の控えを残しました: $DATA_DIR"
  fi
  cp data.json "$DATA_FILE"
  echo "data.json を配置しました: $DATA_FILE"
else
  echo "data.json は配置していません。"
  echo "初回起動時の案内から、自分の一覧を作れます。"
fi

echo "完成しました: $PWD/$APP"
echo "まずこのフォルダ内のアプリを開いて動作を確認してください。"
echo "問題がなければ、/Applications の旧版を退避してから置き換えてください。"
