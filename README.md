# 探してドン（sagashite-don）

用途で探して起動するMacアプリケーション。
旧称は「探して起動」（sagashite-kidou）。

アプリケーションの名称だけでは、何に利用するのか思い出せない。
その困りごとのための、小さな検索・起動キットである。

自分のMacに入っているアプリケーションについて、「利用目的」
「主な機能」「備考」を自分の言葉で記録し、用途の言葉で検索して、
その場で起動できる。

よく使うアプリケーションを速く開くランチャーではない。名前を
忘れて用途しか思い出せないアプリケーションを思い出すための台帳である。

## 使い方（dmg版）

[Releases](https://github.com/ihsorihemuk52967828/sagashite-don/releases)
から `sagashite-don-0.3.2.dmg` をダウンロードし、開いて
「探してドン」を「Applications」へドラッグする。対応は
macOS 12以降、Apple Silicon／Intel のどちらでもよい。

初回に「検証できません」と出て開けない場合は、その画面を閉じ、
アップルメニュー →「システム設定」→「プライバシーとセキュリティ」
を開き、下の方にある「探してドン」の「このまま開く」を押す
（最初の1回だけ）。Appleの有料の開発者登録による署名と公証を
していないためである。

開いたら、初回だけ「自分の一覧を作る」を押す。このMacに入って
いるアプリケーションを調べ、用途の説明文の下書きを作る。
説明文は同梱の共通辞書（133件）と、各アプリケーション自身の
宣言から作る。App Storeの説明文（識別子をAppleへ送る）と
Homebrew Caskの説明文（英語）も使うかどうかは、画面の
チェックで選べる。まず見本（12件）で試すこともできる。

説明文は下書きである。「要確認」の印が付いた行は内容を見て、
各行の「編集」で直す。編集した分は、一覧を作り直しても残る。

一覧はこのMacの中だけに保存される
（`~/Library/Application Support/app-purpose-search/data.json`）。
検索のときに外部へ送信することはない。

起動時に、GitHubの配布ページに新しい版があるかどうかを確認する。
新しい版があるときだけ知らせ、自動では置き換えない。確認では
版の情報だけを問い合わせ、一覧の内容は送らない。メニューの
「探してドン」→「設定…」（Command+,）で確認を止めることも
できる。「新しい版を確認…」で、その場で確認もできる。

ターミナルで説明文を細かく作りたい場合は、下のキットの使い方も
そのまま使える。macsoft.jp（新しもの好きのダウンロード）の
日本語紹介や、ローカルLLMを根拠にする手段はキット側にある。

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
| `dictionary` 共通辞書（同梱133件） | なし | なし |
| `appstore` App Storeの公式説明文 | ネット接続 | Bundle IDのみ |
| `homebrew` Homebrew Caskの一行説明 | ネット接続 | 照合は手元で実施 |
| `macsoft` 新しもの好きのダウンロード（macsoft.jp）の日本語紹介 | ネット接続 | アプリ名 |
| `macappslibrary` Mac Apps Libraryの英語紹介・機能一覧 | ネット接続 | 一覧は手元で照合、詳細は該当分のみ取得 |
| `llm` ローカルLLM（LM Studio / Ollama等、任意） | ローカルモデルと推論サーバ | なし（localhost） |
| `llm` クラウドLLM | APIキー | アプリ名と根拠情報 |
| `rule` アプリケーション自身の宣言から定型文 | なし | なし |

外部の説明文という裏付けがないLLM生成には、モデルの確信度に
かかわらず「要確認」が付く。macsoft.jpとMac Apps Libraryの
紹介文も、他者の文章であるため、そのまま正本へ転記せず、
出典を付けた根拠としてLLM生成と人の確認に使う。推測で埋めるより、印を付けて
人が見る形を既定としている。

## 使い方（キット版）

基本の必要なもの：macOS、Python 3、Xcode Command Line Tools
（`xcode-select --install`）。Excel形式の一覧を使う場合だけ、
別途openpyxlが必要である。

LM Studioは必須ではない。`llm`手段でローカルLLMに説明文を
書かせる場合にだけ、LM Studio、Ollamaなどの推論サーバと
モデルが必要になる。クラウドLLMを使う場合はAPIキーが必要である。
LLMを使わず、共通辞書、App Store、Homebrew、macsoft.jp、
Mac Apps Library、定型文だけで下書きを作り、不足分を自分で
CSV／Excelへ追記してもよい。その場合はLM Studioは不要である。

```bash
# 1. 説明文の下書きを作る（LM Studioなしの例）
python3 describe_apps.py --methods dictionary,appstore,homebrew,macsoft,macappslibrary,rule --out descriptions-draft.csv

# ローカルLLMを使う場合（LM Studioの例。モデルを読み込み、サーバを起動しておく）
python3 describe_apps.py --methods dictionary,appstore,homebrew,macsoft,macappslibrary,llm,rule \
  --llm-model <モデル名> --out descriptions-draft.csv

# 2. descriptions-draft.csv を確認・修正し、不足するアプリケーションや説明を追記する（Excel等で開ける）

# 3. data.json を作る
python3 generate_data.py descriptions-draft.csv data.json

# 4. 検索アプリケーションを作って配置する
bash build.sh
open "探してドン.app"
```

全件生成は時間がかかるため、1件ごとに控えファイルへ追記する。
中断した場合は、同じコマンドに `--resume` を付けて再開できる。

見本データだけで試す場合は、次のとおり。見本には、そのMacに
入っていないアプリケーションが含まれる場合があり、その行の
「起動」ボタンは無効になる。

```bash
python3 generate_data.py sample-data.csv data.json
bash build.sh
open "探してドン.app"
```

## 検索と起動

- 背景と文字色はmacOSの外観に合わせる。ダークモードでは黒地に
  白文字、ライトモードでは白地に黒文字になる。検索で一致した
  部分は薄黄色で強調する。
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

- 検索アプリケーションは、検索のときに外部へ送信しない。
  初回に一覧を作るときは、画面で選んだ場合だけ、App Storeへ
  アプリケーションの識別子を送り、Homebrew Caskの一覧を取得する。
  起動時の新しい版の確認では、GitHubへ版の情報だけを問い合わせ、
  一覧の内容は送らない。設定で確認を止めることができる。
- `describe_apps.py` の外部送信は、選んだ手段による。
  App StoreへはBundle ID、macsoft.jpへはアプリケーション名、
  クラウドLLMへはアプリケーション名と根拠情報だけを送る。
  Mac Apps Libraryは一覧を一度取得して手元で照合し、該当する
  詳細ページだけを取得する。ローカルLLMと定型文は送信しない。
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
