#!/usr/bin/env python3
"""アプリケーションの用途説明の下書きを、複数の手段で自動生成する。

手段（--methods で組み合わせる）:
  dictionary  キット同梱の共通辞書（common-apps.json）から引く
  appstore    iTunes Search API で Bundle ID から説明文を取得する
  homebrew    Homebrew Cask の JSON API から説明文を取得する
  llm         OpenAI互換API（LM Studio / Ollama / クラウド等）に
              根拠情報を渡して日本語の説明を書かせる
  rule        アプリケーション自身の宣言（カテゴリ、URLスキーム、
              開けるファイルの種類）から定型文を作る。外部送信なし

出力は下書き（CSV / JSON）であり、正本のExcelは書き換えない。
生成された行には「生成手段」「出典」「要確認」を付ける。
人が確認してから正本へ取り込むこと。

標準ライブラリのみで動作する。APIキーは環境変数から読む。
"""

import argparse
import csv
import json
import os
import plistlib
import re
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

DEFAULT_ROOTS = [
    "/Applications",
    "/System/Applications",
    "/System/Library/CoreServices/Applications",
    str(Path.home() / "Applications"),
]

CATEGORY_JA = {
    "public.app-category.business": "ビジネス",
    "public.app-category.developer-tools": "開発ツール",
    "public.app-category.education": "教育",
    "public.app-category.entertainment": "エンターテインメント",
    "public.app-category.finance": "金融",
    "public.app-category.games": "ゲーム",
    "public.app-category.graphics-design": "グラフィック・デザイン",
    "public.app-category.healthcare-fitness": "健康・フィットネス",
    "public.app-category.lifestyle": "ライフスタイル",
    "public.app-category.medical": "医療",
    "public.app-category.music": "音楽",
    "public.app-category.news": "ニュース",
    "public.app-category.photography": "写真",
    "public.app-category.productivity": "仕事効率化",
    "public.app-category.reference": "リファレンス",
    "public.app-category.social-networking": "ソーシャル",
    "public.app-category.sports": "スポーツ",
    "public.app-category.travel": "旅行",
    "public.app-category.utilities": "ユーティリティ",
    "public.app-category.video": "ビデオ",
    "public.app-category.weather": "天気",
}

# URLスキーム -> 用途の手がかり
SCHEME_HINTS = {
    "http": "ウェブブラウザ",
    "https": "ウェブブラウザ",
    "mailto": "メール",
    "tel": "電話",
    "sms": "メッセージ",
    "imessage": "メッセージ",
    "tg": "メッセージ（Telegram）",
    "spotify": "音楽再生",
    "ssh": "SSH接続",
    "ftp": "FTP",
    "sftp": "SFTP",
    "git": "Git",
    "vscode": "コード編集",
    "obsidian": "ノート",
    "zotero": "文献管理",
    "things": "タスク管理",
    "omnifocus": "タスク管理",
}

# 拡張子 -> 用途の手がかり
EXT_HINTS = {
    "pdf": "PDF閲覧・編集",
    "md": "Markdown編集",
    "markdown": "Markdown編集",
    "docx": "文書作成",
    "xlsx": "表計算",
    "pptx": "プレゼンテーション",
    "png": "画像編集・閲覧",
    "jpg": "画像編集・閲覧",
    "jpeg": "画像編集・閲覧",
    "mp4": "動画再生・編集",
    "mov": "動画再生・編集",
    "mp3": "音楽再生・編集",
    "wav": "音声編集",
    "zip": "圧縮・展開",
    "epub": "電子書籍",
    "py": "プログラミング",
    "swift": "プログラミング",
    "js": "プログラミング",
    "html": "ウェブ制作",
    "csv": "表データ",
    "ics": "カレンダー",
    "vcf": "連絡先",
}


