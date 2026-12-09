import AppKit

struct Session: Decodable {
    let id: String
    let title: String
    let projectName: String?
    let latestContextTokens: Int?
    let latestContextPercent: Double?
    let contextWindow: Int?
    let latestTurnInputTokens: Int?
    let latestTurnCachedInputTokens: Int?
    let latestTurnTotalTokens: Int?
    let sessionInputTokens: Int?
    let sessionCachedInputTokens: Int?
    let sessionOutputTokens: Int?
    let sessionTotalTokens: Int?

    var displayTitle: String {
        projectName.map { "\($0) - \(title)" } ?? title
    }
}

func abbreviatedTitle(_ title: String) -> String {
    title.count > 90 ? String(title.prefix(89)) + "…" : title
}

let recentConversationLimit = 10

func visibleConversations(_ sessions: [Session], expanded: Bool, selectedID: String?) -> [Session] {
    guard !expanded else { return sessions }
    let recent = Array(sessions.prefix(recentConversationLimit))
    guard let selectedID,
          let selected = sessions.dropFirst(recentConversationLimit).first(where: { $0.id == selectedID })
    else { return recent }
    return recent + [selected]
}

struct SessionSnapshot: Decodable {
    let sessions: [Session]
    let cache: String
}

func readSessions(cache: String = "{}") throws -> SessionSnapshot {
    guard let script = Bundle.main.url(forResource: "snapshot", withExtension: "py") else {
        throw CocoaError(.fileNoSuchFile)
    }
    let process = Process()
    let output = Pipe()
    let input = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-B", script.path, "--cache-stdin"]
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    input.fileHandleForWriting.write(Data(cache.utf8))
    input.fileHandleForWriting.closeFile()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(SessionSnapshot.self, from: data)
}

enum TokenUnit: String, CaseIterable {
    case full, automatic
    case thousands = "K", millions = "M", billions = "B"

    func format(_ value: Int?) -> String {
        guard let value else { return "—" }
        let magnitude = value.magnitude
        switch self {
        case .full:
            return value.formatted()
        case .automatic:
            if magnitude >= 1_000_000_000 { return Self.billions.format(value) }
            if magnitude >= 1_000_000 { return Self.millions.format(value) }
            if magnitude >= 1_000 { return Self.thousands.format(value) }
            return Self.full.format(value)
        case .thousands, .millions, .billions:
            let digits = self == .thousands ? 3 : self == .millions ? 6 : 9
            let scaled = Double(value) / pow(10, Double(digits))
            let precision = abs(scaled) < 0.01 ? digits : 2
            return scaled.formatted(.number.precision(.fractionLength(0...precision))) + rawValue
        }
    }
}

enum MonitorLanguage {
    case traditionalChinese, english

    func text(_ chinese: String, _ english: String) -> String {
        self == .english ? english : chinese
    }
}

enum LanguagePreference: String, CaseIterable {
    case system, traditionalChinese = "zh-Hant", english = "en"

    func title(in language: MonitorLanguage) -> String {
        switch self {
        case .system: return language.text("跟隨系統", "Follow system")
        case .traditionalChinese: return "繁體中文"
        case .english: return "English"
        }
    }

    func resolve(preferredLanguages: [String] = Locale.preferredLanguages) -> MonitorLanguage {
        switch self {
        case .traditionalChinese: return .traditionalChinese
        case .english: return .english
        case .system:
            for identifier in preferredLanguages {
                let components = Locale.Components(identifier: identifier).languageComponents
                switch components.languageCode?.identifier.lowercased() {
                case "en": return .english
                case "zh", "yue":
                    if let script = components.script?.identifier {
                        if script.lowercased() == "hant" { return .traditionalChinese }
                    } else if let region = components.region?.identifier,
                              ["TW", "HK", "MO"].contains(region.uppercased()) {
                        return .traditionalChinese
                    }
                default: continue
                }
            }
            return .english
        }
    }
}

func hitRate(_ cached: Int?, _ input: Int?) -> String {
    guard let cached, let input, input > 0 else { return "—" }
    return String(format: "%.1f%%", (Double(cached) * 1000 / Double(input)).rounded() / 10)
}

