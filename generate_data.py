#!/usr/bin/env python3
"""説明文の一覧（CSV または Excel）から data.json を作る。

使い方:
    python3 generate_data.py descriptions-draft.csv data.json
    python3 generate_data.py アプリ一覧.xlsx data.json

CSVは describe_apps.py の出力形式、Excelは「アプリ一覧」シート
（なければ先頭のシート）を読み取る。必要な列は「アプリ名」で、
「格納場所」「分類」「利用目的」「主な機能」「備考」
「検索キーワード」「実パス」「Bundle ID」「起動可否」があれば使う。
Excelを読む場合だけ openpyxl が必要である。
"""

import csv
import datetime
import json
import pathlib
import sys

NON_APP_SUFFIXES = (".prefPane", ".bundle", ".zip", ".dmg", ".pkg", ".jar")


def read_rows(path):
    if path.suffix.lower() == ".csv":
        with path.open(newline="", encoding="utf-8-sig") as fh:
            return list(csv.DictReader(fh))
    import openpyxl  # Excelの場合だけ必要

    wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
    ws = wb["アプリ一覧"] if "アプリ一覧" in wb.sheetnames else wb.worksheets[0]
    rows = list(ws.iter_rows(values_only=True))
    header = [str(h).strip() if h is not None else "" for h in rows[0]]
    return [
        {header[i]: ("" if v is None else str(v).strip()) for i, v in enumerate(row)}
        for row in rows[1:]
    ]


def guess_path(loc, name):
    base = loc or "/Applications"
    if name.endswith(NON_APP_SUFFIXES) or name.endswith(".app"):
        return f"{base}/{name}"
    return f"{base}/{name}.app"


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    source = pathlib.Path(sys.argv[1])
    out = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else pathlib.Path("data.json")
    edits_path = None
    if "--edits" in sys.argv:
        edits_path = pathlib.Path(sys.argv[sys.argv.index("--edits") + 1])
    else:
        # 検索アプリケーションが記録した edits.json があれば重ねる。
        # アプリは ~/Library/Application Support/app-purpose-search/ に
        # 記録するため、出力先・元ファイルの隣だけでなく、そこも見る。
        candidates = (
            out.parent / "edits.json",
            source.parent / "edits.json",
            pathlib.Path.home()
            / "Library/Application Support/app-purpose-search/edits.json",
        )
        for candidate in candidates:
            if candidate.is_file():
                edits_path = candidate
                break

    apps = []
    for row in read_rows(source):
        name = (row.get("アプリ名") or "").strip()
        if not name:
            continue
        loc = (row.get("格納場所") or "").strip()
        path = (row.get("実パス") or "").strip() or guess_path(loc, name)
        launch_col = (row.get("起動可否") or "").strip()
        if launch_col in ("可", "○", "yes", "Yes", "true", "True"):
            launch = True
        elif launch_col in ("不可", "×", "no", "No", "false", "False"):
            launch = False
        else:
            launch = path.endswith(".app")
        apps.append({
            "g": loc,
            "n": name,
            "c": (row.get("分類") or "").strip(),
            "p": (row.get("利用目的") or "").strip(),
            "f": (row.get("主な機能") or "").strip(),
            "o": (row.get("備考") or "").strip(),
            "k": (row.get("検索キーワード") or "").strip(),
            "path": path,
            "bundleId": (row.get("Bundle ID") or "").strip(),
            "launch": launch,
        })

    applied = 0
    if edits_path and edits_path.is_file():
        edits = json.loads(edits_path.read_text(encoding="utf-8"))
        for edit in edits:
            for app in apps:
                if ((edit.get("path") and app["path"] == edit["path"])
                        or (edit.get("bundleId") and app["bundleId"] == edit["bundleId"])
                        or app["n"] == edit.get("name")):
                    for field in ("c", "p", "f", "o", "k"):
                        if field in edit:
                            app[field] = edit[field]
                    applied += 1
                    break

    data = {
        "generated": datetime.date.today().isoformat(),
        "source": source.name,
        "count": len(apps),
        "apps": apps,
    }
    out.write_text(json.dumps(data, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"{out} に {len(apps)} 件を書きました（元: {source}）")
    if applied:
        print(f"edits.json の編集 {applied} 件を重ねました（{edits_path}）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
