import AppKit

struct Session: Decodable {
    let id: String
    let title: String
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
}

func readSessions() throws -> [Session] {
    guard let script = Bundle.main.url(forResource: "snapshot", withExtension: "py") else {
        throw CocoaError(.fileNoSuchFile)
    }
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-B", script.path]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode([Session].self, from: data)
}

func formatTokens(_ value: Int?) -> String {
    value?.formatted() ?? "—"
}

func hitRate(_ cached: Int?, _ input: Int?) -> String {
    guard let cached, let input, input > 0 else { return "—" }
    return String(format: "%.1f%%", (Double(cached) * 1000 / Double(input)).rounded() / 10)
}

final class Monitor: NSObject, NSApplicationDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let picker = NSPopUpButton()
    private let hint = NSTextField(labelWithString: "正在讀取本機 Codex 紀錄…")
    private var values: [NSTextField] = []
    private var sessions: [Session] = []
    private var selectedID: String?
    private var refreshing = false
    private var updateTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { NSApp.terminate(nil); return }
        button.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "Codex Monitor")
        button.toolTip = "Codex Monitor"
        button.target = self
        button.action = #selector(toggle)

        let controller = NSViewController()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 365))
        controller.view = view
        popover.contentViewController = controller
        popover.contentSize = view.frame.size
        popover.behavior = .transient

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
        picker.setAccessibilityLabel("選擇 Codex 對話")
        picker.addItem(withTitle: "最近更新的對話")
        stack.addArrangedSubview(picker)
        picker.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        for title in ["上下文用量", "最近一次請求", "最近一次快取命中率",
                      "會話累計輸入", "會話累計輸出", "會話累計快取",
                      "會話累計命中率", "會話累計 token"] {
            let metric = NSTextField(labelWithString: "—")
            metric.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            metric.setContentHuggingPriority(.required, for: .horizontal)
            let row = NSStackView(views: [NSTextField(labelWithString: title), NSView(), metric])
            row.alignment = .centerY
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            values.append(metric)
        }

        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(hint)
        let quit = NSButton(title: "退出 Monitor", target: self, action: #selector(quitMonitor))
        quit.bezelStyle = .rounded
        stack.addArrangedSubview(quit)
        updateTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            if self?.popover.isShown == true { self?.refresh() }
        }
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        refresh()
    }

    @objc private func selectSession() {
        let index = picker.indexOfSelectedItem - 1
        selectedID = sessions.indices.contains(index) ? sessions[index].id : nil
        render()
    }

    @objc private func quitMonitor() { NSApp.terminate(nil) }

    private func refresh() {
        guard !refreshing else { return }
        refreshing = true
        DispatchQueue.global(qos: .utility).async {
            let snapshot = Result { try readSessions() }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.refreshing = false
                switch snapshot {
                case .success(let sessions):
                    self.sessions = sessions
                    self.picker.removeAllItems()
                    self.picker.addItem(withTitle: "最近更新的對話")
                    for session in sessions {
                        let title = self.picker.item(withTitle: session.title) == nil
                            ? session.title : "\(session.title) · \(session.id.suffix(8))"
                        self.picker.addItem(withTitle: title)
                    }
                    if let index = sessions.firstIndex(where: { $0.id == self.selectedID }) {
                        self.picker.selectItem(at: index + 1)
                    } else {
                        self.selectedID = nil
                        self.picker.selectItem(at: 0)
                    }
                    self.render()
                case .failure:
                    self.hint.stringValue = "暫時無法讀取本機 Codex 紀錄"
                }
            }
        }
    }

    private func render() {
        let session = sessions.first(where: { $0.id == selectedID }) ?? sessions.first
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
        hint.stringValue = session.map { "目前查看：\($0.title)" } ?? "沒有可用的本機 token 紀錄"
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
        let sessions = try readSessions()
        guard !sessions.isEmpty else { exit(1) }
        precondition(hitRate(100736, 101454) == "99.3%")
        precondition(hitRate(0, 1) == "0.0%" && hitRate(nil, 1) == "—" && hitRate(0, 0) == "—")
        precondition(sessions.contains { $0.sessionTotalTokens != nil })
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
