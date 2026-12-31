import Cocoa
import WebKit

// 探してドン
// - 検索データは ~/Library/Application Support/app-purpose-search/data.json を読む
// - データがなければ、初回案内から自分の一覧を作れる
//   （共通辞書、App Store、Homebrew Cask、アプリケーション自身の宣言）
// - 検索結果からアプリケーションを起動できる（許可した場所の実在する .app のみ）

let appVersion = "0.3.2"

// MARK: - 更新チェック

enum UpdateSettingKey {
    static let checkAtLaunch = "checkUpdatesAtLaunch"
    static let skippedVersion = "skippedUpdateVersion"
}

struct UpdateInfo {
    let version: String
    let pageURL: URL
}

enum UpdateChecker {
    static let releasesAPI = URL(string:
        "https://api.github.com/repos/ihsorihemuk52967828/sagashite-don/releases/latest")!
    static let releasesPage = URL(string:
        "https://github.com/ihsorihemuk52967828/sagashite-don/releases")!

    static var enabledAtLaunch: Bool {
        UserDefaults.standard.object(forKey: UpdateSettingKey.checkAtLaunch) as? Bool ?? true
    }

    static func parts(_ version: String) -> [Int] {
        version.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: ".")
            .map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // GitHub Releases の最新版を確認する。失敗したら nil（作業は止めない）。
    // 送るのは版の問い合わせだけで、一覧の内容は送らない。
    static func fetchLatest(completion: @escaping (UpdateInfo?) -> Void) {
        var request = URLRequest(url: releasesAPI)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("sagashite-don/\(appVersion)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            var info: UpdateInfo? = nil
            if let data = data,
               (response as? HTTPURLResponse)?.statusCode == 200,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tag = object["tag_name"] as? String {
                let page = (object["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPage
                info = UpdateInfo(version: tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                                  pageURL: page)
            }
            DispatchQueue.main.async { completion(info) }
        }.resume()
    }
}

struct Evidence {
    var name: String
    var bundleId: String
    var category: String
    var schemes: [String]
    var extensions: [String]
    var path: String
    var location: String
}

struct Description {
    var category = ""
    var purpose = ""
    var functions = ""
    var keywords = ""
    var note = ""
}

let categoryJA: [String: String] = [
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
]

let schemeHints: [String: String] = [
    "http": "ウェブブラウザ", "https": "ウェブブラウザ",
    "mailto": "メール", "tel": "電話", "sms": "メッセージ",
    "imessage": "メッセージ", "tg": "メッセージ（Telegram）",
    "spotify": "音楽再生", "ssh": "SSH接続", "ftp": "FTP",
    "sftp": "SFTP", "git": "Git", "vscode": "コード編集",
    "obsidian": "ノート", "zotero": "文献管理",
    "things": "タスク管理", "omnifocus": "タスク管理",
]

let extHints: [String: String] = [
    "pdf": "PDF閲覧・編集", "md": "Markdown編集",
    "markdown": "Markdown編集", "docx": "文書作成",
    "xlsx": "表計算", "pptx": "プレゼンテーション",
    "png": "画像編集・閲覧", "jpg": "画像編集・閲覧",
    "jpeg": "画像編集・閲覧", "mp4": "動画再生・編集",
    "mov": "動画再生・編集", "mp3": "音楽再生・編集",
    "wav": "音声編集", "zip": "圧縮・展開", "epub": "電子書籍",
    "py": "プログラミング", "swift": "プログラミング",
    "js": "プログラミング", "html": "ウェブ制作",
    "csv": "表データ", "ics": "カレンダー", "vcf": "連絡先",
]

func scanRoots() -> [String] {
    return [
        "/Applications",
        "/System/Applications",
        "/System/Library/CoreServices/Applications",
        NSHomeDirectory() + "/Applications",
    ]
}

// ルート以下を走査して .app のパス一覧を返す（describe_apps.py と同じ範囲）
func scanAppPaths() -> [String] {
    var found: [String] = []
    var seen = Set<String>()
    func walk(_ dir: String, _ depth: Int) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for name in names.sorted() {
            let path = dir + "/" + name
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
                  isDir.boolValue else { continue }
            if name.hasSuffix(".app") {
                if seen.insert(path).inserted { found.append(path) }
                // .app の中へは入らない。ただし Xcode の中は例外
                let inner = path + "/Contents/Applications"
                if FileManager.default.fileExists(atPath: inner) {
                    walk(inner, depth + 1)
                }
            } else if depth < 3 && !name.hasPrefix(".") {
                walk(path, depth + 1)
            }
        }
    }
    for root in scanRoots() { walk(root, 0) }
    return found.sorted { $0.lowercased() < $1.lowercased() }
}

func readEvidence(_ appPath: String) -> Evidence {
    var info: [String: Any] = [:]
    let plistPath = appPath + "/Contents/Info.plist"
    if let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any] {
        info = dict
    }
    var schemes: [String] = []
    for urlType in info["CFBundleURLTypes"] as? [[String: Any]] ?? [] {
        schemes += urlType["CFBundleURLSchemes"] as? [String] ?? []
    }
    var extensions: [String] = []
    for docType in info["CFBundleDocumentTypes"] as? [[String: Any]] ?? [] {
        extensions += docType["CFBundleTypeExtensions"] as? [String] ?? []
    }
    let fallbackName = ((appPath as NSString).lastPathComponent as NSString)
        .deletingPathExtension
    return Evidence(
        name: (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String) ?? fallbackName,
        bundleId: info["CFBundleIdentifier"] as? String ?? "",
        category: info["LSApplicationCategoryType"] as? String ?? "",
        schemes: Array(Set(schemes.map { $0.lowercased() })).sorted(),
        extensions: Array(Set(extensions.map { $0.lowercased() }
            .filter { $0 != "*" })).sorted(),
        path: appPath,
        location: (appPath as NSString).deletingLastPathComponent
    )
}