def scan_apps(roots, max_depth=3):
    """ルート以下を走査して .app のパス一覧を返す。"""
    found = []
    for root in roots:
        root_path = Path(root).expanduser()
        if not root_path.is_dir():
            continue
        stack = [(root_path, 0)]
        while stack:
            current, depth = stack.pop()
            try:
                entries = sorted(current.iterdir())
            except OSError:
                continue
            for entry in entries:
                if entry.suffix == ".app":
                    found.append(entry)
                    # Xcode 内の追加ツールだけは中も見る
                    inner = entry / "Contents" / "Applications"
                    if inner.is_dir():
                        stack.append((inner, depth + 1))
                elif entry.is_dir() and depth < max_depth and not entry.name.startswith("."):
                    stack.append((entry, depth + 1))
    # 重複を除き、パス順に並べる
    return sorted({str(p): p for p in found}.values(), key=lambda p: str(p).lower())


def read_evidence(app_path):
    """Info.plist から根拠情報を読む。"""
    info = {}
    plist_path = app_path / "Contents" / "Info.plist"
    if plist_path.is_file():
        try:
            with plist_path.open("rb") as fh:
                info = plistlib.load(fh)
        except Exception:
            info = {}
    schemes = []
    for url_type in info.get("CFBundleURLTypes", []) or []:
        schemes.extend(url_type.get("CFBundleURLSchemes", []) or [])
    extensions = []
    doc_names = []
    for doc_type in info.get("CFBundleDocumentTypes", []) or []:
        extensions.extend(doc_type.get("CFBundleTypeExtensions", []) or [])
        name = doc_type.get("CFBundleTypeName")
        if name:
            doc_names.append(name)
    return {
        "name": info.get("CFBundleDisplayName") or info.get("CFBundleName") or app_path.stem,
        "bundle_id": info.get("CFBundleIdentifier", ""),
        "version": info.get("CFBundleShortVersionString", ""),
        "category": info.get("LSApplicationCategoryType", ""),
        "copyright": info.get("NSHumanReadableCopyright", ""),
        "schemes": sorted(set(s.lower() for s in schemes)),
        "extensions": sorted(set(e.lower() for e in extensions if e != "*")),
        "doc_names": doc_names[:10],
        "path": str(app_path),
        "location": str(app_path.parent),
    }


def hints_from_evidence(ev):
    hints = []
    category_ja = CATEGORY_JA.get(ev["category"])
    if category_ja:
        hints.append(category_ja)
    for scheme in ev["schemes"]:
        hint = SCHEME_HINTS.get(scheme)
        if hint and hint not in hints:
            hints.append(hint)
    for ext in ev["extensions"]:
        hint = EXT_HINTS.get(ext)
        if hint and hint not in hints:
            hints.append(hint)
    return hints


def rule_description(ev):
    """宣言だけから定型文を作る。推定であることを明示する。"""
    hints = hints_from_evidence(ev)
    category_ja = CATEGORY_JA.get(ev["category"], "")
    if hints:
        purpose = "、".join(hints) + "関係のアプリケーション（宣言からの推定）"
    else:
        purpose = "用途不明（宣言に手がかりなし）"
    functions = []
    if ev["extensions"]:
        functions.append("開けるファイル: " + ", ".join(ev["extensions"][:12]))
    if ev["schemes"]:
        functions.append("URLスキーム: " + ", ".join(ev["schemes"][:8]))
    return {
        "分類": category_ja,
        "利用目的": purpose,
        "主な機能": "／".join(functions),
        "検索キーワード": " ".join(hints),
        "生成手段": "rule",
        "出典": "Info.plist の宣言",
        "要確認": "要確認",
    }


def load_dictionary(path):
    if not path or not Path(path).is_file():
        return {}
    with Path(path).open(encoding="utf-8") as fh:
        data = json.load(fh)
    # キーは Bundle ID またはアプリ名（小文字）
    return {str(k).lower(): v for k, v in data.items()}


def dictionary_description(ev, dictionary):
    entry = dictionary.get(ev["bundle_id"].lower()) or dictionary.get(ev["name"].lower())
    if not entry:
        return None
    return {
        "分類": entry.get("分類", ""),
        "利用目的": entry.get("利用目的", ""),
        "主な機能": entry.get("主な機能", ""),
        "検索キーワード": entry.get("検索キーワード", ""),
        "生成手段": "dictionary",
        "出典": "共通辞書",
        "要確認": "",
    }


