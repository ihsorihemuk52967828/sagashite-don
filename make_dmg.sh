#!/bin/bash
# 探してドン配布用 dmg を作ります（ドラッグ導入の形）。
# Apple Silicon と Intel の両方で動くアプリケーションを入れた
# sagashite-don-<版>.dmg をこのフォルダに作ります。
# 自分の一覧（data.json）は入れませんし、配置もしません。
# 必要なもの: Xcode Command Line Tools、create-dmg（brew install create-dmg）
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

VERSION="0.3.2"
APP="探してドン.app"
DMG="sagashite-don-$VERSION.dmg"
STAGE="$(mktemp -d /tmp/sagashite-don-dmg.XXXXXX)"
trap 'rm -rf "$STAGE"' EXIT

command -v create-dmg >/dev/null || {
  echo "create-dmg がありません。次を実行してから、もう一度お試しください:"
  echo "  brew install create-dmg"
  exit 1
}
for f in dmg-background.png "dmg-background@2x.png"; do
  if [ ! -f "$f" ]; then
    echo "背景画像がありません: $f"
    echo "python3 make_background.py で作ってください。"
    exit 1
  fi
done

# 両方のCPUで動く形で作り直す。自分の一覧には触れない。
UNIVERSAL=1 SKIP_DATA=1 bash build.sh

for f in index.html common-apps.json sample-data.json AppIcon.icns; do
  if [ ! -f "$APP/Contents/Resources/$f" ]; then
    echo "同梱物が足りません: $APP/Contents/Resources/$f"
    exit 1
  fi
done
echo "CPUの種類:"
lipo -info "$APP/Contents/MacOS/AppSearch"
echo "自己点検:"
"$APP/Contents/MacOS/AppSearch" --self-test

BACKGROUND="dmg-background.png"
if command -v tiffutil >/dev/null 2>&1; then
  if tiffutil -cathidpicheck dmg-background.png "dmg-background@2x.png" \
       -out "$STAGE/background.tiff" >/dev/null 2>&1; then
    BACKGROUND="$STAGE/background.tiff"
  fi
fi

SRC="$STAGE/src"
mkdir -p "$SRC"
cp -R "$APP" "$SRC/"

cat > "$SRC/はじめにお読みください.txt" <<'EOF'
探してドン インストール

アプリケーションの名前を忘れてしまい、用途しか思い出せない。
そんなときに、自分の言葉で書いた用途の説明文で検索して
思い出すための道具です。よく使うものを速く開くランチャー
ではありません。

1. 「探してドン」を「Applications」へドラッグしてください。
2. Applications の「探してドン」を開いてください。
   「検証できません」と出て開けない場合は、次の順にしてください。
   (a) その画面を閉じます。
   (b) アップルメニュー →「システム設定」→「プライバシーと
       セキュリティ」を開きます。
   (c) 下の方にある「探してドン」の「このまま開く」を押します
       （最初の1回だけです）。
   これは、Appleの有料の開発者登録による署名と公証を
   していないためです。
3. 初回だけ「自分の一覧を作る」を押してください。
   このMacに入っているアプリケーションを調べ、用途の説明文の
   下書きを作ります。App StoreやHomebrew Caskの説明文も使うか
   どうかは、画面のチェックで選べます。
4. 一覧ができたら、用途の言葉を検索欄へ入れてください。
   説明文が違うものは、各行の「編集」で直せます。

説明文は下書きです。無名のアプリケーションや新しい
アプリケーションでは誤ることがあります。「要確認」の印が
付いた行は、内容を見て直してください。

一覧はこのMacの中だけに保存されます
（~/Library/Application Support/app-purpose-search/data.json）。
検索のときに外部へ送信することはありません。一覧を作るときに
外部へ送るものは、画面で選んだ場合だけです。

必要なもの: macOS 12以降（Apple Silicon / Intel どちらでも）。
無料です。ライセンスは GPL-3.0-or-later です。
EOF

# 検疫属性（quarantine）を外す。dmg自体の受け渡しで属性が付き直す
# 経路（ダウンロード、AirDrop、メール添付）では、上の「このまま開く」
# の手順が初回に必要になる。
xattr -cr "$SRC" 2>/dev/null || true

VOLICON_ARGS=()
if [ -f "$APP/Contents/Resources/AppIcon.icns" ]; then
  VOLICON_ARGS=(--volicon "$APP/Contents/Resources/AppIcon.icns")
fi

hdiutil detach "/Volumes/探してドン" -force >/dev/null 2>&1 || true
rm -f "$DMG"
create-dmg \
  --volname "探してドン" \
  --background "$BACKGROUND" \
  --window-pos 200 100 --window-size 720 610 \
  --icon-size 96 --text-size 14 \
  --icon "探してドン.app" 190 215 \
  --app-drop-link 530 215 \
  --icon "はじめにお読みください.txt" 360 330 \
  --hide-extension "探してドン.app" \
  ${VOLICON_ARGS[@]+"${VOLICON_ARGS[@]}"} \
  --no-internet-enable \
  "$DMG" "$SRC" > /tmp/sagashite-don-create-dmg.log 2>&1 || {
    echo "dmg作成に失敗しました。記録の末尾です:"
    tail -20 /tmp/sagashite-don-create-dmg.log
    exit 1
  }

for v in /Volumes/dmg.*; do
  if [ -d "$v/探してドン.app" ]; then
    hdiutil detach "$v" -force >/dev/null 2>&1 || true
  fi
done

echo "完成しました: $PWD/$DMG"
ls -lh "$DMG"
shasum -a 256 "$DMG"
echo "中身:"
hdiutil attach -nobrowse -readonly "$DMG" >/dev/null
ls -a "/Volumes/探してドン"
codesign --verify --deep --strict "/Volumes/探してドン/探してドン.app" \
  && echo "署名の確認: 問題ありません"
hdiutil detach "/Volumes/探してドン" >/dev/null
