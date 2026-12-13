import Cocoa
import WebKit

// 探して起動
// - 検索データは ~/Library/Application Support/app-purpose-search/data.json を読む
// - データの差し替えだけでは再ビルド不要
// - 検索結果からアプリケーションを起動できる（許可した場所の実在する .app のみ）

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var window: NSWindow!
    var webView: WKWebView!
    let appTitle = "探して起動"
    let frameName = "MainWindow"

    // 起動を許可する場所
    let allowedPrefixes = [
        "/Applications/",
        "/System/Applications/",
        "/System/Library/CoreServices/Applications/",
    ]

    var dataFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("app-purpose-search/data.json")
    }

    var editsFileURL: URL {
        return dataFileURL.deletingLastPathComponent().appendingPathComponent("edits.json")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "launcher")
        if let script = makeDataScript() {
            config.userContentController.addUserScript(script)
        }

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.allowsMagnification = true

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = appTitle
        window.minSize = NSSize(width: 420, height: 400)
        window.contentView = webView

        let hasSavedFrame = UserDefaults.standard.object(forKey: "NSWindow Frame \(frameName)") != nil
        window.setFrameAutosaveName(frameName)
        if !hasSavedFrame { window.center() }

        if let url = Bundle.main.url(forResource: "index", withExtension: "html"),
           let data = try? Data(contentsOf: url) {
            webView.load(data, mimeType: "text/html", characterEncodingName: "utf-8",
                         baseURL: url.deletingLastPathComponent())
        } else {
            webView.loadHTMLString("<p>index.html が見つかりません。</p>", baseURL: nil)
        }

        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    // MARK: - 外部データ

    // data.json を読み、実パスを解決してから検索ページへ渡す
    func makeDataScript() -> WKUserScript? {
        guard let raw = try? Data(contentsOf: dataFileURL),
              let obj = try? JSONSerialization.jsonObject(with: raw),
              var root = obj as? [String: Any],
              let apps = root["apps"] as? [[String: Any]] else {
            return nil
        }
        root["apps"] = resolvePaths(apps)
        root["dataFile"] = dataFileURL.path
        guard let data = try? JSONSerialization.data(withJSONObject: root),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        return WKUserScript(source: "window.__APP_DATA__ = \(json);",
                            injectionTime: .atDocumentStart,
                            forMainFrameOnly: true)
    }

    // 許可した場所にある .app を走査し、名称から実パスを引けるようにする
    func scanApplications() -> [String: [String]] {
        var map: [String: [String]] = [:]
        let roots = [
            "/Applications",
            "/System/Applications",
            "/System/Library/CoreServices/Applications",
        ]
        for root in roots {
            scan(dir: root, depth: 0, into: &map)
        }
        return map
    }

    func scan(dir: String, depth: Int, into map: inout [String: [String]]) {
        guard depth <= 3,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else {
            return
        }
        for name in names {
            let path = dir + "/" + name
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
                  isDir.boolValue else {
                continue
            }
            if name.hasSuffix(".app") {
                let key = String(name.dropLast(4)).lowercased()
                map[key, default: []].append(path)
                // .app の中へは入らない。ただし Xcode の中は例外
                if name == "Xcode.app" {
                    scan(dir: path + "/Contents/Applications", depth: depth + 1, into: &map)
                }
            } else {
                scan(dir: path, depth: depth + 1, into: &map)
            }
        }
    }

    func resolvePaths(_ apps: [[String: Any]]) -> [[String: Any]] {
        let scanned = scanApplications()
        return apps.map { app in
            var app = app
            let hint = app["path"] as? String ?? ""
            if !hint.isEmpty, FileManager.default.fileExists(atPath: hint) {
                app["launch"] = hint.hasSuffix(".app")
                app["displayName"] = finderDisplayName(hint)
                return app
            }
            let name = (app["n"] as? String ?? "").lowercased()
            if let candidates = scanned[name], !candidates.isEmpty {
                let loc = app["g"] as? String ?? ""
                let chosen = candidates.first { $0.hasPrefix(loc) } ?? candidates[0]
                app["path"] = chosen
                app["launch"] = true
                app["displayName"] = finderDisplayName(chosen)
            } else {
                app["path"] = hint
                app["launch"] = false
            }
            return app
        }
    }

    // Finderでの表示名（日本語環境では「ターミナル」など）を得る
    func finderDisplayName(_ path: String) -> String {
        var name = FileManager.default.displayName(atPath: path)
        if name.hasSuffix(".app") {
            name = String(name.dropLast(4))
        }
        return name
    }

    // MARK: - ランチャー

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "launcher",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            return
        }
        if action == "save" {
            saveEdit(body)
            return
        }
        guard let path = body["path"] as? String else {
            return
        }
        guard allowedPrefixes.contains(where: { path.hasPrefix($0) }),
              path.hasSuffix(".app"),
              FileManager.default.fileExists(atPath: path) else {
            showAlert("起動できません",
                      "許可した場所に実在するアプリケーションではありません。\n\(path)")
            return
        }
        let url = URL(fileURLWithPath: path)
        switch action {
        case "launch":
            NSWorkspace.shared.openApplication(at: url,
                                               configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error = error {
                    DispatchQueue.main.async {
                        self.showAlert("起動できませんでした", "\(path)\n\(error.localizedDescription)")
                    }
                }
            }
        case "reveal":
            NSWorkspace.shared.activateFileViewerSelecting([url])
        default:
            break
        }
    }

    // 編集を data.json へ反映し、edits.json にも記録する。
    // 正本（Excel／CSV）から作り直す際は generate_data.py が edits.json を重ねる。
    func saveEdit(_ body: [String: Any]) {
        let fields = ["c", "p", "f", "o", "k"]
        let name = body["name"] as? String ?? ""
        let path = body["path"] as? String ?? ""
        let bundleId = body["bundleId"] as? String ?? ""
        var values: [String: String] = [:]
        for field in fields {
            let value = (body[field] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count > 2000 {
                showAlert("保存できません", "入力が長すぎます（\(field)）。")
                return
            }
            values[field] = value
        }
        guard let raw = try? Data(contentsOf: dataFileURL),
              let obj = try? JSONSerialization.jsonObject(with: raw),
              var root = obj as? [String: Any],
              var apps = root["apps"] as? [[String: Any]] else {
            showAlert("保存できません", "data.json を読めませんでした。")
            return
        }
        guard let index = apps.firstIndex(where: {
            (!path.isEmpty && ($0["path"] as? String) == path)
                || (!bundleId.isEmpty && ($0["bundleId"] as? String) == bundleId)
                || ($0["n"] as? String) == name
        }) else {
            showAlert("保存できません", "対象の行が data.json に見つかりませんでした。\n\(name)")
            return
        }
        for field in fields {
            apps[index][field] = values[field]
        }
        root["apps"] = apps
        root["count"] = apps.count

        // 保存前に控えを残す（同じ日の控えがあれば上書きしない）
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        let backup = dataFileURL.appendingPathExtension("bak-\(formatter.string(from: Date()))")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.copyItem(at: dataFileURL, to: backup)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: root,
                                                     options: [.prettyPrinted, .sortedKeys]) else {
            showAlert("保存できません", "data.json を作れませんでした。")
            return
        }
        do {
            try data.write(to: dataFileURL, options: .atomic)
        } catch {
            showAlert("保存できませんでした", error.localizedDescription)
            return
        }

        // edits.json へ記録する（同じ対象は置き換える）
        var edits: [[String: Any]] = []
        if let editRaw = try? Data(contentsOf: editsFileURL),
           let editObj = try? JSONSerialization.jsonObject(with: editRaw),
           let existing = editObj as? [[String: Any]] {
            edits = existing
        }
        let iso = ISO8601DateFormatter()
        var record: [String: Any] = [
            "name": name, "path": path, "bundleId": bundleId,
            "editedAt": iso.string(from: Date()),
        ]
        for field in fields { record[field] = values[field] }
        edits.removeAll {
            (!path.isEmpty && ($0["path"] as? String) == path)
                || (!bundleId.isEmpty && ($0["bundleId"] as? String) == bundleId)
                || ($0["name"] as? String) == name
        }
        edits.append(record)
        if let editData = try? JSONSerialization.data(withJSONObject: edits,
                                                      options: [.prettyPrinted, .sortedKeys]) {
            try? editData.write(to: editsFileURL, options: .atomic)
        }
        webView.evaluateJavaScript("window.__editSaved && window.__editSaved()",
                                   completionHandler: nil)
    }

    func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - 画面まわり（従来のキットと同じ）

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let scheme = url.scheme, scheme == "http" || scheme == "https" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    @objc func zoomIn(_ sender: Any?) { webView.pageZoom = min(webView.pageZoom + 0.1, 3.0) }
    @objc func zoomOut(_ sender: Any?) { webView.pageZoom = max(webView.pageZoom - 0.1, 0.5) }
    @objc func zoomReset(_ sender: Any?) { webView.pageZoom = 1.0 }

    @objc func focusSearch(_ sender: Any?) {
        webView.evaluateJavaScript("var q=document.getElementById('q'); if(q){q.focus(); q.select();}",
                                   completionHandler: nil)
    }

    // データファイルを読み直す（Command+R）
    @objc func reloadData(_ sender: Any?) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        if let script = makeDataScript() {
            controller.addUserScript(script)
        }
        webView.reload()
    }

    func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "\(appTitle)を隠す",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "\(appTitle)を終了",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "編集")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        let find = NSMenuItem(title: "検索欄へ移動", action: #selector(focusSearch(_:)), keyEquivalent: "f")
        find.target = self
        editMenu.addItem(find)
        let reload = NSMenuItem(title: "データファイルを読み直す",
                                action: #selector(reloadData(_:)), keyEquivalent: "r")
        reload.target = self
        editMenu.addItem(reload)

        let viewItem = NSMenuItem()
        mainMenu.addItem(viewItem)
        let viewMenu = NSMenu(title: "表示")
        viewItem.submenu = viewMenu
        let zi = NSMenuItem(title: "拡大", action: #selector(zoomIn(_:)), keyEquivalent: "+")
        let zo = NSMenuItem(title: "縮小", action: #selector(zoomOut(_:)), keyEquivalent: "-")
        let zr = NSMenuItem(title: "実際のサイズ", action: #selector(zoomReset(_:)), keyEquivalent: "0")
        [zi, zo, zr].forEach { $0.target = self; viewMenu.addItem($0) }

        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "ウィンドウ")
        winItem.submenu = winMenu
        winMenu.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = winMenu
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