def http_get_json(url, cache_path=None, timeout=20):
    if cache_path and Path(cache_path).is_file():
        with Path(cache_path).open(encoding="utf-8") as fh:
            return json.load(fh)
    req = urllib.request.Request(url, headers={"User-Agent": "app-purpose-search/0.1"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    if cache_path:
        Path(cache_path).parent.mkdir(parents=True, exist_ok=True)
        with Path(cache_path).open("w", encoding="utf-8") as fh:
            json.dump(data, fh, ensure_ascii=False)
    return data


def appstore_description(ev, cache_dir, country="JP"):
    """iTunes Search API。Bundle ID で引く。説明文は要約せず根拠として返す。"""
    if not ev["bundle_id"]:
        return None
    query = urllib.parse.urlencode(
        {"bundleId": ev["bundle_id"], "country": country, "entity": "macSoftware"}
    )
    cache = Path(cache_dir) / f"appstore-{ev['bundle_id']}-{country}.json"
    try:
        data = http_get_json(f"https://itunes.apple.com/lookup?{query}", cache)
    except Exception:
        return None
    results = data.get("results") or []
    if not results:
        return None
    item = results[0]
    description = (item.get("description") or "").strip()
    first_lines = " ".join(description.splitlines()[:3])[:300]
    return {
        "分類": item.get("primaryGenreName", ""),
        "利用目的": first_lines,
        "主な機能": "",
        "検索キーワード": "",
        "生成手段": "appstore",
        "出典": item.get("trackViewUrl", "App Store"),
        "要確認": "要確認",
        "_evidence_text": description[:2000],
    }


def load_homebrew_index(cache_dir):
    """Cask 全件JSONを一度だけ取得し、アプリ名から引ける索引を作る。"""
    cache = Path(cache_dir) / "homebrew-cask.json"
    try:
        data = http_get_json("https://formulae.brew.sh/api/cask.json", cache, timeout=60)
    except Exception:
        return {}
    def app_names(value):
        # artifacts の app は文字列、辞書（target等）、その混在がありうる
        if isinstance(value, str):
            yield Path(value).stem.lower()
        elif isinstance(value, dict):
            for key in ("target", "source"):
                if isinstance(value.get(key), str):
                    yield Path(value[key]).stem.lower()
        elif isinstance(value, list):
            for item in value:
                yield from app_names(item)

    index = {}
    for cask in data:
        names = [n.lower() for n in cask.get("name", []) if isinstance(n, str)]
        for artifact in cask.get("artifacts", []) or []:
            if isinstance(artifact, dict):
                names.extend(app_names(artifact.get("app", [])))
        for name in names:
            index.setdefault(name, cask)
    return index


def homebrew_description(ev, index):
    cask = index.get(ev["name"].lower())
    if not cask:
        return None
    return {
        "分類": "",
        "利用目的": cask.get("desc", ""),
        "主な機能": "",
        "検索キーワード": "",
        "生成手段": "homebrew",
        "出典": cask.get("homepage", "Homebrew Cask"),
        "要確認": "要確認",
        "_evidence_text": cask.get("desc", ""),
    }


LLM_SYSTEM = """あなたはMacアプリケーションの用途を日本語で短く説明する助手である。
根拠情報を優先する。アプリ名とBundle IDから著名なアプリケーションだと
確実に分かる場合は、一般に知られた用途を書いてよい。
ただし、根拠にも一般知識にもない機能を推測で作らない。
本当に分からない場合だけ、利用目的に「用途不明」と書く。
分類は次から最も近いものを選ぶ：ブラウザ、メール、文書作成、表計算、
プレゼンテーション、画像、動画、音声、開発ツール、AI・LLM、
パスワード管理、ファイル管理、ユーティリティ、システム、
ネットワーク、通信、教育、研究、メディア再生、その他。
検索キーワードは日本語の同義語を中心に書く。
対象はMacのアプリケーションである。根拠がない限り、iPadやiPhoneの
アプリケーションとして説明しない。名称に Helper とあるものは、
本体の補助プロセスである可能性を考え、広告ブロック等の別用途を
安易に当てはめない。確信度は厳しめに付け、一般知識だけに頼る場合は
「中」以下にする。
出力は次のキーを持つJSONだけとする。説明文やコードフェンスは付けない。
{"分類": "上の一覧から選ぶ", "利用目的": "何に使うか1文",
 "主な機能": "主な機能を短く",
 "検索キーワード": "同義語を空白区切りで3〜6語", "確信度": "高/中/低"}"""


def llm_description(ev, evidence_text, base_url, model, api_key):
    """OpenAI互換API。LM Studio / Ollama / クラウドいずれも同じ形で呼べる。"""
    user = {
        "アプリ名": ev["name"],
        "Bundle ID": ev["bundle_id"],
        "カテゴリ宣言": ev["category"],
        "URLスキーム": ev["schemes"],
        "開ける拡張子": ev["extensions"][:20],
        "著作権表示": ev["copyright"],
        "外部の説明文": evidence_text[:2000],
    }
    payload = {
        "model": model,
        "messages": [
            {"role": "system", "content": LLM_SYSTEM},
            {"role": "user", "content": json.dumps(user, ensure_ascii=False)},
        ],
        "temperature": 0.2,
    }
    req = urllib.request.Request(
        base_url.rstrip("/") + "/chat/completions",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key or 'local'}",
        },
    )
    with urllib.request.urlopen(req, timeout=120) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    text = data["choices"][0]["message"]["content"].strip()
    text = re.sub(r"^```(?:json)?|```$", "", text, flags=re.MULTILINE).strip()
    parsed = json.loads(text)
    return {
        "分類": parsed.get("分類", ""),
        "利用目的": parsed.get("利用目的", ""),
        "主な機能": parsed.get("主な機能", ""),
        "検索キーワード": parsed.get("検索キーワード", ""),
        "生成手段": f"llm:{model}",
        "出典": "根拠情報から生成",
        # 外部の説明文という裏付けがない生成は、モデルの確信度に
        # かかわらず要確認にする（自信過剰な誤りを防ぐ）
        "要確認": "" if (evidence_text and parsed.get("確信度") == "高") else "要確認",
    }


