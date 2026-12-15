#!/bin/bash
# 探してドンをこのフォルダ内に作成します。
# あわせて data.json を
#   ~/Library/Application Support/app-purpose-search/data.json
# へ配置します（既存の data.json がある場合は日付入りの控えを残します）。
# /Applications の既存アプリには触れません。動作確認後に手で置き換えてください。
set -euo pipefail
cd "$(dirname "$0")"

APP="探してドン.app"
DATA_DIR="$HOME/Library/Application Support/app-purpose-search"
DATA_FILE="$DATA_DIR/data.json"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc が見つかりません。次を実行してから、もう一度お試しください:"
  echo "  xcode-select --install"
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -o "$APP/Contents/MacOS/AppSearch" main.swift -framework Cocoa -framework WebKit

cp index.html "$APP/Contents/Resources/index.html"
cp Info.plist "$APP/Contents/Info.plist"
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

# 自分のMacで動かすための簡易署名
codesign --force --deep --sign - "$APP"

if [ -f data.json ]; then
  mkdir -p "$DATA_DIR"
  if [ -f "$DATA_FILE" ]; then
    cp -a "$DATA_FILE" "$DATA_FILE.bak-$(date +%Y%m%d-%H%M%S)"
    echo "既存の data.json の控えを残しました: $DATA_DIR"
  fi
  cp data.json "$DATA_FILE"
  echo "data.json を配置しました: $DATA_FILE"
else
  echo "注意: data.json がこのフォルダにありません。"
  echo "検索アプリは起動しますが、データが表示されません。"
  echo "generate_data.py で data.json を作り、次へ配置してください:"
  echo "  $DATA_FILE"
fi

echo "完成しました: $PWD/$APP"
echo "まずこのフォルダ内のアプリを開いて動作を確認してください。"
echo "問題がなければ、/Applications の旧版を退避してから置き換えてください。"