func loadDictionary() -> [String: [String: String]] {
    guard let url = Bundle.main.url(forResource: "common-apps", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let obj = try? JSONSerialization.jsonObject(with: data),
          let dict = obj as? [String: [String: String]] else {
        return [:]
    }
    var lowered: [String: [String: String]] = [:]
    for (key, value) in dict { lowered[key.lowercased()] = value }
    return lowered
}

func dictionaryDescription(_ ev: Evidence,
                           _ dictionary: [String: [String: String]]) -> Description? {
    guard let entry = dictionary[ev.bundleId.lowercased()]
        ?? dictionary[ev.name.lowercased()] else { return nil }
    return Description(
        category: entry["分類"] ?? "",
        purpose: entry["利用目的"] ?? "",
        functions: entry["主な機能"] ?? "",
        keywords: entry["検索キーワード"] ?? "",
        note: ""
    )
}

func ruleDescription(_ ev: Evidence) -> Description {
    var hints: [String] = []
    if let ja = categoryJA[ev.category] { hints.append(ja) }
    for scheme in ev.schemes {
        if let hint = schemeHints[scheme], !hints.contains(hint) { hints.append(hint) }
    }
    for ext in ev.extensions {
        if let hint = extHints[ext], !hints.contains(hint) { hints.append(hint) }
    }
    let purpose = hints.isEmpty
        ? "用途不明（宣言に手がかりなし）"
        : hints.joined(separator: "、") + "関係のアプリケーション（宣言からの推定）"
    var functions: [String] = []
    if !ev.extensions.isEmpty {
        functions.append("開けるファイル: " + ev.extensions.prefix(12).joined(separator: ", "))
    }
    if !ev.schemes.isEmpty {
        functions.append("URLスキーム: " + ev.schemes.prefix(8).joined(separator: ", "))
    }
    return Description(
        category: categoryJA[ev.category] ?? "",
        purpose: purpose,
        functions: functions.joined(separator: "／"),
        keywords: hints.joined(separator: " "),
        note: "要確認・出典: アプリケーション自身の宣言"
    )
}

// App Store の説明文を Bundle ID で引く（まとめて問い合わせる）
func fetchAppStoreDescriptions(bundleIds: [String]) async -> [String: Description] {
    var result: [String: Description] = [:]
    let ids = Array(Set(bundleIds.filter { !$0.isEmpty }))
    let batchSize = 40
    var index = 0
    while index < ids.count {
        if Task.isCancelled { break }
        let batch = Array(ids[index..<min(index + batchSize, ids.count)])
        index += batchSize
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "bundleId", value: batch.joined(separator: ",")),
            URLQueryItem(name: "country", value: "JP"),
            URLQueryItem(name: "entity", value: "macSoftware"),
        ]
        guard let url = components.url else { continue }
        var request = URLRequest(url: url)
        request.setValue("sagashite-don/\(appVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any],
              let items = root["results"] as? [[String: Any]] else {
            continue
        }
        for item in items {
            guard let bundleId = item["bundleId"] as? String else { continue }
            let description = (item["description"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let firstLines = description.split(separator: "\n").prefix(3)
                .joined(separator: " ")
            result[bundleId.lowercased()] = Description(
                category: item["primaryGenreName"] as? String ?? "",
                purpose: String(firstLines.prefix(300)),
                functions: "",
                keywords: "",
                note: "要確認・出典: App Store"
            )
        }
    }
    return result
}

// Homebrew Cask の説明文をアプリケーション名で引く
func fetchHomebrewDescriptions() async -> [String: Description] {
    var result: [String: Description] = [:]
    guard let url = URL(string: "https://formulae.brew.sh/api/cask.json") else {
        return result
    }
    var request = URLRequest(url: url)
    request.setValue("sagashite-don/\(appVersion)", forHTTPHeaderField: "User-Agent")
    request.timeoutInterval = 60
    guard let (data, _) = try? await URLSession.shared.data(for: request),
          let obj = try? JSONSerialization.jsonObject(with: data),
          let casks = obj as? [[String: Any]] else {
        return result
    }
    for cask in casks {
        guard let desc = cask["desc"] as? String, !desc.isEmpty else { continue }
        var names: [String] = []
        for name in cask["name"] as? [String] ?? [] { names.append(name.lowercased()) }
        for artifact in cask["artifacts"] as? [[String: Any]] ?? [] {
            if let app = artifact["app"] as? String {
                names.append(((app as NSString).lastPathComponent as NSString)
                    .deletingPathExtension.lowercased())
            } else if let apps = artifact["app"] as? [Any] {
                for entry in apps {
                    if let app = entry as? String {
                        names.append(((app as NSString).lastPathComponent as NSString)
                            .deletingPathExtension.lowercased())
                    } else if let dict = entry as? [String: Any],
                              let target = dict["target"] as? String {
                        names.append(((target as NSString).lastPathComponent as NSString)
                            .deletingPathExtension.lowercased())
                    }
                }
            }
        }
        let description = Description(
            category: "", purpose: desc, functions: "", keywords: "",
            note: "要確認・出典: Homebrew Cask")
        for name in names where result[name] == nil {
            result[name] = description
        }
    }
    return result
}

// 文字列だけを渡す場合（進捗の表示など）も変換できるようにする。
// fragmentsAllowed がないと、文字列の変換で例外が出て落ちる。
func jsonText(_ obj: Any) -> String {
    guard let data = try? JSONSerialization.data(
              withJSONObject: obj, options: [.fragmentsAllowed]),
          let text = String(data: data, encoding: .utf8) else {
        return "null"
    }
    return text
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate,
                         WKScriptMessageHandler, WKUIDelegate {
    var window: NSWindow!
    var webView: WKWebView!
    let appTitle = "探してドン"
    let frameName = "MainWindow"
    var setupTask: Task<Void, Never>?
    var setupResult: [String: Any]?
    var settingsWindow: NSWindow?
    var updateCheckbox: NSButton!
    var updateStatusLabel: NSTextField!

    var allowedPrefixes: [String] {
        scanRoots().map { $0 + "/" }
    }

    var dataDirURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        return base.appendingPathComponent("app-purpose-search")
    }
    var dataFileURL: URL { dataDirURL.appendingPathComponent("data.json") }
    var editsFileURL: URL { dataDirURL.appendingPathComponent("edits.json") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "launcher")
        config.userContentController.addUserScript(makeDataScript())

        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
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

        let hasSavedFrame = UserDefaults.standard
            .object(forKey: "NSWindow Frame \(frameName)") != nil
        window.setFrameAutosaveName(frameName)
        if !hasSavedFrame { window.center() }

        loadPage()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(webView)
        NSApp.activate(ignoringOtherApps: true)

        if UpdateChecker.enabledAtLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.checkForUpdates(manual: false)
            }
        }
    }

    func loadPage() {
        if let url = Bundle.main.url(forResource: "index", withExtension: "html"),
           let data = try? Data(contentsOf: url) {
            webView.load(data, mimeType: "text/html", characterEncodingName: "utf-8",
                         baseURL: url.deletingLastPathComponent())
        } else {
            webView.loadHTMLString("<p>index.html が見つかりません。</p>", baseURL: nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return settingsWindow?.isVisible != true
    }

    // MARK: - 設定と更新チェック

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            buildSettingsWindow()
        }
        refreshSettingsControls()
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildSettingsWindow() {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 220),
                           styleMask: [.titled, .closable],
                           backing: .buffered, defer: false)
        win.title = "探してドンの設定"
        win.isReleasedWhenClosed = false

        let heading = NSTextField(labelWithString: "新しい版の確認")
        heading.font = .boldSystemFont(ofSize: 13)
        updateCheckbox = NSButton(checkboxWithTitle: "起動時に新しい版を確認する",
                                  target: self, action: #selector(updateCheckboxChanged(_:)))
        let checkNowButton = NSButton(title: "いま確認する",
                                      target: self, action: #selector(checkNow(_:)))
        updateStatusLabel = NSTextField(wrappingLabelWithString: "")
        updateStatusLabel.font = .systemFont(ofSize: 12)
        updateStatusLabel.textColor = .secondaryLabelColor
        let note = NSTextField(wrappingLabelWithString:
            "新しい版の確認では、GitHubへ版の情報だけを問い合わせます。" +
            "自分の一覧の内容は送られません。新しい版があっても自動では置き換えません。")
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [heading, updateCheckbox, checkNowButton,
                                        updateStatusLabel, note])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor),
            updateStatusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
            note.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -40),
        ])
        win.contentView = content
        settingsWindow = win
    }

    private func refreshSettingsControls() {
        updateCheckbox.state = UpdateChecker.enabledAtLaunch ? .on : .off
        updateStatusLabel.stringValue = "現在の版：\(appVersion)"
    }

    @objc func updateCheckboxChanged(_ sender: Any?) {
        UserDefaults.standard.set(updateCheckbox.state == .on,
                                  forKey: UpdateSettingKey.checkAtLaunch)
    }

    @objc func checkNow(_ sender: Any?) {
        updateStatusLabel.stringValue = "新しい版を確認しています…"
        checkForUpdates(manual: true)
    }

    @objc func checkForUpdatesMenu(_ sender: Any?) {
        checkForUpdates(manual: true)
    }

    func checkForUpdates(manual: Bool) {
        UpdateChecker.fetchLatest { [weak self] info in
            guard let self = self else { return }
            guard let info = info else {
                if manual {
                    self.showUpdateMessage("新しい版を確認できませんでした",
                        informative: "インターネットに接続できないか、配布ページに届きませんでした。作業はそのまま続けられます。")
                }
                return
            }
            if UpdateChecker.isNewer(info.version, than: appVersion) {
                let skipped = UserDefaults.standard
                    .string(forKey: UpdateSettingKey.skippedVersion)
                if manual || skipped != info.version {
                    self.showUpdateAvailable(info)
                }
            } else if manual {
                self.showUpdateMessage("新しい版はありません",
                    informative: "現在の版（\(appVersion)）が最新です。")
            }
            if manual {
                self.updateStatusLabel?.stringValue =
                    "現在の版：\(appVersion)／配布中の最新版：\(info.version)"
            }
        }
    }

    private func showUpdateAvailable(_ info: UpdateInfo) {
        let alert = NSAlert()
        alert.messageText = "探してドンの新しい版 \(info.version) があります"
        alert.informativeText = "現在の版は \(appVersion) です。配布ページから新しい版をダウンロードして、Applicationsフォルダの「探してドン.app」と置き換えてください。自分の一覧はそのまま残ります。自動では置き換えません。"
        alert.addButton(withTitle: "配布ページを開く")
        alert.addButton(withTitle: "あとで")
        alert.addButton(withTitle: "この版は知らせない")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(info.pageURL)
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(info.version, forKey: UpdateSettingKey.skippedVersion)
        default:
            break
        }
    }

    private func showUpdateMessage(_ message: String, informative: String) {
        if settingsWindow?.isVisible == true {
            updateStatusLabel.stringValue = informative
            return
        }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = informative
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - データの受け渡し

    func makeDataScript() -> WKUserScript {
        var root: [String: Any]? = nil
        if let raw = try? Data(contentsOf: dataFileURL),
           let obj = try? JSONSerialization.jsonObject(with: raw),
           var parsed = obj as? [String: Any],
           let apps = parsed["apps"] as? [[String: Any]] {
            parsed["apps"] = resolvePaths(apps)
            parsed["dataFile"] = dataFileURL.path
            root = parsed
        }
        let info: [String: Any] = [
            "version": appVersion,
            "hasData": root != nil,
            "dataFile": dataFileURL.path,
        ]
        var source = "window.__APP_INFO__ = \(jsonString(info));\n"
        source += "window.__APP_DATA__ = \(root.map { jsonString($0) } ?? "null");\n"
        if let result = setupResult {
            source += "window.__SETUP_RESULT__ = \(jsonString(result));\n"
            setupResult = nil
        }
        return WKUserScript(source: source, injectionTime: .atDocumentStart,
                            forMainFrameOnly: true)
    }

    func jsonString(_ obj: Any) -> String {
        return jsonText(obj)
    }

    func scanApplications() -> [String: [String]] {
        var map: [String: [String]] = [:]
        for path in scanAppPaths() {
            let name = ((path as NSString).lastPathComponent as NSString)
                .deletingPathExtension.lowercased()
            map[name, default: []].append(path)
        }
        return map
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

    func finderDisplayName(_ path: String) -> String {
        var name = FileManager.default.displayName(atPath: path)
        if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
        return name
    }

    // MARK: - 初回案内（一覧の作成）

    func startSetup(useAppStore: Bool, useHomebrew: Bool) {
        guard setupTask == nil else { return }
        setupTask = Task { [weak self] in
            guard let self else { return }
            await self.runSetup(useAppStore: useAppStore, useHomebrew: useHomebrew)
            await MainActor.run { self.setupTask = nil }
        }
    }

    func reportProgress(_ done: Int, _ total: Int, _ label: String) {
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript(
                "window.__setupProgress && window.__setupProgress(\(done), \(total), \(self.jsonString(label)))",
                completionHandler: nil)
        }
    }

    func reportSetupFailure(_ message: String) {
        DispatchQueue.main.async {
            self.webView.evaluateJavaScript(
                "window.__setupFailed && window.__setupFailed(\(self.jsonString(message)))",
                completionHandler: nil)
        }
    }

    func runSetup(useAppStore: Bool, useHomebrew: Bool) async {
        reportProgress(0, 1, "アプリケーションを調べています")
        let paths = scanAppPaths()
        let evidences = paths.map { readEvidence($0) }
        let dictionary = loadDictionary()

        var descriptions: [String: Description] = [:]  // path -> 説明
        var needExternal: [Evidence] = []
        for ev in evidences {
            if let desc = dictionaryDescription(ev, dictionary) {
                descriptions[ev.path] = desc
            } else {
                needExternal.append(ev)
            }
        }

        if useAppStore && !needExternal.isEmpty {
            reportProgress(0, needExternal.count, "App Storeの説明文を調べています（通信のため、しばらくかかる場合があります）")
            let found = await fetchAppStoreDescriptions(
                bundleIds: needExternal.map { $0.bundleId })
            for ev in needExternal {
                if let desc = found[ev.bundleId.lowercased()] {
                    descriptions[ev.path] = desc
                }
            }
        }
        if Task.isCancelled {
            reportSetupFailure("中止しました。一覧はまだ作られていません。")
            return
        }
        let stillNeed = needExternal.filter { descriptions[$0.path] == nil }
        if useHomebrew && !stillNeed.isEmpty {
            reportProgress(0, stillNeed.count, "Homebrew Caskの説明文を調べています（通信のため、しばらくかかる場合があります）")
            let found = await fetchHomebrewDescriptions()
            for ev in stillNeed {
                let key = ((ev.path as NSString).lastPathComponent as NSString)
                    .deletingPathExtension.lowercased()
                if let desc = found[key] ?? found[ev.name.lowercased()] {
                    descriptions[ev.path] = desc
                }
            }
        }
        if Task.isCancelled {
            reportSetupFailure("中止しました。一覧はまだ作られていません。")
            return
        }

        var apps: [[String: Any]] = []
        var needCheck = 0
        for (index, ev) in evidences.enumerated() {
            if index % 10 == 0 {
                if Task.isCancelled {
                    reportSetupFailure("中止しました。一覧はまだ作られていません。今の一覧はそのままです。")
                    return
                }
                reportProgress(index, evidences.count, "一覧を作っています")
            }
            let desc = descriptions[ev.path] ?? ruleDescription(ev)
            if desc.note.contains("要確認") { needCheck += 1 }
            apps.append([
                "g": ev.location, "n": ev.name, "c": desc.category,
                "p": desc.purpose, "f": desc.functions, "o": desc.note,
                "k": desc.keywords, "path": ev.path,
                "bundleId": ev.bundleId, "launch": true,
            ])
        }
        apps.sort {
            (($0["n"] as? String) ?? "").localizedCompare(($1["n"] as? String) ?? "")
                == .orderedAscending
        }

        // アプリ内で編集した分（edits.json）は作り直しても重ねる
        var appliedEdits = 0
        if let raw = try? Data(contentsOf: editsFileURL),
           let obj = try? JSONSerialization.jsonObject(with: raw),
           let edits = obj as? [[String: Any]] {
            for edit in edits {
                guard let index = apps.firstIndex(where: {
                    let path = edit["path"] as? String ?? ""
                    let bundleId = edit["bundleId"] as? String ?? ""
                    return (!path.isEmpty && ($0["path"] as? String) == path)
                        || (!bundleId.isEmpty && ($0["bundleId"] as? String) == bundleId)
                        || ($0["n"] as? String) == (edit["name"] as? String)
                }) else { continue }
                for field in ["c", "p", "f", "o", "k"] {
                    if let value = edit[field] as? String {
                        apps[index][field] = value
                    }
                }
                appliedEdits += 1
            }
        }

        if Task.isCancelled {
            reportSetupFailure("中止しました。一覧はまだ作られていません。今の一覧はそのままです。")
            return
        }
        reportProgress(evidences.count, evidences.count, "一覧を保存しています")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let root: [String: Any] = [
            "generated": formatter.string(from: Date()),
            "source": "探してドンで作成",
            "count": apps.count,
            "apps": apps,
        ]
        do {
            try FileManager.default.createDirectory(
                at: dataDirURL, withIntermediateDirectories: true)
            backupDataFile()
            let data = try JSONSerialization.data(
                withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: dataFileURL, options: .atomic)
        } catch {
            reportSetupFailure("一覧を保存できませんでした。\(error.localizedDescription)")
            return
        }
        await MainActor.run {
            self.setupResult = [
                "count": apps.count, "needCheck": needCheck,
                "appliedEdits": appliedEdits,
            ]
            self.reloadData(nil)
        }
    }

    func backupDataFile() {
        guard FileManager.default.fileExists(atPath: dataFileURL.path) else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let backup = dataFileURL
            .appendingPathExtension("bak-\(formatter.string(from: Date()))")
        try? FileManager.default.copyItem(at: dataFileURL, to: backup)
    }

    func useSampleData() {
        if let raw = try? Data(contentsOf: dataFileURL),
           let obj = try? JSONSerialization.jsonObject(with: raw),
           let root = obj as? [String: Any],
           root["sample"] as? Bool != true {
            showAlert("見本は使えません",
                      "すでに自分の一覧があります。見本で置き換えることはしません。")
            return
        }
        guard let url = Bundle.main.url(forResource: "sample-data", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            showAlert("見本が見つかりません", "sample-data.json が同梱されていません。")
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: dataDirURL, withIntermediateDirectories: true)
            backupDataFile()
            try data.write(to: dataFileURL, options: .atomic)
        } catch {
            showAlert("見本を保存できませんでした", error.localizedDescription)
            return
        }
        reloadData(nil)
    }

    // MARK: - 画面からの操作

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "launcher",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            return
        }
        switch action {
        case "save":
            saveEdit(body)
            return
        case "setup":
            startSetup(useAppStore: body["useAppStore"] as? Bool ?? false,
                       useHomebrew: body["useHomebrew"] as? Bool ?? false)
            return
        case "cancelSetup":
            setupTask?.cancel()
            return
        case "sample":
            useSampleData()
            return
        default:
            break
        }
        guard let path = body["path"] as? String else { return }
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
            NSWorkspace.shared.openApplication(
                at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error = error {
                    DispatchQueue.main.async {
                        self.showAlert("起動できませんでした",
                                       "\(path)\n\(error.localizedDescription)")
                    }
                }
            }
        case "reveal":
            NSWorkspace.shared.activateFileViewerSelecting([url])
        default:
            break
        }
    }

    // 編集を data.json へ反映し、edits.json にも記録する
    func saveEdit(_ body: [String: Any]) {
        let fields = ["c", "p", "f", "o", "k"]
        let name = body["name"] as? String ?? ""
        let path = body["path"] as? String ?? ""
        let bundleId = body["bundleId"] as? String ?? ""
        var values: [String: String] = [:]
        for field in fields {
            let value = (body[field] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if value.count > 2000 {
                showAlert("保存できません", "入力が長すぎます（\(field)）。")
                return
            }
            values[field] = value
        }
        // 編集して保存した行は、確認済みとして「要確認」の印を外す。
        // 備考の出典は残す。
        if let note = values["o"], note.contains("要確認") {
            var confirmed = note
                .replacingOccurrences(of: "要確認・", with: "")
                .replacingOccurrences(of: "。要確認", with: "。")
                .replacingOccurrences(of: "要確認", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !confirmed.contains("確認済み") {
                confirmed += confirmed.isEmpty ? "編集で確認済み" : "（編集で確認済み）"
            }
            values["o"] = confirmed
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
            showAlert("保存できません",
                      "対象の行が data.json に見つかりませんでした。\n\(name)")
            return
        }
        for field in fields { apps[index][field] = values[field] }
        root["apps"] = apps
        root["count"] = apps.count

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        let backup = dataFileURL
            .appendingPathExtension("bak-\(formatter.string(from: Date()))")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.copyItem(at: dataFileURL, to: backup)
        }
        guard let data = try? JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else {
            showAlert("保存できません", "data.json を作れませんでした。")
            return
        }
        do {
            try data.write(to: dataFileURL, options: .atomic)
        } catch {
            showAlert("保存できませんでした", error.localizedDescription)
            return
        }

        var edits: [[String: Any]] = []
        if let editRaw = try? Data(contentsOf: editsFileURL),
           let editObj = try? JSONSerialization.jsonObject(with: editRaw),
           let existing = editObj as? [[String: Any]] {
            edits = existing
        }
        var record: [String: Any] = [
            "name": name, "path": path, "bundleId": bundleId,
            "editedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        for field in fields { record[field] = values[field] }
        edits.removeAll {
            (!path.isEmpty && ($0["path"] as? String) == path)
                || (!bundleId.isEmpty && ($0["bundleId"] as? String) == bundleId)
                || ($0["name"] as? String) == name
        }
        edits.append(record)
        if let editData = try? JSONSerialization.data(
            withJSONObject: edits, options: [.prettyPrinted, .sortedKeys]) {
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

    // MARK: - 画面まわり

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

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        showAlert(appTitle, message)
        completionHandler()
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = appTitle
        alert.informativeText = message
        alert.addButton(withTitle: "はい")
        alert.addButton(withTitle: "いいえ")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    @objc func zoomIn(_ sender: Any?) { webView.pageZoom = min(webView.pageZoom + 0.1, 3.0) }
    @objc func zoomOut(_ sender: Any?) { webView.pageZoom = max(webView.pageZoom - 0.1, 0.5) }
    @objc func zoomReset(_ sender: Any?) { webView.pageZoom = 1.0 }

    @objc func focusSearch(_ sender: Any?) {
        webView.evaluateJavaScript(
            "var q=document.getElementById('q'); if(q){q.focus(); q.select();}",
            completionHandler: nil)
    }

    @objc func showSetup(_ sender: Any?) {
        webView.evaluateJavaScript(
            "window.__showSetup && window.__showSetup()",
            completionHandler: nil)
    }

    @objc func revealDataFile(_ sender: Any?) {
        if FileManager.default.fileExists(atPath: dataFileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([dataFileURL])
        } else {
            NSWorkspace.shared.open(dataDirURL)
        }
    }

    // データファイルを読み直す（Command+R）
    @objc func reloadData(_ sender: Any?) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(makeDataScript())
        // ページはデータから読み込んでいるため、reload() では読み直されない
        loadPage()
    }

    func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        let about = NSMenuItem(title: "\(appTitle)について（\(appVersion)）",
                               action: #selector(NSApplication
                                   .orderFrontStandardAboutPanel(_:)),
                               keyEquivalent: "")
        appMenu.addItem(about)
        appMenu.addItem(NSMenuItem.separator())
        let settings = NSMenuItem(title: "設定…",
                                  action: #selector(showSettings(_:)),
                                  keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        let check = NSMenuItem(title: "新しい版を確認…",
                               action: #selector(checkForUpdatesMenu(_:)),
                               keyEquivalent: "")
        check.target = self
        appMenu.addItem(check)
        appMenu.addItem(NSMenuItem.separator())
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
        editMenu.addItem(withTitle: "すべてを選択",
                         action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        let find = NSMenuItem(title: "検索欄へ移動",
                              action: #selector(focusSearch(_:)), keyEquivalent: "f")
        find.target = self
        editMenu.addItem(find)

        let dataItem = NSMenuItem()
        mainMenu.addItem(dataItem)
        let dataMenu = NSMenu(title: "一覧")
        dataItem.submenu = dataMenu
        let setup = NSMenuItem(title: "自分の一覧を作る／作り直す",
                               action: #selector(showSetup(_:)), keyEquivalent: "")
        setup.target = self
        dataMenu.addItem(setup)
        let reload = NSMenuItem(title: "データファイルを読み直す",
                                action: #selector(reloadData(_:)), keyEquivalent: "r")
        reload.target = self
        dataMenu.addItem(reload)
        let reveal = NSMenuItem(title: "データファイルの場所を開く",
                                action: #selector(revealDataFile(_:)), keyEquivalent: "")
        reveal.target = self
        dataMenu.addItem(reveal)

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
        winMenu.addItem(withTitle: "しまう",
                        action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "閉じる",
                        action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = winMenu
    }
}

// 自己点検（画面を開かずに走査と説明文作成だけを確かめる）
func runSelfTest(network: Bool) {
    let paths = scanAppPaths()
    let evidences = paths.map { readEvidence($0) }
    let dictionary = loadDictionary()
    var fromDictionary = 0
    var needExternal: [Evidence] = []
    for ev in evidences {
        if dictionaryDescription(ev, dictionary) != nil {
            fromDictionary += 1
        } else {
            needExternal.append(ev)
        }
    }
    print("進捗表示の文字列変換: \(jsonText("アプリケーションを調べています"))")
    print("走査: \(evidences.count) 件、共通辞書: \(fromDictionary) 件、辞書にないもの: \(needExternal.count) 件")
    let sample = evidences.prefix(3).map { "\($0.name) [\($0.bundleId)] \($0.path)" }
    for line in sample { print("  例: \(line)") }
    if network {
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            let appStore = await fetchAppStoreDescriptions(
                bundleIds: needExternal.map { $0.bundleId })
            print("App Storeで見つかったもの: \(appStore.count) 件")
            let homebrew = await fetchHomebrewDescriptions()
            var matched = 0
            for ev in needExternal {
                let key = ((ev.path as NSString).lastPathComponent as NSString)
                    .deletingPathExtension.lowercased()
                if homebrew[key] != nil || homebrew[ev.name.lowercased()] != nil {
                    matched += 1
                }
            }
            print("Homebrew Caskで見つかったもの（辞書にないものの中）: \(matched) 件")
            semaphore.signal()
        }
        semaphore.wait()
    }
}

let arguments = CommandLine.arguments
if arguments.contains("--version") {
    print("探してドン \(appVersion)")
    exit(0)
}
if arguments.contains("--self-test") {
    runSelfTest(network: arguments.contains("--network"))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