def describe(ev, methods, dictionary, homebrew_index, args):
    """辞書を最優先し、外部の説明文を根拠に集め、最後にLLMか定型文で書く。"""
    if "dictionary" in methods:
        result = dictionary_description(ev, dictionary)
        if result:
            return result
    evidence_text = ""
    external = None
    if "appstore" in methods:
        external = appstore_description(ev, args.cache_dir, args.country)
        if external:
            evidence_text = external.pop("_evidence_text", "")
            time.sleep(args.delay)
    if not external and "homebrew" in methods:
        external = homebrew_description(ev, homebrew_index)
        if external:
            evidence_text = external.pop("_evidence_text", "")
    if "llm" in methods:
        try:
            result = llm_description(
                ev, evidence_text, args.llm_base_url, args.llm_model,
                os.environ.get(args.llm_api_key_env, ""),
            )
            if external:
                result["出典"] = external["出典"]
            return result
        except Exception as exc:  # LLMが使えなくても他の手段で続ける
            print(f"警告: LLM生成に失敗（{ev['name']}）: {exc}", file=sys.stderr)
    if external:
        return external
    return rule_description(ev)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--roots", nargs="*", default=DEFAULT_ROOTS,
                        help="走査するフォルダ（既定: /Applications 等）")
    parser.add_argument("--apps", nargs="*", default=[],
                        help=".app のパスを直接指定する")
    parser.add_argument("--methods", default="dictionary,appstore,homebrew,rule",
                        help="使う手段をカンマ区切りで。llm を加えるとLLM生成")
    parser.add_argument("--dictionary", default=str(Path(__file__).with_name("common-apps.json")))
    parser.add_argument("--country", default="JP", help="App Store の国コード")
    parser.add_argument("--delay", type=float, default=1.0,
                        help="外部API呼び出しの間隔（秒）")
    parser.add_argument("--cache-dir",
                        default=str(Path.home() / "Library" / "Caches" / "app-purpose-search"))
    parser.add_argument("--llm-base-url", default="http://localhost:1234/v1",
                        help="OpenAI互換API。LM Studioは1234、Ollamaは11434")
    parser.add_argument("--llm-model", default="",
                        help="モデル名。llm を使う場合は必須")
    parser.add_argument("--llm-api-key-env", default="LLM_API_KEY",
                        help="APIキーを入れた環境変数の名前")
    parser.add_argument("--out", default="descriptions-draft.csv")
    parser.add_argument("--limit", type=int, default=0, help="処理件数の上限（試行用）")
    parser.add_argument("--dry-run", action="store_true", help="書き出さず表示だけする")
    parser.add_argument("--resume", action="store_true",
                        help="出力先の .checkpoint.jsonl にある済みの行を飛ばして再開する")
    args = parser.parse_args()

    methods = [m.strip() for m in args.methods.split(",") if m.strip()]
    if "llm" in methods and not args.llm_model:
        parser.error("--methods に llm を含める場合は --llm-model が必要です")

    if args.apps:
        app_paths = [Path(p).expanduser() for p in args.apps]
    else:
        app_paths = scan_apps(args.roots)
    # 場所と名称の順にそろえる。--limit の試行でも偏らないようにする
    app_paths = sorted(app_paths, key=lambda p: (str(p.parent).lower(), p.name.lower()))
    if args.limit:
        app_paths = app_paths[: args.limit]

    dictionary = load_dictionary(args.dictionary) if "dictionary" in methods else {}
    homebrew_index = load_homebrew_index(args.cache_dir) if "homebrew" in methods else {}

    # 全件実行は長くなるため、1件ごとに控えへ追記し、再開できるようにする
    checkpoint = Path(args.out + ".checkpoint.jsonl")
    done = {}
    if args.resume and checkpoint.is_file():
        for line in checkpoint.read_text(encoding="utf-8").splitlines():
            if line.strip():
                row = json.loads(line)
                done[row["実パス"]] = row
        print(f"再開: 済み{len(done)}件を飛ばします", file=sys.stderr)
    rows = []
    total = len(app_paths)
    for index, app_path in enumerate(app_paths, start=1):
        if str(app_path) in done:
            rows.append(done[str(app_path)])
            continue
        ev = read_evidence(app_path)
        desc = describe(ev, methods, dictionary, homebrew_index, args)
        row = {
            "格納場所": ev["location"],
            "アプリ名": ev["name"],
            "分類": desc["分類"],
            "利用目的": desc["利用目的"],
            "主な機能": desc["主な機能"],
            "備考": "",
            "検索キーワード": desc["検索キーワード"],
            "実パス": ev["path"],
            "Bundle ID": ev["bundle_id"],
            "生成手段": desc["生成手段"],
            "出典": desc["出典"],
            "要確認": desc["要確認"],
        }
        rows.append(row)
        if not args.dry_run:
            with checkpoint.open("a", encoding="utf-8") as fh:
                fh.write(json.dumps(row, ensure_ascii=False) + "\n")
        print(f"[{index}/{total}] {ev['name']}: {desc['生成手段']}", file=sys.stderr)

    if args.dry_run:
        print(json.dumps(rows, ensure_ascii=False, indent=2))
        return
    out = Path(args.out)
    if out.suffix == ".json":
        out.write_text(json.dumps(rows, ensure_ascii=False, indent=2), encoding="utf-8")
    else:
        with out.open("w", newline="", encoding="utf-8-sig") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()) if rows else [])
            writer.writeheader()
            writer.writerows(rows)
    print(f"{len(rows)}件を {out} に書き出しました", file=sys.stderr)


if __name__ == "__main__":
    main()
