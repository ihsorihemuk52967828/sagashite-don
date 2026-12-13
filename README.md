# 探して起動（sagashite-kidou）

用途で探して起動するMacアプリケーション。

アプリケーションの名称だけでは、何に利用するのか思い出せない。
その困りごとのための、小さな検索・起動キットである。

自分のMacに入っているアプリケーションについて、「利用目的」
「主な機能」「備考」を自分の言葉で記録し、用途の言葉で検索して、
その場で起動できる。正本は自分が所有するCSV／Excelファイルであり、
検索アプリケーションはそこから作った `data.json` を読むだけである。

## 仕組み

1. `describe_apps.py` が、インストール済みアプリケーションの
   説明文の下書きを自動生成する（手段は後述）。
2. 下書きを人が確認・修正する。生成された行には
   生成手段・出典・要確認が付く。
3. `generate_data.py` が、確認済みの一覧から `data.json` を作る。
4. `build.sh` が検索アプリケーションを作り、`data.json` を
   `~/Library/Application Support/app-purpose-search/` へ配置する。
5. 以後の更新は `data.json` の差し替えだけで済み、再ビルドは不要。

## 説明文の自動生成（複数の手段）

`describe_apps.py --methods` で組み合わせる。自分の環境にあるもの
だけで下書きを作れるよう、手段を複数用意した。

| 手段 | 必要なもの | 外部送信 |
|---|---|---|
| `dictionary` 共通辞書（同梱132件） | なし | なし |
| `appstore` App Storeの公式説明文 | ネット接続 | Bundle IDのみ |
| `homebrew` Homebrew Caskの一行説明 | ネット接続 | 照合は手元で実施 |
| `llm` ローカルLLM（LM Studio / Ollama） | ローカルモデル | なし（localhost） |
| `llm` クラウドLLM | APIキー | アプリ名と根拠情報 |
| `rule` アプリケーション自身の宣言から定型文 | なし | なし |

外部の説明文という裏付けがないLLM生成には、モデルの確信度に
かかわらず「要確認」が付く。推測で埋めるより、印を付けて
人が見る形を既定としている。

## 使い方

必要なもの：macOS、Python 3、Xcode Command Line Tools
（`xcode-select --install`）。

```bash
# 1. 説明文の下書きを作る（何も入れていない環境の例）
python3 describe_apps.py --out descriptions-draft.csv

# ローカルLLMがある場合（LM Studioの例）
python3 describe_apps.py --methods dictionary,appstore,homebrew,llm,rule \
  --llm-model <モデル名> --out descriptions-draft.csv

# 2. descriptions-draft.csv を確認・修正する（Excel等で開ける）

# 3. data.json を作る
python3 generate_data.py descriptions-draft.csv data.json

# 4. 検索アプリケーションを作って配置する
bash build.sh
open "探して起動.app"
```

全件生成は時間がかかるため、1件ごとに控えファイルへ追記する。
中断した場合は、同じコマンドに `--resume` を付けて再開できる。

見本データだけで試す場合は、次のとおり。見本には、そのMacに
入っていないアプリケーションが含まれる場合があり、その行の
「起動」ボタンは無効になる。

```bash
python3 generate_data.py sample-data.csv data.json
bash build.sh
open "探して起動.app"
```

## 検索と起動

- 検索対象は、アプリ名、分類、格納場所、利用目的、主な機能、備考、
  検索キーワード、実パス。スペース区切りのAND検索。
- 「検索キーワード」に同義語を入れておくと、
  「文字起こし」「音声認識」のような言い換えでも見つかる。
- 各行の「起動」ボタンでアプリケーションを開き、
  「Finder」ボタンでFinderに表示する。起動できるのは、
  許可した場所にある実在する `.app` だけである。
- データを差し替えたら、メニューの「データファイルを読み直す」
  （Command+R）で読み直せる。
- 各行の「編集」ボタンで、分類、利用目的、主な機能、
  検索キーワード、備考をその場で書き換えられる。保存は
  `data.json` へ即座に反映され、あわせて同じフォルダの
  `edits.json` に記録される。`generate_data.py` で作り直す際は
  `edits.json` が重ねて適用されるため、編集は消えない。
  正本（Excel／CSV）へ取り込んだら、`edits.json` の該当分を消す。
  保存前の `data.json` の控えが日付入りで残る。

## プライバシーと安全

- 検索アプリケーションは外部へ送信しない。
- `describe_apps.py` の外部送信は、選んだ手段による。
  App StoreへはBundle ID、クラウドLLMへはアプリケーション名と
  根拠情報だけを送る。ローカルLLMと定型文は送信しない。
- 自分の一覧（CSV／Excel、`data.json`）は、使っている道具を
  推測させる情報である。公開リポジトリへ含めないこと。
  `.gitignore` で除外してある。

## 制限

- 日本語表示名のアプリケーションは、実体の名称と一致しないため
  起動ボタンが無効になる場合がある。一覧に「実パス」列を
  書いておけば解決できる。
- 説明文の自動生成は下書きである。無名のアプリケーションや
  新しいアプリケーションでは誤ることがあるため、要確認の行は
  人が見ること。
- アイコンは `AppIcon.icns`（元画像 `AppIcon.png`）を同梱している。
  差し替える場合は同名のファイルを置き換えれば、`build.sh` が取り込む。

## ライセンス

GNU General Public License v3.0 以降（GPL-3.0-or-later）。
Copyright (C) 2026 久米ひろし。全文は `LICENSE` を参照。