final class Monitor: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let picker = NSPopUpButton()
    private let languagePicker = NSPopUpButton()
    private let unitPicker = NSPopUpButton()
    private let languageLabel = NSTextField(labelWithString: "")
    private let unitLabel = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let quit = NSButton()
    private var labels: [NSTextField] = []
    private var values: [NSTextField] = []
    private var languagePreference = LanguagePreference(rawValue: UserDefaults.standard.string(forKey: "MonitorLanguage") ?? "") ?? .system
    private lazy var language = languagePreference.resolve()
    private var unit = TokenUnit(rawValue: UserDefaults.standard.string(forKey: "MonitorTokenUnit") ?? "") ?? .full
    private enum LoadState { case loading, loaded, failed }
    private var loadState: LoadState = .loading
    private let metricTitles = [
        ("上下文用量", "Context usage"), ("最近一次請求", "Latest request"),
        ("最近一次快取命中率", "Latest cache hit rate"), ("會話累計輸入", "Session input"),
        ("會話累計輸出", "Session output"), ("會話累計快取", "Session cached input"),
        ("會話累計命中率", "Session cache hit rate"), ("會話累計 token", "Session total tokens"),
    ]
    private var sessions: [Session] = []
    private var selectedID: String?
    private var expandedConversations = false
    private var shownConversations: [Session] = []
    private var refreshing = false
    private var compressedCache = "{}"
    private var updateTimer: Timer?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { NSApp.terminate(nil); return }
        button.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "Codex Monitor")
        button.toolTip = "Codex Monitor"
        button.target = self
        button.action = #selector(toggle)

        let controller = NSViewController()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 410, height: 415))
        controller.view = view
        popover.contentViewController = controller
        popover.contentSize = view.frame.size
        popover.behavior = .transient
        popover.delegate = self

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 15),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -12),
        ])
        let heading = NSTextField(labelWithString: "Codex Monitor")
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        stack.addArrangedSubview(heading)
        picker.target = self
        picker.action = #selector(selectSession)
        picker.cell?.lineBreakMode = .byTruncatingTail
        stack.addArrangedSubview(picker)
        picker.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        languagePicker.target = self
        languagePicker.action = #selector(changeLanguage)
        unitPicker.target = self
        unitPicker.action = #selector(changeUnit)
        stack.addArrangedSubview(NSStackView(views: [languageLabel, languagePicker, unitLabel, unitPicker]))

        for _ in metricTitles {
            let label = NSTextField(labelWithString: "")
            let metric = NSTextField(labelWithString: "—")
            metric.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            metric.setContentHuggingPriority(.required, for: .horizontal)
            let row = NSStackView(views: [label, NSView(), metric])
            row.alignment = .centerY
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            values.append(metric)
            labels.append(label)
        }

        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(hint)
        quit.target = self
        quit.action = #selector(quitMonitor)
        quit.bezelStyle = .rounded
        stack.addArrangedSubview(quit)
        applyLanguage()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            if self?.popover.isShown == true { self?.refresh() }
        }
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        expandedConversations = false
        rebuildConversationPicker()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        if popover.isShown { monitorOutsideClicks() }
        refresh()
    }

    private func monitorOutsideClicks() {
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Popup menus can change focus without restoring transient dismissal.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            self?.popover.performClose(nil)
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDown) { [weak self] event in
            if let self, let window = event.window,
               window !== self.popover.contentViewController?.view.window,
               window !== self.item.button?.window {
                self.popover.performClose(nil)
            }
            return event
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let globalClickMonitor { NSEvent.removeMonitor(globalClickMonitor) }
        localClickMonitor = nil
        globalClickMonitor = nil
    }

    @objc private func selectSession() {
        let index = picker.indexOfSelectedItem - 1
        if sessions.count > recentConversationLimit && index == shownConversations.count {
            expandedConversations.toggle()
            rebuildConversationPicker()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.popover.isShown else { return }
                self.picker.performClick(nil)
            }
            return
        }
        selectedID = shownConversations.indices.contains(index) ? shownConversations[index].id : nil
        if !expandedConversations && shownConversations.count > recentConversationLimit {
            rebuildConversationPicker()
        }
        render()
    }

    @objc private func quitMonitor() { NSApp.terminate(nil) }

    private func latestTitle(abbreviate: Bool) -> String {
        let label = language.text("最近更新的對話", "Most recently updated conversation")
        guard let title = sessions.first?.displayTitle else { return label }
        let name = abbreviate ? abbreviatedTitle(title) : title
        return language.text("\(label)（\(name)）", "\(label) (\(name))")
    }

    private func addLatestItem() {
        picker.addItem(withTitle: latestTitle(abbreviate: true))
        picker.item(at: 0)?.toolTip = latestTitle(abbreviate: false)
    }

    private func rebuildConversationPicker() {
        shownConversations = visibleConversations(sessions, expanded: expandedConversations, selectedID: selectedID)
        picker.removeAllItems()
        addLatestItem()
        let toggleTitle = expandedConversations
            ? language.text("▴ 收起較早的對話", "▴ Show fewer conversations")
            : language.text("▾ 顯示全部（\(sessions.count)）", "▾ Show all (\(sessions.count))")
        let groupedByTitle = Dictionary(grouping: sessions) { abbreviatedTitle($0.displayTitle) }
        for session in shownConversations {
            let shortTitle = abbreviatedTitle(session.displayTitle)
            let duplicated = (groupedByTitle[shortTitle]?.count ?? 0) > 1
                || shortTitle == toggleTitle
                || picker.item(withTitle: shortTitle) != nil
            let title = duplicated ? "\(shortTitle) · \(session.id.suffix(8))" : shortTitle
            picker.addItem(withTitle: title)
            picker.lastItem?.toolTip = session.displayTitle
        }
        if sessions.count > recentConversationLimit {
            picker.addItem(withTitle: toggleTitle)
        }
        if let index = shownConversations.firstIndex(where: { $0.id == selectedID }) {
            picker.selectItem(at: index + 1)
        } else {
            selectedID = nil
            picker.selectItem(at: 0)
        }
    }

    @objc private func changeLanguage() {
        guard LanguagePreference.allCases.indices.contains(languagePicker.indexOfSelectedItem) else { return }
        languagePreference = LanguagePreference.allCases[languagePicker.indexOfSelectedItem]
        UserDefaults.standard.set(languagePreference.rawValue, forKey: "MonitorLanguage")
        language = languagePreference.resolve()
        applyLanguage()
    }

    private func updateSystemLanguage() {
        guard languagePreference == .system else { return }
        let resolved = languagePreference.resolve()
        guard resolved != language else { return }
        language = resolved
        applyLanguage()
    }

    @objc private func changeUnit() {
        guard TokenUnit.allCases.indices.contains(unitPicker.indexOfSelectedItem) else { return }
        unit = TokenUnit.allCases[unitPicker.indexOfSelectedItem]
        UserDefaults.standard.set(unit.rawValue, forKey: "MonitorTokenUnit")
        render()
    }

    private func applyLanguage() {
        languageLabel.stringValue = language.text("語言", "Language")
        languagePicker.setAccessibilityLabel(languageLabel.stringValue)
        languagePicker.removeAllItems()
        languagePicker.addItems(withTitles: LanguagePreference.allCases.map { $0.title(in: language) })
        languagePicker.selectItem(at: LanguagePreference.allCases.firstIndex(of: languagePreference) ?? 0)
        unitLabel.stringValue = language.text("Token 單位", "Token units")
        unitPicker.setAccessibilityLabel(unitLabel.stringValue)
        unitPicker.removeAllItems()
        unitPicker.addItems(withTitles: [language.text("完整數值", "Full numbers"),
                                         language.text("自動縮寫", "Automatic"), "K", "M", "B"])
        unitPicker.selectItem(at: TokenUnit.allCases.firstIndex(of: unit) ?? 0)
        picker.setAccessibilityLabel(language.text("選擇 Codex 對話", "Select a Codex conversation"))
        rebuildConversationPicker()
        quit.title = language.text("退出 Monitor", "Quit Monitor")
        for (label, title) in zip(labels, metricTitles) { label.stringValue = language.text(title.0, title.1) }
        render()
    }

    private func refresh() {
        updateSystemLanguage()
        guard !refreshing else { return }
        refreshing = true
        let cache = compressedCache
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snapshot = Result { try readSessions(cache: cache) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshing = false
                switch snapshot {
                case .success(let snapshot):
                    self.compressedCache = snapshot.cache
                    self.loadState = .loaded
                    self.sessions = snapshot.sessions
                    self.rebuildConversationPicker()
                    self.render()
                case .failure:
                    self.loadState = .failed
                    self.render()
                }
            }
        }
    }

    private func render() {
        let session = sessions.first(where: { $0.id == selectedID }) ?? sessions.first
        let formatTokens = unit.format
        let context = session?.latestContextPercent.map {
            "\(formatTokens(session?.latestContextTokens)) / \(formatTokens(session?.contextWindow)) · " +
                String(format: "%.1f%%", $0)
        } ?? "—"
        let lines = [
            context, formatTokens(session?.latestTurnTotalTokens),
            hitRate(session?.latestTurnCachedInputTokens, session?.latestTurnInputTokens),
            formatTokens(session?.sessionInputTokens), formatTokens(session?.sessionOutputTokens),
            formatTokens(session?.sessionCachedInputTokens),
            hitRate(session?.sessionCachedInputTokens, session?.sessionInputTokens),
            formatTokens(session?.sessionTotalTokens),
        ]
        for (field, text) in zip(values, lines) { field.stringValue = text }
        switch loadState {
        case .loading: hint.stringValue = language.text("正在讀取本機 Codex 紀錄…", "Reading local Codex records…")
        case .failed: hint.stringValue = language.text("暫時無法讀取本機 Codex 紀錄", "Could not read local Codex records")
        case .loaded:
            hint.stringValue = session.map { language.text("目前查看：\($0.displayTitle)", "Viewing: \($0.displayTitle)") }
                ?? language.text("沒有可用的本機 token 紀錄", "No local token records")
        }
        hint.toolTip = session?.displayTitle
        hint.lineBreakMode = .byTruncatingTail
    }
}

func watchChatGPT(monitorURL: URL) {
    let workspace = NSWorkspace.shared
    let chatGPT = "com.openai.codex"
    var seenPID: pid_t?
    func launch(for app: NSRunningApplication) {
        guard app.bundleIdentifier == chatGPT,
              app.bundleURL?.path == "/Applications/ChatGPT.app",
              app.processIdentifier != seenPID else { return }
        seenPID = app.processIdentifier
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.codex-menu.monitor").isEmpty else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        workspace.openApplication(at: monitorURL, configuration: config)
    }
    let observer = workspace.notificationCenter.addObserver(
        forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
    ) { note in
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            launch(for: app)
        }
    }
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: chatGPT) { launch(for: app) }
    withExtendedLifetime(observer) { RunLoop.main.run() }
}

if CommandLine.arguments.dropFirst().first == "--watch-chatgpt", CommandLine.arguments.count == 3 {
    watchChatGPT(monitorURL: URL(fileURLWithPath: CommandLine.arguments[2]))
} else if CommandLine.arguments.dropFirst().first == "--check" {
    do {
        let sessions = try readSessions().sessions
        guard !sessions.isEmpty else { exit(1) }
        precondition(hitRate(100736, 101454) == "99.3%")
        precondition(hitRate(0, 1) == "0.0%" && hitRate(nil, 1) == "—" && hitRate(0, 0) == "—")
        precondition(sessions.contains { $0.sessionTotalTokens != nil })
        precondition(TokenUnit.automatic.format(1_250_000) == 1.25.formatted() + "M")
        precondition(TokenUnit.automatic.format(1_250) == 1.25.formatted() + "K")
        precondition(TokenUnit.automatic.format(1_250_000_000) == 1.25.formatted() + "B")
        precondition(TokenUnit.billions.format(1) != "0B" && TokenUnit.millions.format(nil) == "—")
        precondition(TokenUnit.full.format(1_250) == 1_250.formatted())
        precondition(MonitorLanguage.english.text("完整數值", "Full numbers") == "Full numbers")
        precondition(LanguagePreference.system.resolve(preferredLanguages: ["zh-Hant-HK", "en"]) == .traditionalChinese)
        precondition(LanguagePreference.system.resolve(preferredLanguages: ["zh_TW"]) == .traditionalChinese)
        precondition(LanguagePreference.system.resolve(preferredLanguages: ["ja-JP", "zh-HK", "en"]) == .traditionalChinese)
        precondition(LanguagePreference.system.resolve(preferredLanguages: ["en-GB", "zh-Hant"]) == .english)
        precondition(LanguagePreference.system.resolve(preferredLanguages: ["zh-Hans-HK", "ja-JP"]) == .english)
        precondition(LanguagePreference.system.resolve(preferredLanguages: []) == .english)
        precondition(LanguagePreference(rawValue: "zh-Hant")?.resolve(preferredLanguages: ["en"]) == .traditionalChinese)
        precondition(LanguagePreference(rawValue: "en")?.resolve(preferredLanguages: ["zh-Hant"]) == .english)
        let preview = Array(sessions.prefix(recentConversationLimit))
        precondition(visibleConversations(sessions, expanded: false, selectedID: nil).map(\.id) == preview.map(\.id))
        precondition(visibleConversations(sessions, expanded: true, selectedID: nil).map(\.id) == sessions.map(\.id))
        if sessions.count > recentConversationLimit, let older = sessions.last {
            precondition(visibleConversations(sessions, expanded: false, selectedID: older.id).map(\.id) ==
                         (preview + [older]).map(\.id))
        }
        print("Read \(sessions.count) Codex sessions.")
    } catch {
        print("Cannot load local session data: \(error)")
        exit(1)
    }
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Monitor()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
