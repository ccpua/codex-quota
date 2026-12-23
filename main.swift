import AppKit
import Network
import WebKit

private let benefitResetEndpoint = URL(string: "https://assets-dev-1412625299.cos.ap-guangzhou.myqcloud.com/codex-quota/config/codex_reset")!

struct BenefitResetPrediction {
    let date: Date
    let confidence: Double?
    let reason: String?
}

private func parseBenefitResetDate(_ value: String) -> Date? {
    guard !value.isEmpty else { return nil }
    if let seconds = TimeInterval(value), seconds.isFinite, seconds > 0 {
        return Date(timeIntervalSince1970: seconds)
    }
    let local = DateFormatter()
    local.locale = Locale(identifier: "en_US_POSIX")
    local.calendar = Calendar(identifier: .gregorian)
    local.timeZone = TimeZone(identifier: "Asia/Shanghai")
    local.dateFormat = "yyyy-MM-dd HH:mm:ss"
    if let date = local.date(from: value) { return date }
    return ISO8601DateFormatter().date(from: value)
}

func parseBenefitReset(_ raw: String) -> BenefitResetPrediction? {
    let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.components(separatedBy: "\n")
    guard let first = lines.first else { return nil }
    let dateValue = first.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let date = parseBenefitResetDate(dateValue) else { return nil }

    var confidence: Double?
    if lines.count > 1 {
        let value = lines[1].trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty {
            guard let parsed = Double(value), parsed.isFinite, (0...1).contains(parsed) else { return nil }
            confidence = parsed
        }
    }

    let reasonValue = lines.count > 2
        ? lines.dropFirst(2).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        : ""
    return BenefitResetPrediction(date: date, confidence: confidence, reason: reasonValue.isEmpty ? nil : reasonValue)
}

struct QuotaWindow {
    let used: Double
    let minutes: Int
    let reset: Date?
    var remaining: Int { Int(max(0, min(100, 100 - used)).rounded()) }
    var name: String {
        if usesEnglish {
            if minutes == 10080 { return "Weekly" }
            if minutes >= 1440 { return "\(minutes / 1440)-day" }
            if minutes >= 60 { return "\(minutes / 60)-hour" }
            return "\(minutes)-minute"
        }
        if minutes == 10080 { return "本周额度" }
        if minutes == 300 { return "5 小时额度" }
        if minutes >= 1440 { return "\(minutes / 1440) 天额度" }
        if minutes >= 60 { return "\(minutes / 60) 小时额度" }
        return "\(minutes) 分钟额度"
    }
    init?(_ raw: Any?) {
        guard let d = raw as? [String: Any], let used = d["usedPercent"] as? Double,
              let minutes = d["windowDurationMins"] as? Int, used.isFinite, minutes > 0 else { return nil }
        self.used = used; self.minutes = minutes
        reset = (d["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
    }
}

func quotaWindows(_ result: [String: Any]) -> [QuotaWindow] {
    let buckets = result["rateLimitsByLimitId"] as? [String: Any]
    let bucket = (buckets?["codex"] as? [String: Any]) ?? (result["rateLimits"] as? [String: Any]) ?? [:]
    return [QuotaWindow(bucket["primary"]), QuotaWindow(bucket["secondary"])].compactMap { $0 }
}

struct QuotaSnapshot {
    let windows: [QuotaWindow]
    let planType: String?

    init(_ result: [String: Any]) {
        windows = quotaWindows(result)
        let buckets = result["rateLimitsByLimitId"] as? [String: Any]
        let bucket = (buckets?["codex"] as? [String: Any]) ?? (result["rateLimits"] as? [String: Any]) ?? [:]
        let raw = (bucket["planType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        planType = raw.flatMap { $0.isEmpty || $0.lowercased() == "unknown" ? nil : $0.lowercased() }
    }
}

final class QuotaClient {
    private let queue = DispatchQueue(label: "local.codexquota.rpc")
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var ready = false
    private var nextID = 10
    private var pending: Int?
    private var generation = 0
    private var lastRequest = Date.distantPast
    var onResult: ((Result<QuotaSnapshot, Error>) -> Void)?
    struct Failure: LocalizedError {
        let errorDescription: String?
        var mayBeNetworkFailure = false
    }

    static func isAuthenticationFailure(_ message: String) -> Bool {
        let raw = message.lowercased()
        // A failed request to the auth endpoint is still a network failure.
        let transportFailures = ["error sending request", "timed out", "timeout", "dns", "could not resolve", "failed to connect", "connection refused", "connection reset", "network is unreachable", "network error", "transport error", "tls handshake", "网络", "超时"]
        if transportFailures.contains(where: raw.contains) { return false }
        return raw.contains("auth") || raw.contains("login") || raw.contains("401")
    }

    func refresh() { queue.async { self.refreshOnQueue() } }
    func stop() { queue.sync { self.disconnect() } }
    private func disconnect() {
        generation += 1
        process?.standardOutput.flatMap { $0 as? Pipe }?.fileHandleForReading.readabilityHandler = nil
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil; input = nil; ready = false; pending = nil; buffer.removeAll()
    }
    private func report(_ result: Result<QuotaSnapshot, Error>) {
        DispatchQueue.main.async { self.onResult?(result) }
    }
    private func fail(_ message: String, mayBeNetworkFailure: Bool = false) {
        VPNRecoveryLog.write("Quota failure: network=\(mayBeNetworkFailure), \(message)")
        disconnect(); report(.failure(Failure(errorDescription: message, mayBeNetworkFailure: mayBeNetworkFailure)))
    }
    private func refreshOnQueue() {
        if pending != nil { return }
        if process == nil { start(); return }
        if ready { requestQuota() }
    }
    private func start() {
        // New desktop builds package the CLI inside codex-cli; keep the legacy layout supported.
        let applicationRoots = ["/Applications", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        let candidates = applicationRoots.flatMap { root in
            ["ChatGPT.app", "Codex.app"].flatMap { app in
                ["codex-cli/bin/codex", "codex"].map { "\(root)/\(app)/Contents/Resources/\($0)" }
            }
        } + ["/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            report(.failure(Failure(errorDescription: "未找到 Codex，请先安装并登录。"))); return
        }
        generation += 1
        let currentGeneration = generation
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["app-server"]
        p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.nullDevice
        input = stdin.fileHandleForWriting
        process = p
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { [weak self] in
                guard let self = self, self.generation == currentGeneration else { return }
                self.buffer.append(data)
                while let end = self.buffer.firstIndex(of: 10) {
                    let line = self.buffer[..<end]
                    self.buffer.removeSubrange(...end)
                    if let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] { self.receive(message) }
                }
            }
        }
        p.terminationHandler = { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self = self, self.generation == currentGeneration else { return }
                self.fail("连接已断开，将在下次刷新时重连。")
            }
        }
        do { try p.run() } catch { fail("无法启动 Codex：\(error.localizedDescription)"); return }
        send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "codex_quota_monitor", "title": "Codex Quota", "version": currentAppVersion]]])
        queue.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self = self, self.generation == currentGeneration, !self.ready else { return }
            self.fail("连接超时，请检查网络后重试。", mayBeNetworkFailure: true)
        }
    }
    private func send(_ value: [String: Any]) {
        guard let input = input, var data = try? JSONSerialization.data(withJSONObject: value) else { return }
        data.append(10)
        do { try input.write(contentsOf: data) } catch { fail("无法连接 Codex，将自动重试。") }
    }
    private func requestQuota() {
        lastRequest = Date()
        nextID += 1; let id = nextID; pending = id
        let currentGeneration = generation
        send(["id": id, "method": "account/rateLimits/read"])
        queue.asyncAfter(deadline: .now() + 25) { [weak self] in
            guard let self = self, self.generation == currentGeneration, self.pending == id else { return }
            self.fail("查询超时，保留上次数据；稍后自动重试。", mayBeNetworkFailure: true)
        }
    }
    private func receive(_ message: [String: Any]) {
        if let id = message["id"] as? Int {
            if let error = message["error"] as? [String: Any], id == 1 || id == pending {
                let raw = (error["message"] as? String ?? "").lowercased()
                let authenticationFailure = Self.isAuthenticationFailure(raw)
                fail(authenticationFailure ? "请在 Codex 中登录后，再点刷新。" : "额度查询失败，请检查网络后刷新。", mayBeNetworkFailure: !authenticationFailure)
                return
            }
            if id == 1 {
                ready = true; send(["method": "initialized"]); requestQuota()
            } else if id == pending, let result = message["result"] as? [String: Any] {
                pending = nil
                report(.success(QuotaSnapshot(result)))
            }
        }
        // Partial server notifications are followed by a fresh read, so missing windows never become zero.
        if message["method"] as? String == "account/rateLimits/updated", pending == nil, Date().timeIntervalSince(lastRequest) > 10 { requestQuota() }
    }
}

final class BenefitResetClient {
    private var task: URLSessionDataTask?
    var onResult: ((Result<BenefitResetPrediction, Error>) -> Void)?
    struct Failure: LocalizedError { let errorDescription: String? }

    func refresh() {
        task?.cancel()
        var components = URLComponents(url: benefitResetEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "refresh", value: String(Int(Date().timeIntervalSince1970 / 600)))]
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("text/plain", forHTTPHeaderField: "Accept")
        task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            let result: Result<BenefitResetPrediction, Error>
            if let error = error {
                result = .failure(error)
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                result = .failure(Failure(errorDescription: "福利重置预测服务返回 HTTP \(http.statusCode)。"))
            } else if let data = data, let raw = String(data: data, encoding: .utf8), let prediction = parseBenefitReset(raw) {
                result = .success(prediction)
            } else {
                result = .failure(Failure(errorDescription: "福利重置预测配置格式无效。"))
            }
            DispatchQueue.main.async { self?.onResult?(result) }
        }
        task?.resume()
    }

    func stop() { task?.cancel(); task = nil }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    let client = QuotaClient()
    let vpnRecovery = VPNRecovery(configuration: { vpnRecoveryConfiguration })
    private let networkCheck = VPNNetworkCheck()
    private let codexNetworkCheck = VPNNetworkCheck(target: .codex)
    private let networkPathMonitor = NWPathMonitor()
    private var networkCheckTimer: Timer?
    let benefitClient = BenefitResetClient()
    let updateClient = UpdateClient()
    let codeActivityClient = CodeActivityClient()
    var codeActivityTimer: Timer?
    let tokenUsageClient = TokenUsageClient()
    var tokenUsageTimer: Timer?
    var statusItem: NSStatusItem!
    var panel: NSPanel!
    var timer: Timer?
    var benefitTimer: Timer?
    var updateTimer: Timer?
    var terminationSignal: DispatchSourceSignal?
    var state = QuotaDisplayState(refreshing: true, benefitResetLoading: true)
    var surface: HoverSurface!
    private(set) var floatingEffect = FloatingEffect.selected()
    var expanded = false
    var capsuleFrame = NSRect.zero
    var hoverWork: DispatchWorkItem?
    var transitionTimer: Timer?
    var dragging = false
    var menuOpen = false
    var reasonPopover: NSPopover?
    let screenRuler = ScreenRulerController()
    let colorPicker = ColorPickerController()
    let perpetualCalendar = PerpetualCalendarController()
    let notepad = NotepadController()
    let passwordTool = PasswordToolController()
    var resultSucceeded = false
    let smokeTest = CommandLine.arguments.contains("--smoke-test") || CommandLine.arguments.contains("--panel-behavior-test")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.appearance = configuredAppearance
        UserDefaults.standard.register(defaults: ["pinned": true])
        state.pinned = UserDefaults.standard.bool(forKey: "pinned")
        let cachedBenefitReset = UserDefaults.standard.double(forKey: "benefitResetPrediction")
        if cachedBenefitReset > 0 {
            state.benefitReset = Date(timeIntervalSince1970: cachedBenefitReset)
            if let cachedConfidence = UserDefaults.standard.object(forKey: "benefitResetConfidence") as? NSNumber {
                state.benefitResetConfidence = cachedConfidence.doubleValue
            }
            state.benefitResetReason = UserDefaults.standard.string(forKey: "benefitResetReason")
            state.benefitResetLoading = false
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        capsuleFrame.size = QuotaCapsuleView.fittingSize(effect: floatingEffect)
        panel = NSPanel(contentRect: capsuleFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Codex Quota"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = state.pinned ? .floating : .normal
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.delegate = self
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            capsuleFrame.origin = NSPoint(x: visible.maxX - capsuleFrame.width - 20, y: visible.maxY - 36 - capsuleFrame.height)
        }
        if !smokeTest, let saved = UserDefaults.standard.array(forKey: "capsuleOrigin") as? [Double], saved.count == 2,
           saved.allSatisfy(\.isFinite) {
            capsuleFrame.origin = NSPoint(x: saved[0], y: saved[1])
            // Use the old capsule dimensions for positions saved before both axes could resize.
            let savedWidth = UserDefaults.standard.object(forKey: "capsuleWidth") as? Double ?? 80
            let savedHeight = UserDefaults.standard.object(forKey: "capsuleHeight") as? Double ?? 38
            if savedWidth.isFinite && savedWidth > 0 { capsuleFrame.size.width = savedWidth }
            if savedHeight.isFinite && savedHeight > 0 { capsuleFrame.size.height = savedHeight }
        }
        panel.setFrameOrigin(capsuleFrame.origin)
        surface = HoverSurface(frame: panel.contentView!.bounds)
        panel.contentView = surface
        screenRuler.passthroughFrame = { [weak self] in
            guard let self, self.panel.isVisible else { return nil }
            return self.panel.frame
        }
        surface.onHover = { [weak self] inside in self?.handleHover(inside) }
        surface.onDragStart = { [weak self] in self?.transitionTimer?.invalidate(); self?.transitionTimer = nil; self?.surface.finishImmediateLayout(); self?.dragging = true; self?.hoverWork?.cancel() }
        surface.onDragEnd = { [weak self] in
            guard let self = self else { return }
            self.dragging = false
            let frame = self.panel.frame
            let x = self.surface.anchorRight && self.expanded ? frame.maxX - self.capsuleFrame.width : frame.minX
            self.capsuleFrame.origin = NSPoint(x: x, y: frame.maxY - self.capsuleFrame.height)
            self.savePosition()
            self.render()
            self.handleHover(self.panel.frame.contains(NSEvent.mouseLocation))
        }
        vpnRecovery.onReconnect = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.refreshQuota() }
        }
        vpnRecovery.onNetworkCheckRequested = { [weak self] in self?.refreshNetworkHealth() }
        client.onResult = { [weak self] result in
            guard let self = self else { return }
            let hadQuotaNetworkFailure = self.state.quotaMayHaveNetworkFailure
            self.state.refreshing = false
            switch result {
            case .success(let snapshot):
                self.state.quotaMayHaveNetworkFailure = false
                self.state.windows = snapshot.windows
                self.state.planType = snapshot.planType
                self.state.lastUpdated = Date()
                self.state.error = snapshot.windows.isEmpty ? "当前账号未返回可用额度数据。" : nil
                self.resultSucceeded = !snapshot.windows.isEmpty
            case .failure(let error):
                self.state.quotaMayHaveNetworkFailure = (error as? QuotaClient.Failure)?.mayBeNetworkFailure == true
                self.state.error = error.localizedDescription
                self.state.planType = nil
                if !self.smokeTest {
                    self.vpnRecovery.quotaFailed(mayBeNetworkFailure: self.state.quotaMayHaveNetworkFailure)
                }
            }
            if hadQuotaNetworkFailure && !self.state.quotaMayHaveNetworkFailure && !self.smokeTest {
                self.codexNetworkCheck.cancel()
                if self.state.internetReachable == true {
                    self.vpnRecovery.networkCheckCompleted(reachable: true)
                }
                self.refreshNetworkHealth()
            }
            self.render()
            if self.smokeTest {
                print(self.state.error ?? "Connected: plan=\(self.state.planType ?? "unknown"), \(self.state.windows.map { "\($0.name) remaining=\($0.remaining)%" }.joined(separator: ", "))")
                NSApp.terminate(nil)
            }
        }
        benefitClient.onResult = { [weak self] result in
            guard let self = self else { return }
            self.state.benefitResetLoading = false
            switch result {
            case .success(let prediction):
                self.state.benefitReset = prediction.date
                self.state.benefitResetConfidence = prediction.confidence
                self.state.benefitResetReason = prediction.reason
                self.state.benefitResetUnavailable = false
                UserDefaults.standard.set(prediction.date.timeIntervalSince1970, forKey: "benefitResetPrediction")
                if let confidence = prediction.confidence {
                    UserDefaults.standard.set(confidence, forKey: "benefitResetConfidence")
                } else {
                    UserDefaults.standard.removeObject(forKey: "benefitResetConfidence")
                }
                if let reason = prediction.reason {
                    UserDefaults.standard.set(reason, forKey: "benefitResetReason")
                } else {
                    UserDefaults.standard.removeObject(forKey: "benefitResetReason")
                }
            case .failure:
                self.state.benefitResetUnavailable = self.state.benefitReset == nil
            }
            self.render()
        }
        codeActivityClient.onResult = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let snapshot):
                // Discard a scan started before midnight or a time-zone change.
                guard snapshot.timeZone == displayTimeZone,
                      CodeActivityScanner.dayInterval(Date(), zone: displayTimeZone).contains(snapshot.date) else {
                    self.refreshCodeActivity(); return
                }
                self.state.codeActivity = snapshot; self.state.codeActivityError = nil
            case .failure(let error): self.state.codeActivityError = error.localizedDescription
            }
            self.render()
        }
        tokenUsageClient.onResult = { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let snapshot):
                guard Date() >= snapshot.day.start && Date() < snapshot.day.end else { self.refreshTokenUsage(); return }
                self.state.tokenUsage = snapshot; self.state.tokenUsageError = nil
            case .failure(let error): self.state.tokenUsageError = error.localizedDescription
            }
            self.render()
        }
        render()
        if !smokeTest {
            monitorNetwork()
            refreshTokenUsage()
            let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refreshTokenUsage() }
            timer.tolerance = 0.5
            tokenUsageTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            panel.orderFrontRegardless()
            surface.refreshFloatingEffects()
            refreshCodeActivity()
            let activityTimer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.refreshCodeActivity() }
            activityTimer.tolerance = 1
            codeActivityTimer = activityTimer
            RunLoop.main.add(activityTimer, forMode: .common)
        }
        client.refresh()
        benefitClient.refresh()
        let predictionTimer = Timer(timeInterval: 600, repeats: true) { [weak self] _ in
            self?.benefitClient.refresh()
        }
        benefitTimer = predictionTimer
        RunLoop.main.add(predictionTimer, forMode: .common)
        performUpdateCheck(showResult: false)
        let hourlyUpdateTimer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            self?.performUpdateCheck(showResult: false)
        }
        updateTimer = hourlyUpdateTimer
        RunLoop.main.add(hourlyUpdateTimer, forMode: .common)
        scheduleRefresh()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        signal(SIGTERM, SIG_IGN)
        terminationSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminationSignal?.setEventHandler { NSApp.terminate(nil) }
        terminationSignal?.resume()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        notepad.finishEditing() ? .terminateNow : .terminateCancel
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !smokeTest { showPanel() }
        return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        screenRuler.close()
        colorPicker.close()
        perpetualCalendar.close()
        passwordTool.close()
        networkPathMonitor.cancel()
        networkCheckTimer?.invalidate()
        networkCheck.cancel()
        codexNetworkCheck.cancel()
        vpnRecovery.stop()
        codeActivityTimer?.invalidate()
        tokenUsageTimer?.invalidate()
        timer?.invalidate(); benefitTimer?.invalidate(); updateTimer?.invalidate(); transitionTimer?.invalidate(); client.stop(); benefitClient.stop(); updateClient.stop(); terminationSignal?.cancel()
        hoverWork?.cancel()
        if !smokeTest { savePosition() }
    }
    func scheduleRefresh() {
        timer?.invalidate()
        let refreshTimer = Timer(timeInterval: refreshIntervalSeconds, repeats: true) { [weak self] _ in self?.refreshQuota() }
        timer = refreshTimer
        RunLoop.main.add(refreshTimer, forMode: .common)
    }
    @objc func configureRefreshInterval() {
        menuOpen = true
        hoverWork?.cancel()
        defer { menuOpen = false; handleHover(panel.frame.contains(NSEvent.mouseLocation)) }
        let alert = NSAlert()
        alert.messageText = tr("自动刷新间隔", "Refresh interval")
        alert.informativeText = tr("输入 5–3600 秒。保存后立即生效，并在下次启动时保留。", "Enter 5–3600 seconds. Changes apply immediately and are saved.")
        let input = NSTextField(string: String(Int(refreshIntervalSeconds)))
        input.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = input
        alert.addButton(withTitle: tr("保存", "Save"))
        alert.addButton(withTitle: tr("取消", "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            guard let seconds = Double(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                  seconds.isFinite, seconds >= 5, seconds <= 3600 else {
                alert.informativeText = tr("请输入 5 到 3600 之间的秒数。", "Enter a value between 5 and 3600 seconds."); continue
            }
            UserDefaults.standard.set(seconds.rounded(), forKey: "refreshIntervalSeconds")
            scheduleRefresh()
            render()
            refresh()
            break
        }
    }
    @objc func refresh() {
        refreshCodeActivity()
        benefitClient.refresh()
        refreshQuota()
    }
    func refreshQuota() {
        if !smokeTest { refreshNetworkHealth() }
        guard !state.refreshing else { return }
        state.refreshing = true; render(); client.refresh()
    }
    private func monitorNetwork() {
        networkPathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            // Discard probes started on the old route, then test the new route.
            self.networkCheck.cancel()
            self.codexNetworkCheck.cancel()
            self.vpnRecovery.networkRouteChanged()
            if path.status != .satisfied { self.state.internetReachable = false }
            self.render()
            self.refreshNetworkHealth()
        }
        networkPathMonitor.start(queue: .main)
        // Internet access can fail while a Wi-Fi or Ethernet route remains active.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refreshNetworkHealth() }
        timer.tolerance = 3
        networkCheckTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func refreshNetworkHealth() {
        networkCheck.check { [weak self] reachable in
            guard let self else { return }
            let changed = self.state.internetReachable != reachable
            self.state.internetReachable = reachable
            if reachable && self.state.quotaMayHaveNetworkFailure {
                self.codexNetworkCheck.check { [weak self] codexReachable in
                    guard let self, self.state.internetReachable == true, self.state.quotaMayHaveNetworkFailure else { return }
                    self.vpnRecovery.networkCheckCompleted(reachable: codexReachable, target: .codex)
                }
            } else {
                self.codexNetworkCheck.cancel()
                self.vpnRecovery.networkCheckCompleted(reachable: reachable)
            }
            if changed { self.render() }
        }
    }
    func showPanel() {
        setExpanded(!autoCollapseEnabled)
        panel.orderFrontRegardless()
        surface.refreshFloatingEffects()
    }
    func savePosition() {
        UserDefaults.standard.set([capsuleFrame.minX, capsuleFrame.minY], forKey: "capsuleOrigin")
        UserDefaults.standard.set(Double(capsuleFrame.width), forKey: "capsuleWidth")
        UserDefaults.standard.set(Double(capsuleFrame.height), forKey: "capsuleHeight")
    }
    @objc func togglePanel() {
        reasonPopover?.close()
        hoverWork?.cancel()
        if panel.isVisible {
            panel.orderOut(nil)
            setExpanded(false)
            surface.refreshFloatingEffects()
        } else { showPanel() }
    }
    @objc func changeFloatingEffect(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let effect = FloatingEffect(rawValue: raw),
              effect != floatingEffect else { return }
        floatingEffect = effect
        if !smokeTest { UserDefaults.standard.set(raw, forKey: FloatingEffect.preferenceKey) }
        hoverWork?.cancel()
        surface.setFloatingEffect(effect)
        setExpanded(panel.isVisible && autoCollapseEnabled ? false : expanded)
        surface.refreshFloatingEffects()
    }
    @objc func togglePinned() {
        state.pinned.toggle(); UserDefaults.standard.set(state.pinned, forKey: "pinned")
        panel.level = state.pinned ? .floating : .normal; render()
    }
    @objc func toggleAutoCollapse() {
        hoverWork?.cancel(); hoverWork = nil
        UserDefaults.standard.set(!autoCollapseEnabled, forKey: "autoCollapseEnabled")
        if !autoCollapseEnabled { setExpanded(true) }
        else { handleHover(panel.frame.contains(NSEvent.mouseLocation)) }
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp, let button = statusItem.button {
            menuOpen = true
            makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            menuOpen = false; handleHover(panel.frame.contains(NSEvent.mouseLocation))
        } else { togglePanel() }
    }
    @objc func showMenu(_ sender: NSButton) {
        menuOpen = true; hoverWork?.cancel()
        makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
        menuOpen = false; handleHover(panel.frame.contains(NSEvent.mouseLocation))
    }
    @objc func checkForUpdates() {
        if let available = state.availableVersion, let version = AppVersion(available) {
            downloadAndInstall(version)
        } else {
            performUpdateCheck(showResult: true)
        }
    }
    func performUpdateCheck(showResult: Bool) {
        guard !state.checkingForUpdate && !state.installingUpdate else { return }
        state.checkingForUpdate = true
        render()
        updateClient.checkVersion { [weak self] result in
            guard let self else { return }
            self.state.checkingForUpdate = false
            switch result {
            case .success(let remote):
                let current = AppVersion(currentAppVersion)!
                self.state.availableVersion = remote > current ? remote.string : nil
                self.render()
                if showResult {
                    if remote > current { self.downloadAndInstall(remote) }
                    else { self.showUpdateMessage(title: tr("已是最新版本", "You're up to date"), message: tr("当前版本为 \(appVersionLabel(currentAppVersion))。", "Codex Quota \(appVersionLabel(currentAppVersion)) is the latest version.")) }
                }
            case .failure(let error):
                self.render()
                if showResult { self.showUpdateMessage(title: tr("无法检查更新", "Unable to Check for Updates"), message: error.localizedDescription) }
            }
        }
    }
    func downloadAndInstall(_ version: AppVersion) {
        guard !state.installingUpdate else { return }
        state.installingUpdate = true
        render()
        updateClient.download(version: version) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.state.installingUpdate = false
                self.render()
                self.showUpdateMessage(title: tr("更新失败", "Update Failed"), message: error.localizedDescription)
            case .success(let dmg):
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let prepared = try UpdateInstaller.prepare(dmg: dmg, version: version)
                        DispatchQueue.main.async {
                            do {
                                try UpdateInstaller.launchInstaller(prepared)
                                NSApp.terminate(nil)
                            } catch {
                                try? FileManager.default.removeItem(at: prepared.staged)
                                self.finishUpdateFailure(error)
                            }
                        }
                    } catch {
                        DispatchQueue.main.async { self.finishUpdateFailure(error) }
                    }
                }
            }
        }
    }
    func finishUpdateFailure(_ error: Error) {
        state.installingUpdate = false
        render()
        showUpdateMessage(title: tr("更新失败", "Update Failed"), message: error.localizedDescription)
    }
    func showUpdateMessage(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: tr("好", "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    func showForecastReason(_ sender: NSButton) {
        if let popover = reasonPopover { popover.performClose(sender); return }
        guard let reason = state.benefitResetReason else { return }
        hoverWork?.cancel()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.appearance = surface.effectiveAppearance
        popover.contentViewController = ForecastReasonController(reason: reason)
        popover.delegate = self
        reasonPopover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }
    func popoverDidClose(_ notification: Notification) {
        reasonPopover = nil
        render()
        handleHover(panel.frame.contains(NSEvent.mouseLocation))
    }
    func addDisplayPreferences(to menu: NSMenu) {
        let language = NSMenuItem(title: tr("语言", "Language"), action: nil, keyEquivalent: "")
        let languages = NSMenu()
        for (code, title) in [("zh", "中文"), ("en", "English")] {
            let item = NSMenuItem(title: title, action: #selector(changeLanguage(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = code
            item.state = (usesEnglish ? code == "en" : code == "zh") ? .on : .off
            languages.addItem(item)
        }
        language.submenu = languages; menu.addItem(language)
        let appearance = NSMenuItem(title: tr("外观", "Appearance"), action: nil, keyEquivalent: "")
        let appearances = NSMenu()
        let themeOptions: [(DisplayTheme, String)] = [
            (.system, tr("跟随系统", "System")),
            (.light, tr("浅色", "Light")),
            (.dark, tr("深色", "Dark"))
        ]
        for (theme, title) in themeOptions {
            let item = NSMenuItem(title: title, action: #selector(changeTheme(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = theme.rawValue
            item.state = displayTheme == theme ? .on : .off
            appearances.addItem(item)
        }
        appearance.submenu = appearances; menu.addItem(appearance)
        let zone = NSMenuItem(title: tr("时区", "Time zone") + " · " + displayTimeZone.identifier, action: nil, keyEquivalent: "")
        let zones = NSMenu()
        let system = NSMenuItem(title: tr("跟随系统", "System time zone"), action: #selector(changeTimeZone(_:)), keyEquivalent: "")
        system.target = self; system.representedObject = ""
        system.state = UserDefaults.standard.string(forKey: "displayTimeZone") == nil ? .on : .off
        zones.addItem(system)
        var groups: [String: NSMenu] = [:]
        for identifier in Set(TimeZone.knownTimeZoneIdentifiers + ["UTC"]).sorted() {
            let region = identifier.components(separatedBy: "/").first!
            if groups[region] == nil {
                let group = NSMenuItem(title: region, action: nil, keyEquivalent: "")
                let submenu = NSMenu(); group.submenu = submenu
                zones.addItem(group); groups[region] = submenu
            }
            let item = NSMenuItem(title: identifier, action: #selector(changeTimeZone(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = identifier
            item.state = UserDefaults.standard.string(forKey: "displayTimeZone") == identifier ? .on : .off
            groups[region]?.addItem(item)
        }
        zone.submenu = zones; menu.addItem(zone)
    }
    @objc func changeLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String, ["zh", "en"].contains(code) else { return }
        UserDefaults.standard.set(code, forKey: "displayLanguage")
        notepad.updateTitle()
        render()
    }
    @objc func changeTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let theme = DisplayTheme(rawValue: raw) else { return }
        UserDefaults.standard.set(theme.rawValue, forKey: "displayTheme")
        NSApp.appearance = configuredAppearance
        panel.appearance = configuredAppearance
        surface.appearance = configuredAppearance
        render()
    }
    @objc func changeTimeZone(_ sender: NSMenuItem) {
        guard let identifier = sender.representedObject as? String else { return }
        if identifier.isEmpty { UserDefaults.standard.removeObject(forKey: "displayTimeZone") }
        else if TimeZone(identifier: identifier) != nil { UserDefaults.standard.set(identifier, forKey: "displayTimeZone") }
        render()
        refreshCodeActivity()
    }
    @objc func refreshCodeActivity() {
        refreshTokenUsage()
        if let snapshot = state.codeActivity,
           snapshot.timeZone != displayTimeZone || !CodeActivityScanner.dayInterval(Date(), zone: displayTimeZone).contains(snapshot.date) {
            state.codeActivity = nil
            state.codeActivityError = nil
            render()
        }
        codeActivityClient.refresh()
    }
    func refreshTokenUsage() {
        if let snapshot = state.tokenUsage, Date() < snapshot.day.start || Date() >= snapshot.day.end {
            state.tokenUsage = nil; state.tokenUsageError = nil; render()
        }
        tokenUsageClient.refresh()
    }
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [(panel.isVisible ? tr("隐藏小窗", "Hide panel") : tr("显示小窗", "Show panel"), #selector(togglePanel)), (tr("立即刷新", "Refresh now"), #selector(refresh)), (tr("小窗始终置顶", "Always on top"), #selector(togglePinned)), (tr("自动收起浮窗", "Auto-collapse floating window"), #selector(toggleAutoCollapse))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            if action == #selector(togglePinned) { item.state = state.pinned ? .on : .off }
            if action == #selector(toggleAutoCollapse) { item.state = autoCollapseEnabled ? .on : .off }
            if action == #selector(refresh) { item.isEnabled = !state.refreshing }
            menu.addItem(item)
        }
        let effects = NSMenu()
        for effect in FloatingEffect.allCases {
            let item = NSMenuItem(title: effect.title, action: #selector(changeFloatingEffect(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = effect.rawValue
            item.state = effect == floatingEffect ? .on : .off
            effects.addItem(item)
            if effect == .classic { effects.addItem(.separator()) }
        }
        let effectMenu = NSMenuItem(title: tr("悬浮窗效果", "Floating Window Effect"), action: nil, keyEquivalent: "")
        effectMenu.submenu = effects
        menu.addItem(effectMenu)
        menu.autoenablesItems = false
        menu.addItem(.separator())
        let versionItem = NSMenuItem(title: tr("当前版本", "Current version") + " · " + appVersionLabel(currentAppVersion), action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)
        let updateTitle: String
        if state.installingUpdate { updateTitle = tr("正在安装更新…", "Installing Update…") }
        else if state.checkingForUpdate { updateTitle = tr("正在检查更新…", "Checking for Updates…") }
        else if let version = state.availableVersion { updateTitle = tr("更新到 \(appVersionLabel(version))…", "Update to \(appVersionLabel(version))…") }
        else { updateTitle = tr("检查更新…", "Check for Updates…") }
        let updateItem = NSMenuItem(title: updateTitle, action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        updateItem.isEnabled = !state.checkingForUpdate && !state.installingUpdate
        menu.addItem(updateItem)
        menu.addItem(.separator())
        addDisplayPreferences(to: menu)
        let interval = NSMenuItem(title: tr("刷新间隔…", "Refresh interval…") + " (\(Int(refreshIntervalSeconds))s)", action: #selector(configureRefreshInterval), keyEquivalent: "")
        interval.target = self
        menu.addItem(interval)
        let hint = NSMenuItem(title: refreshIntervalLabel, action: nil, keyEquivalent: "")
        hint.isEnabled = false; menu.addItem(hint)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: tr("退出 Codex Quota", "Quit Codex Quota"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self; menu.addItem(quitItem)
        return menu
    }
    func handleHover(_ inside: Bool) {
        hoverWork?.cancel()
        guard !dragging && !menuOpen && reasonPopover == nil else { return }
        if !autoCollapseEnabled {
            if panel.isVisible { setExpanded(true) }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, !self.dragging, !self.menuOpen, self.reasonPopover == nil, self.panel.isVisible else { return }
            guard autoCollapseEnabled else { self.setExpanded(true); return }
            let stillInside = self.panel.frame.contains(NSEvent.mouseLocation)
            if inside && stillInside { self.setExpanded(true, animated: true) }
            if !inside && !stillInside { self.setExpanded(false, animated: true) }
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.10 : 0.32), execute: work)
    }
    func targetFrame(expand: Bool) -> NSRect {
        let capsuleSize = surface.capsule.frame.size
        let area = (NSScreen.screens.first { $0.visibleFrame.intersects(capsuleFrame) } ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        if expand { surface.card.fit(to: area.size) }
        let panelSize = expand ? surface.card.frame.size : capsuleSize
        let layout = quotaFrame(anchor: capsuleFrame, capsuleSize: capsuleSize, panelSize: panelSize, area: area)
        surface.anchorRight = layout.anchorRight
        capsuleFrame = layout.capsuleFrame
        return layout.frame
    }
    func setExpanded(_ expand: Bool, animated: Bool = false) {
        let changed = expanded != expand
        expanded = expand
        let previousCapsuleFrame = capsuleFrame
        let target = targetFrame(expand: expand)
        if !changed && panel.frame == target {
            if capsuleFrame != previousCapsuleFrame && !smokeTest { savePosition() }
            return
        }
        transitionTimer?.invalidate()
        transitionTimer = nil
        surface.prepareImmediateLayout(expand: expand)
        panel.hasShadow = expand
        let start = panel.frame
        let cardAlpha = surface.card.alphaValue
        let capsuleAlpha = surface.capsule.alphaValue
        let finish = { [weak self] in
            guard let self = self else { return }
            self.panel.setFrame(target, display: true)
            self.surface.card.alphaValue = expand ? 1 : 0
            self.surface.capsule.alphaValue = expand ? 0 : 1
            self.surface.finishImmediateLayout()
            if !self.smokeTest { self.savePosition() }
        }
        guard animated && !dragging && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            finish(); return
        }
        let started = ProcessInfo.processInfo.systemUptime
        let duration = expand ? 0.52 : 0.42
        let itemAlphas = surface.card.subviews.map { $0.alphaValue }
        let itemTransforms = surface.card.subviews.map { $0.layer?.affineTransform() ?? .identity }
        for view in surface.card.subviews { view.wantsLayer = true }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            let t = min(1, (ProcessInfo.processInfo.systemUptime - started) / duration)
            // Monotonic easing reaches the exact frame without overshoot, so
            // the left and right borders never rebound after expansion.
            let eased = 1 - pow(1 - t, 4)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * eased }
            self.panel.setFrame(NSRect(x: mix(start.minX, target.minX), y: mix(start.minY, target.minY),
                                       width: mix(start.width, target.width), height: mix(start.height, target.height)), display: true)
            let fade = min(1, t * (expand ? 3 : 2.5))
            self.surface.card.alphaValue = cardAlpha + ((expand ? 1 : 0) - cardAlpha) * fade
            self.surface.capsule.alphaValue = capsuleAlpha + ((expand ? 0 : 1) - capsuleAlpha) * min(1, t * 4)
            self.surface.needsDisplay = true
            for (index, view) in self.surface.card.subviews.enumerated() {
                let delay = min(0.28, Double(view.frame.minY / self.surface.card.contentHeight) * 0.28)
                let local = max(0, min(1, (t - delay) / (1 - delay)))
                let reveal = 1 - pow(1 - local, 3)
                let fromAlpha = cardAlpha < 0.01 ? 0 : itemAlphas[index]
                view.alphaValue = expand ? fromAlpha + (1 - fromAlpha) * reveal : itemAlphas[index] * (1 - reveal)
                let fromY = cardAlpha < 0.01 ? 16 : itemTransforms[index].ty
                let offset = expand ? fromY * (1 - reveal) : fromY - 10 * reveal
                view.layer?.setAffineTransform(CGAffineTransform(translationX: 0, y: offset))
            }
            if t >= 1 { timer.invalidate(); self.transitionTimer = nil; finish() }
        }
        transitionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func render() {
        guard !dragging else { return }
        statusItem.button?.title = state.menuTitle
        let details = state.windows.map { "\($0.name) " + tr("剩余", "remaining") + " \($0.remaining)%" }.joined(separator: " · ")
        let benefit = state.benefitReset.map { "\n" + tr("下次福利重置预测", "Next bonus reset (est.)") + ": \(benefitResetDateLabel($0)) (\(benefitResetStatus($0)))" } ?? ""
        let confidence = state.benefitResetConfidence.map { "\n" + tr("置信度", "Confidence") + ": " + benefitConfidenceLabel($0) } ?? ""
        let update = state.availableVersion.map { "\n" + tr("新版本", "Update available") + ": " + appVersionLabel($0) } ?? ""
        let warning = state.warning.map { usesEnglish && !state.networkUnavailable && !state.hasQuotaNetworkWarning ? "\nQuota unavailable. Please refresh." : "\n\($0)" } ?? ""
        statusItem.button?.toolTip = details + benefit + confidence + update + warning + "\n" + state.freshness + "\n" + displayTimeZone.identifier + "\n" + tr("左键：显示/隐藏小窗；右键：菜单", "Left click: show/hide panel; right click: menu")
        statusItem.button?.setAccessibilityLabel("Codex Quota: " + (details.isEmpty ? tr("暂无数据", "No data") : details))
        // Keep the anchor view alive while the user is reading the popover.
        // Incoming quota/forecast data is rendered after it closes.
        guard reasonPopover == nil else { return }
        surface.update(state: state, target: self, refresh: #selector(refresh), pin: #selector(togglePinned),
                       more: #selector(showMenu(_:)), hide: #selector(togglePanel),
                       update: #selector(checkForUpdates), effect: floatingEffect)
        surface.card.onQuit = { [weak self] in self?.quit() }
        surface.card.onOpenNotepad = { [weak self] in self?.notepad.show() }
        surface.card.onShowReason = { [weak self] sender in self?.showForecastReason(sender) }
        surface.card.onOpenRuler = { [weak self] in self?.screenRuler.toggle() }
        surface.card.onOpenColorPicker = { [weak self] in self?.colorPicker.toggle() }
        surface.card.onOpenCalendar = { [weak self] in self?.perpetualCalendar.toggle() }
        surface.card.onOpenPassword = { [weak self] in self?.passwordTool.show() }
        setExpanded(expanded)
    }
}

if let previewIndex = CommandLine.arguments.firstIndex(of: "--render-previews"), CommandLine.arguments.count > previewIndex + 1 {
    _ = NSApplication.shared
    try renderQuotaPreviews(to: URL(fileURLWithPath: CommandLine.arguments[previewIndex + 1]))
} else if CommandLine.arguments.contains("--ruler-test") {
    _ = NSApplication.shared
    try runScreenRulerTests()
} else if CommandLine.arguments.contains("--color-picker-test") {
    _ = NSApplication.shared
    try runColorPickerTests()
} else if CommandLine.arguments.contains("--calendar-test") {
    _ = NSApplication.shared
    try runPerpetualCalendarTests()
} else if CommandLine.arguments.contains("--password-test") {
    _ = NSApplication.shared
    try runPasswordTests()
} else if CommandLine.arguments.contains("--password-preview") {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let tool = PasswordToolController()
    tool.show()
    withExtendedLifetime(tool) { app.run() }
} else if CommandLine.arguments.contains("--tools-preview") {
    previewScreenRulerTools()
} else if CommandLine.arguments.contains("--panel-behavior-test") {
    _ = NSApplication.shared
    let defaults = UserDefaults.standard
    let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    var panelTestArguments = original
    panelTestArguments[FloatingEffect.preferenceKey] = "electric"
    defaults.setVolatileDomain(panelTestArguments, forName: UserDefaults.argumentDomain)
    precondition(FloatingEffect.selected() == .classic, "A removed effect must fall back to the classic ring")
    panelTestArguments[FloatingEffect.preferenceKey] = "qinghe"
    defaults.setVolatileDomain(panelTestArguments, forName: UserDefaults.argumentDomain)
    precondition(FloatingEffect.selected() == .classic, "The removed Qinghe effect must fall back to the classic ring")
    panelTestArguments[FloatingEffect.preferenceKey] = FloatingEffect.classic.rawValue
    defaults.setVolatileDomain(panelTestArguments, forName: UserDefaults.argumentDomain)
    func setCollapse(_ enabled: Bool) {
        var arguments = panelTestArguments; arguments["autoCollapseEnabled"] = enabled
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }
    let delegate = AppDelegate()
    delegate.state.internetReachable = true
    delegate.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    delegate.capsuleFrame.size = QuotaCapsuleView.fittingSize()
    delegate.panel = NSPanel(contentRect: delegate.capsuleFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    delegate.panel.isReleasedWhenClosed = false
    delegate.panel.level = .floating
    delegate.surface = HoverSurface(frame: delegate.panel.contentView!.bounds)
    delegate.panel.contentView = delegate.surface
    delegate.surface.update(state: delegate.state, target: nil, refresh: nil, pin: nil, more: nil, hide: nil)
    let screen = NSScreen.main!.visibleFrame
    let pointer = NSEvent.mouseLocation
    delegate.capsuleFrame.origin = NSPoint(x: pointer.x > screen.midX ? screen.minX + 10 : screen.maxX - delegate.capsuleFrame.width - 10,
                                          y: pointer.y > screen.midY ? screen.minY + 34 : screen.maxY - 44)
    defer {
        delegate.hoverWork?.cancel(); delegate.transitionTimer?.invalidate()
        delegate.panel.orderOut(nil)
        NSStatusBar.system.removeStatusItem(delegate.statusItem)
        defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain)
    }
    func checkMenu(_ expected: NSControl.StateValue) {
        let item = delegate.makeMenu().items.first { $0.action == #selector(AppDelegate.toggleAutoCollapse) }
        precondition(item?.state == expected)
    }
    setCollapse(false)
    delegate.showPanel(); precondition(delegate.expanded)
    checkHiddenFloatingEffect(in: delegate.surface)
    delegate.handleHover(false); precondition(delegate.expanded)
    delegate.togglePanel(); delegate.togglePanel(); precondition(delegate.expanded)
    checkMenu(.off)
    setCollapse(true)
    checkMenu(.on)
    precondition(!delegate.panel.frame.contains(NSEvent.mouseLocation))
    delegate.handleHover(false)
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    precondition(!delegate.expanded)
    checkVisibleFloatingEffect(in: delegate.surface)

    func showHealth(reachable: Bool, quotaError: String? = nil) {
        delegate.state.internetReachable = reachable
        delegate.state.error = quotaError
        delegate.state.quotaMayHaveNetworkFailure = quotaError != nil
        delegate.render()
        let warns = delegate.statusItem.button!.title.contains("⚠︎")
        precondition(warns == (!reachable || quotaError != nil), "The menu bar must display the current warning")
    }

    showHealth(reachable: false)
    checkPausedFloatingEffect(in: delegate.surface)

    func showRemaining(_ value: Int) {
        delegate.state.windows = [QuotaWindow(["usedPercent": Double(100 - value), "windowDurationMins": 10080] as [String: Any])!]
        delegate.render()
        delegate.surface.layoutSubtreeIfNeeded()
    }

    let loadingFrame = delegate.panel.frame
    for value in [0, 9, 19, 99, 100] {
        showRemaining(value)
        precondition(delegate.panel.frame == loadingFrame && delegate.surface.capsule.frame.size == loadingFrame.size,
                     "The classic window must use its full-quota size at \(value)")
    }
    checkPausedFloatingEffect(in: delegate.surface)
    showHealth(reachable: true, quotaError: "Quota request timed out")
    checkPausedFloatingEffect(in: delegate.surface)
    delegate.state.refreshing = true
    delegate.render()
    checkPausedFloatingEffect(in: delegate.surface)
    delegate.state.refreshing = false
    showHealth(reachable: true)
    checkVisibleFloatingEffect(in: delegate.surface)
    delegate.setExpanded(true, animated: true)
    checkHiddenFloatingEffect(in: delegate.surface)
    delegate.handleHover(false)
    setCollapse(false)
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    precondition(delegate.expanded)
    checkHiddenFloatingEffect(in: delegate.surface)
    print("Passed: menu states, expanded mode, pointer exit, hide/reopen, automatic collapse, fixed ball sizing, and offline pause and resume.")

    setCollapse(true)
    func effectItems() -> [NSMenuItem] {
        let options = delegate.makeMenu().items.compactMap(\.submenu).flatMap(\.items)
        return options.filter { $0.action == #selector(AppDelegate.changeFloatingEffect(_:)) }
    }
    func captureEffect(_ renderer: FloatingEffectRenderer) -> NSBitmapImageRep {
        let bounds = renderer.bounds
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * 2,
                                   pixelsHigh: Int(bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = bounds.size
        renderer.cacheDisplay(in: bounds, to: rep)
        return rep
    }
    func checkReadout(_ rep: NSBitmapImageRep, ink: (CGFloat, CGFloat, CGFloat), offset: CGFloat) {
        let width = rep.pixelsWide, height = rep.pixelsHigh
        var minX = width, maxX = -1, minY = height, maxY = -1
        for y in Int(CGFloat(height) * 0.32)..<Int(CGFloat(height) * 0.68) {
            for x in Int(CGFloat(width) * 0.28)..<Int(CGFloat(width) * 0.72) {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.95,
                      abs(color.redComponent - ink.0) < 0.028, abs(color.greenComponent - ink.1) < 0.028,
                      abs(color.blueComponent - ink.2) < 0.028 else { continue }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        precondition(maxX > minX && maxY > minY, "The number must be visible")
        precondition(abs(minX + maxX - width + 1) <= 4 && abs(CGFloat(minY + maxY - height + 1) + offset * 4) <= 5,
                     "The rendered number must be centered at the expected position")
    }
    let expectedEffects = ["classic", "storm", "reactor", "aurora", "pixel",
                           "blackHole", "prism", "warpGate", "jellyfish", "foxfire"]
    let readoutColors: [FloatingEffect: (CGFloat, CGFloat, CGFloat)] = [
        .classic: (1, 246 / 255, 226 / 255), .storm: (237 / 255, 250 / 255, 1), .reactor: (1, 243 / 255, 218 / 255),
        .aurora: (226 / 255, 1, 243 / 255), .pixel: (233 / 255, 1, 217 / 255),
        .blackHole: (1, 244 / 255, 232 / 255), .prism: (246 / 255, 245 / 255, 1),
        .warpGate: (232 / 255, 1, 1), .jellyfish: (1, 237 / 255, 1), .foxfire: (1, 245 / 255, 217 / 255)
    ]
    precondition(effectItems().compactMap { $0.representedObject as? String } == expectedEffects)
    var fingerprints = Set<Data>()
    delegate.setExpanded(false)
    for effect in FloatingEffect.allCases {
        let item = effectItems().first { $0.representedObject as? String == effect.rawValue }!
        delegate.changeFloatingEffect(item)
        delegate.surface.layoutSubtreeIfNeeded()
        precondition(delegate.surface.capsule.effect == effect && !delegate.expanded)
        let checked = effectItems().filter { $0.state == .on }.compactMap { $0.representedObject as? String }
        precondition(checked == [effect.rawValue])
        let renderer = delegate.surface.capsule.effectRenderer
        precondition(renderer.currentFrame?.visible == true && renderer.currentFrame?.label == "100")

        showHealth(reachable: true, quotaError: "Quota request timed out")
        let paused = renderer.elapsed
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        precondition(renderer.currentFrame?.animates == false && renderer.elapsed == paused)
        showHealth(reachable: false)
        precondition(renderer.currentFrame?.animates == false && renderer.elapsed == paused)
        showHealth(reachable: true, quotaError: "Quota request timed out")
        precondition(renderer.currentFrame?.animates == false && renderer.elapsed == paused,
                     "A passing internet probe must not resume animation while the quota warning is displayed")
        let ink = readoutColors[effect]!
        let fullFrame = delegate.panel.frame
        for value in [0, 9, 19, 99, 100] {
            showRemaining(value)
            precondition(delegate.panel.frame == fullFrame && renderer.frame.size == fullFrame.size
                         && delegate.surface.capsule.effectRenderer === renderer && renderer.currentFrame?.label == String(value),
                         "The \(effect.rawValue) window must keep its full-quota frame at \(value)")
            let rep = captureEffect(renderer)
            checkReadout(rep, ink: ink, offset: renderer.numberOffset)
            let capsule = delegate.surface.capsule!
            precondition(capsule.displayedPeriodLabel == "week" && capsule.bounds.contains(capsule.periodLabelFrame))
            precondition(abs(capsule.periodLabelFrame.maxY - renderer.numberBottom!) < 0.1)
            delegate.state.windows = [QuotaWindow(["usedPercent": Double(100 - value), "windowDurationMins": 300] as [String: Any])!]
            delegate.render()
            delegate.surface.layoutSubtreeIfNeeded()
            precondition(capsule.displayedPeriodLabel == "5h" && capsule.bounds.contains(capsule.periodLabelFrame))
            precondition(abs(capsule.periodLabelFrame.maxY - renderer.numberBottom!) < 0.1)
            let withPeriod = renderer.currentFrame!
            var withoutPeriod = withPeriod
            withoutPeriod.showsPeriod = false
            renderer.update(withoutPeriod)
            precondition(renderer.numberOffset == 0)
            checkReadout(captureEffect(renderer), ink: ink, offset: 0)
            renderer.update(withPeriod)
            precondition(renderer.numberOffset > 0)
            if value == 100 {
                precondition(rep.colorAt(x: 0, y: 0)!.alphaComponent == 0, "The corner must be transparent")
                let image = rep.representation(using: .png, properties: [:])!
                precondition(fingerprints.insert(image).inserted, "Each effect must display distinct artwork")
            }
        }

        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let stillImage = captureEffect(renderer).representation(using: .png, properties: [:])
            var stamps: [TimeInterval] = []
            renderer.onFrame = { stamps.append($0) }
            showHealth(reachable: true)
            let deadline = Date().addingTimeInterval(2)
            while stamps.count < 26 && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            renderer.onFrame = nil
            precondition(renderer.elapsed > paused && stamps.count >= 26, "The neon animation must resume on reconnect")
            precondition(captureEffect(renderer).representation(using: .png, properties: [:]) != stillImage,
                         "The visible artwork must move when the animation resumes")
            let intervals = zip(stamps.dropFirst(4), stamps.dropFirst(3)).map { ($0 - $1) * 1000 }.sorted()
            let median = String(format: "%.1f", intervals[intervals.count / 2])
            let p95 = String(format: "%.1f", intervals[Int(Double(intervals.count - 1) * 0.95)])
            print("Floating effect \(effect.rawValue): median frame interval \(median) ms, p95 \(p95) ms.")
        } else {
            showHealth(reachable: true)
        }
    }
    let effectRenderer = delegate.surface.capsule.effectRenderer
    delegate.setExpanded(true)
    precondition(effectRenderer.currentFrame?.visible == false && effectRenderer.currentFrame?.animates == false)
    delegate.changeFloatingEffect(effectItems().first!)
    precondition(delegate.surface.capsule.effect == .classic && effectRenderer.currentFrame?.effect == .classic)
    precondition(effectItems().first?.state == .on)
    print("Passed: ten animated effects, fixed window frames, digits and period labels, transparency and synchronized menu warnings and motion.")

    let notesDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: notesDirectory) }
    let noteURL = notesDirectory.appendingPathComponent("Notepad.md")
    let testClipboard = NSPasteboard.withUniqueName()
    defer { testClipboard.releaseGlobally() }
    let notepad = NotepadController(fileURL: noteURL, clipboard: testClipboard)
    notepad.show()
    func modeButton(_ window: NSWindow) -> NSButton {
        let controls = window.titlebarAccessoryViewControllers.flatMap { $0.view.subviews }
        guard controls.count == 1, let button = controls.first as? NSButton else {
            fatalError("Notepad must have one mode button")
        }
        return button
    }
    func toggleNoteMode(_ window: NSWindow) {
        modeButton(window).performClick(nil)
    }
    func checkModeButton(_ window: NSWindow, editing: Bool) {
        let button = modeButton(window)
        let hint = editing ? tr("切换到预览模式", "Switch to Preview Mode") : tr("切换到编辑模式", "Switch to Edit Mode")
        precondition(button.title.isEmpty && button.imagePosition == .imageOnly && button.image != nil && !button.isBordered)
        precondition(button.toolTip == hint && button.accessibilityLabel() == hint)
        guard let closeButton = window.standardWindowButton(.closeButton) else {
            fatalError("Notepad must have a standard title bar")
        }
        let frame = button.convert(button.bounds, to: nil)
        let closeFrame = closeButton.convert(closeButton.bounds, to: nil)
        precondition(abs(frame.midY - closeFrame.midY - 1) <= 0.5, "Mode button glyph must align with the window controls")
        precondition(abs(window.frame.width - frame.maxX - 10) <= 0.5, "Mode button must keep its right inset")
    }
    func noteEditor(_ window: NSWindow) -> NSTextView? {
        let split = window.contentView as? NSSplitView
        return (split?.arrangedSubviews.first as? NSScrollView)?.documentView as? NSTextView
    }
    func expectPreview(_ view: WKWebView, _ condition: String) {
        var matched = false
        var evaluating = false
        let deadline = Date().addingTimeInterval(6)
        while !matched && Date() < deadline {
            if !evaluating {
                evaluating = true
                view.evaluateJavaScript(condition) { result, _ in
                    evaluating = false
                    matched = result as? Bool == true
                }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        precondition(matched, "Markdown preview did not match: \(condition)")
    }
    final class ImageDrop: NSObject, NSDraggingInfo {
        let draggingLocation: NSPoint
        let draggingPasteboard: NSPasteboard
        let draggingDestinationWindow: NSWindow?
        let draggingSourceOperationMask: NSDragOperation = .copy
        let draggedImageLocation = NSPoint.zero
        let draggedImage: NSImage? = nil
        let draggingSource: Any? = nil
        let draggingSequenceNumber = 0
        let springLoadingHighlight: NSSpringLoadingHighlight = .none
        var draggingFormation: NSDraggingFormation = .default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1

        init(window: NSWindow, location: NSPoint, pasteboard: NSPasteboard) {
            draggingDestinationWindow = window
            draggingLocation = location
            draggingPasteboard = pasteboard
        }

        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
                                    classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }
    guard let noteWindow = notepad.window, let split = noteWindow.contentView as? NSSplitView,
          let preview = split.arrangedSubviews.first as? WKWebView else { fatalError("Notepad must open in preview mode") }
    checkModeButton(noteWindow, editing: false)
    precondition(split.arrangedSubviews.count == 1)
    precondition(preview.frame.size == split.bounds.size)
    noteWindow.setContentSize(NSSize(width: 494, height: 342))
    let previewFrame = noteWindow.frame
    toggleNoteMode(noteWindow)
    guard let editor = noteEditor(noteWindow) else { fatalError("Edit mode must show the Markdown source") }
    checkModeButton(noteWindow, editing: true)
    precondition(noteWindow.frame.width > previewFrame.width)
    precondition(split.arrangedSubviews.count == 2 && split.arrangedSubviews.last === preview)
    precondition(preview.frame.minX > editor.enclosingScrollView!.frame.minX && preview.frame.width > 200)
    precondition(noteWindow.isVisible && editor.isEditable && !editor.isRichText && editor.string.isEmpty)
    let paragraph = String(repeating: "Review the draft. ", count: 10) + "Done."
    let draft = "  工作记录  \n\n  " + paragraph + "  "
    editor.insertText(draft, replacementRange: NSRange(location: 0, length: 0))
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    let autoSaved = try String(contentsOf: noteURL, encoding: .utf8)
    precondition(autoSaved == draft && !noteWindow.isDocumentEdited)

    let layout = editor.layoutManager!
    let container = editor.textContainer!
    func clickNoteLine(at character: Int, count: Int = 2) {
        let glyph = layout.glyphRange(forCharacterRange: NSRange(location: character, length: 1), actualCharacterRange: nil)
        let line = layout.lineFragmentRect(forGlyphAt: glyph.location, effectiveRange: nil)
        let point = editor.convert(NSPoint(x: editor.bounds.maxX - 20, y: editor.textContainerOrigin.y + line.midY), to: nil)
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                       windowNumber: noteWindow.windowNumber, context: nil, eventNumber: 0,
                                       clickCount: count, pressure: 1)!
        editor.mouseDown(with: click)
    }
    clickNoteLine(at: 2)
    precondition(editor.selectedRange() == NSRange(location: 2, length: 4), "Double-click must select only the line contents")
    precondition(testClipboard.string(forType: .string) == "工作记录", "Double-click must copy the line contents")
    let selectedGlyphs = layout.glyphRange(forCharacterRange: editor.selectedRange(), actualCharacterRange: nil)
    var highlight = NSRect.null
    layout.enumerateEnclosingRects(forGlyphRange: selectedGlyphs, withinSelectedGlyphRange: selectedGlyphs, in: container) { rect, _ in
        highlight = highlight.union(rect)
    }
    precondition(!highlight.isNull && highlight.maxX < container.size.width / 2, "The highlight must stop at the text edge")
    clickNoteLine(at: 2, count: 3)
    precondition(editor.selectedRange() == NSRange(location: 2, length: 4))
    clickNoteLine(at: 9)
    precondition(editor.selectedRange().length == 0, "An empty line must not have a highlight")
    precondition(testClipboard.string(forType: .string) == "工作记录", "Double-clicking a blank line must preserve the clipboard")
    let finalCharacter = (draft as NSString).length - 3
    clickNoteLine(at: finalCharacter)
    let finalRow = editor.selectedRange()
    precondition(finalRow.length > 0 && finalRow.location > 10 && NSMaxRange(finalRow) == finalCharacter + 1,
                 "Double-click on wrapped text must select only the displayed row")
    let selectAll = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                     timestamp: 0, windowNumber: noteWindow.windowNumber, context: nil,
                                     characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
    precondition(noteWindow.performKeyEquivalent(with: selectAll) && editor.selectedRange().length == (draft as NSString).length)
    editor.copy(nil)
    precondition(testClipboard.string(forType: .string) == "工作记录\n\n" + paragraph,
                 "Multiline copy must trim every line and preserve the line breaks")
    editor.setSelectedRange(NSRange(location: (draft as NSString).length, length: 0))
    let additionalText = "\n\n## 下一步\n\n- [x] **完成**\n\n<script>document.body.remove()</script>\n"
    editor.insertText(additionalText, replacementRange: editor.selectedRange())
    expectPreview(preview, "document.querySelector('h2')?.textContent === '下一步' && document.querySelector('input:checked') !== null && document.querySelector('strong')?.textContent === '完成' && document.querySelector('script') === null")
    let originalImage = notesDirectory.appendingPathComponent("截图 [1].png")
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try bitmap.representation(using: .png, properties: [:])!.write(to: originalImage)
    precondition(editor.registeredDraggedTypes.contains(.fileURL))
    testClipboard.clearContents()
    precondition(testClipboard.writeObjects([originalImage as NSURL]))
    layout.ensureLayout(for: container)
    let dropPoint = NSPoint(x: editor.textContainerOrigin.x, y: editor.textContainerOrigin.y + layout.extraLineFragmentRect.midY)
    let drop = ImageDrop(window: noteWindow, location: editor.convert(dropPoint, to: nil), pasteboard: testClipboard)
    precondition(editor.draggingEntered(drop) == .copy && editor.prepareForDragOperation(drop) && editor.performDragOperation(drop))
    try FileManager.default.removeItem(at: originalImage)
    expectPreview(preview, "document.images.length === 1 && document.images[0].naturalWidth === 8 && document.images[0].alt === '截图 [1]'")
    let markdownWithImage = editor.string
    precondition(markdownWithImage.hasPrefix(draft + additionalText) && markdownWithImage.contains("](Notepad%20Images/"))
    noteWindow.setContentSize(NSSize(width: 704, height: 380))
    let editSize = noteWindow.frame.size
    toggleNoteMode(noteWindow)
    precondition(split.arrangedSubviews.count == 1 && split.arrangedSubviews.first === preview)
    precondition(preview.frame.size == split.bounds.size)
    precondition(noteWindow.frame == previewFrame)
    checkModeButton(noteWindow, editing: false)
    toggleNoteMode(noteWindow)
    precondition(noteWindow.frame.size == editSize)
    precondition(noteEditor(noteWindow) === editor && editor.string == markdownWithImage)
    noteWindow.performClose(nil)
    precondition(!noteWindow.isVisible)
    notepad.show()
    checkModeButton(noteWindow, editing: false)
    precondition(noteEditor(noteWindow) == nil && noteWindow.frame == previewFrame)
    noteWindow.performClose(nil)
    let reopenedNotepad = NotepadController(fileURL: noteURL, clipboard: testClipboard)
    reopenedNotepad.show()
    let reopenedWindow = reopenedNotepad.window!
    let reopenedPreview = (reopenedWindow.contentView as? NSSplitView)?.arrangedSubviews.first as! WKWebView
    expectPreview(reopenedPreview, "document.images.length === 1 && document.images[0].naturalWidth === 8")
    toggleNoteMode(reopenedWindow)
    precondition(noteEditor(reopenedWindow)?.string == markdownWithImage)
    reopenedWindow.performClose(nil)

    let previousURL = noteURL.deletingPathExtension().appendingPathExtension("txt")
    let previousText = "# 较新的笔记"
    try previousText.write(to: previousURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: noteURL.path)
    let previousNotepad = NotepadController(fileURL: noteURL, clipboard: testClipboard)
    previousNotepad.show()
    toggleNoteMode(previousNotepad.window!)
    let previousEditor = noteEditor(previousNotepad.window!)
    precondition(previousEditor?.string == previousText && previousEditor?.isRichText == false)
    previousEditor?.insertText(additionalText, replacementRange: NSRange(location: (previousText as NSString).length, length: 0))
    previousNotepad.window?.performClose(nil)
    let retainedText = try String(contentsOf: noteURL, encoding: .utf8)
    let updatedText = try String(contentsOf: previousURL, encoding: .utf8)
    precondition(retainedText == markdownWithImage && updatedText == previousText + additionalText)
    print("Passed: Markdown Notepad modes, live preview, images, selection, clipboard, autosave and existing notes.")
} else if CommandLine.arguments.contains("--token-usage-test") {
    try runTokenUsageTests()
} else if CommandLine.arguments.contains("--vpn-recovery-test") {
    try runVPNRecoveryTests()
} else if CommandLine.arguments.contains("--token-usage-scan") {
    let root = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    print("Today's tokens: \(try TokenUsageScanner().scan(root: root).total)")
} else if CommandLine.arguments.contains("--code-activity-test") {
    try runCodeActivityTests()
} else if CommandLine.arguments.contains("--code-activity-scan") {
    let snapshot = CodeActivityScanner.scan(projects: try CodexProjects.read(), zone: displayTimeZone)
    print("Projects=\(snapshot.projectCount) directories=\(snapshot.repositories.count) added=\(snapshot.total.added) modified=\(snapshot.total.modified) deleted=\(snapshot.total.deleted)")
    for repo in snapshot.repositories { print("\(repo.path): commits=\(repo.committed) uncommitted=\(repo.uncommitted) issue=\(repo.issue ?? "none")") }
} else if CommandLine.arguments.contains("--self-test") {
    let originalArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    var testArguments = originalArguments
    testArguments["displayLanguage"] = "zh"
    UserDefaults.standard.setVolatileDomain(testArguments, forName: UserDefaults.argumentDomain)
    func window(_ used: Double, _ minutes: Int) -> [String: Any] { ["usedPercent": used, "windowDurationMins": minutes, "resetsAt": 1789367143.0] }
    precondition(validatedRefreshInterval(0) == 60)
    precondition(validatedRefreshInterval(.nan) == 60)
    precondition(validatedRefreshInterval(4) == 60)
    precondition(validatedRefreshInterval(5) == 5)
    precondition(validatedRefreshInterval(9) == 9)
    precondition(validatedRefreshInterval(3601) == 60)
    precondition(validatedRefreshInterval(10) == 10)
    precondition(validatedRefreshInterval(3600) == 3600)
    precondition(AppVersion("1.0.1")! > AppVersion("1.0.0")!)
    precondition(AppVersion("v1.0.1")! > AppVersion("1.0.0")!)
    precondition(AppVersion("1.10.0")! > AppVersion("1.9.9")!)
    precondition(AppVersion("v1.0.5")?.string == "1.0.5" && AppVersion("v1.0.5")?.releaseTag == "v1.0.5")
    precondition(AppVersion("1.0") == nil && AppVersion("latest") == nil)
    precondition(updateDownloadURL(for: "1.2.3", architecture: "arm64")?.absoluteString == "https://github.com/ccpua/codex-quota/releases/download/v1.2.3/Codex-Quota-1.2.3-arm64.dmg")
    precondition(updateDownloadURL(for: "v1.0.6", architecture: "x86_64")?.absoluteString == "https://github.com/ccpua/codex-quota/releases/download/v1.0.6/Codex-Quota-1.0.6-x86_64.dmg")
    precondition(updateDownloadURL(for: "../bad") == nil)
    precondition(currentAppVersion == "1.1.3")
    let planSnapshot = QuotaSnapshot(["rateLimitsByLimitId": ["codex": ["planType": " Plus ", "primary": window(63, 10080)], "other": ["planType": "pro"]], "rateLimits": ["planType": "free"]])
    precondition(planSnapshot.planType == "plus" && planSnapshot.windows.first?.remaining == 37)
    precondition(QuotaSnapshot(["rateLimits": ["planType": "pro"]]).planType == "pro")
    precondition(QuotaSnapshot(["rateLimitsByLimitId": ["other": ["planType": "pro"]]]).planType == nil)
    for absent: Any in [NSNull(), "", "  ", "unknown", 42] {
        precondition(QuotaSnapshot(["rateLimits": ["planType": absent]]).planType == nil)
    }
    precondition(membershipPlanLabel("plus") == "Plus" && membershipPlanLabel("enterprise") == "Enterprise")
    precondition(membershipPlanLabel(nil) == "—")
    let r = quotaWindows(["rateLimitsByLimitId": ["codex": ["primary": window(63, 10080), "secondary": NSNull()]]])
    precondition(r.count == 1 && r[0].remaining == 37 && r[0].name == "本周额度")
    precondition(quotaWindows([:]).isEmpty)
    precondition(QuotaWindow(window(150, 300))?.remaining == 0)
    precondition(QuotaWindow(window(-3, 300))?.remaining == 100)
    precondition(QuotaWindow(["windowDurationMins": 300]) == nil)
    let both = quotaWindows(["rateLimits": ["primary": window(8, 300), "secondary": window(63, 10080)]])
    precondition(both.count == 2 && both[0].remaining == 92)
    let now = Date(timeIntervalSince1970: 1000)
    precondition(resetCountdown(now.addingTimeInterval(65), now: now) == "2分钟后")
    precondition(resetCountdown(now.addingTimeInterval(-1), now: now) == tr("等待重置", "Awaiting reset"))
    precondition(resetCountdown(nil, now: now) == "")
    let predicted = parseBenefitReset("2026-09-08 10:30:00\n0.29\n无明确预告；基于近期重置间隔推测。\n")!
    var shanghai = Calendar(identifier: .gregorian); shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let predictedParts = shanghai.dateComponents([.year, .month, .day, .hour, .minute, .second], from: predicted.date)
    precondition(predictedParts.year == 2026 && predictedParts.month == 9 && predictedParts.day == 8 && predictedParts.hour == 10 && predictedParts.minute == 30)
    precondition(predicted.confidence == 0.29)
    precondition(predicted.reason == "无明确预告；基于近期重置间隔推测。")
    precondition(benefitConfidenceLabel(predicted.confidence!) == "29%")
    precondition(benefitConfidenceLabel(0) == "0%")
    precondition(benefitConfidenceLabel(1) == "100%")
    precondition(appVersionLabel("1.0.1") == "v1.0.1")
    precondition(appVersionLabel("v1.0.1") == "v1.0.1")
    let legacyPrediction = parseBenefitReset("2026-09-08 10:30:00\n")!
    precondition(legacyPrediction.confidence == nil && legacyPrediction.reason == nil)
    precondition(parseBenefitReset("2026-09-08 10:30:00\r\n0.29\r\nCRLF")?.reason == "CRLF")
    precondition(parseBenefitReset("2026-09-08 10:30:00\n1.01\ninvalid") == nil)
    precondition(parseBenefitReset("not-a-date") == nil)
    precondition(displayFormatter("yyyy-MM-dd HH:mm", zone: TimeZone(identifier: "UTC")!).string(from: predicted.date) == "2026-09-08 02:30")
    precondition(displayFormatter("yyyy-MM-dd HH:mm", zone: TimeZone(identifier: "America/Los_Angeles")!).string(from: predicted.date) == "2026-09-07 19:30")
    let winter = parseBenefitReset("2026-01-08 10:30:00")!
    precondition(displayFormatter("yyyy-MM-dd HH:mm", zone: TimeZone(identifier: "America/Los_Angeles")!).string(from: winter.date) == "2026-01-07 18:30")
    precondition(QuotaDisplayState(windows: both).menuTitle == "Codex 37% week")
    precondition(QuotaDisplayState(windows: both, availableVersion: "1.0.1").menuTitle == "Codex 37% week ↑")
    precondition(QuotaDisplayState(windows: both, error: "离线").menuTitle == "Codex 37% week ⚠︎")
    let shortWindow = QuotaWindow(window(90, 300))!
    precondition(QuotaDisplayState(windows: [shortWindow] + both).menuTitle == "Codex 10% 5h")
    precondition(QuotaDisplayState(error: "离线").menuTitle == "Codex — ⚠︎")
    precondition(QuotaDisplayState(internetReachable: false, refreshing: true).menuTitle == "Codex ··· ⚠︎")
    precondition(!QuotaDisplayState(error: "查询超时", internetReachable: true, quotaMayHaveNetworkFailure: true).animatesFloatingEffect)
    precondition(!QuotaDisplayState(error: "登录失败", internetReachable: true).animatesFloatingEffect)
    precondition(!QuotaDisplayState().animatesFloatingEffect)
    precondition(QuotaDisplayState(internetReachable: true).animatesFloatingEffect)
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let capsuleSize = NSSize(width: 66, height: 34)
    let resizedCapsule = NSSize(width: 84, height: 34)
    let cardSize = NSSize(width: 280, height: 216)
    let leftAnchor = NSRect(origin: NSPoint(x: 20, y: 830), size: capsuleSize)
    let left = quotaFrame(anchor: leftAnchor, capsuleSize: resizedCapsule, panelSize: cardSize, area: screen)
    precondition(!left.anchorRight && left.frame.minX == 20 && left.frame.maxY == 864)
    precondition(left.capsuleFrame.minX == leftAnchor.minX && left.capsuleFrame.size == resizedCapsule)
    let rightAnchor = NSRect(origin: NSPoint(x: screen.maxX - capsuleSize.width - 20, y: 830), size: capsuleSize)
    let right = quotaFrame(anchor: rightAnchor, capsuleSize: resizedCapsule, panelSize: cardSize, area: screen)
    precondition(right.anchorRight && right.frame.maxX == 1420 && right.frame.maxY == 864)
    precondition(right.capsuleFrame.maxX == rightAnchor.maxX && right.capsuleFrame.size == resizedCapsule)
    for origin in [NSPoint(x: -500, y: -200), NSPoint(x: 2000, y: 1200), NSPoint(x: 5, y: 1)] {
        let anchor = NSRect(origin: origin, size: capsuleSize)
        let layout = quotaFrame(anchor: anchor, capsuleSize: resizedCapsule, panelSize: NSSize(width: 280, height: 338), area: screen)
        precondition(screen.contains(layout.frame), "Expanded panel must stay on screen")
        let compact = quotaFrame(anchor: layout.capsuleFrame, capsuleSize: capsuleSize, panelSize: capsuleSize, area: screen)
        precondition(screen.contains(compact.frame) && compact.frame.maxY == layout.frame.maxY)
    }
    testArguments["displayLanguage"] = "en"
    testArguments["displayTimeZone"] = "UTC"
    UserDefaults.standard.setVolatileDomain(testArguments, forName: UserDefaults.argumentDomain)
    precondition(both[0].name == "5-hour")
    precondition(resetCountdown(now.addingTimeInterval(65), now: now) == "in 2m")
    precondition(benefitResetDateLabel(predicted.date) == "9/8 02:30")
    precondition(benefitResetStatus(now, now: now) == "Awaiting new forecast")
    testArguments["displayTheme"] = "light"
    UserDefaults.standard.setVolatileDomain(testArguments, forName: UserDefaults.argumentDomain)
    precondition(displayTheme == .light && configuredAppearance?.name == .aqua)
    testArguments["displayTheme"] = "dark"
    UserDefaults.standard.setVolatileDomain(testArguments, forName: UserDefaults.argumentDomain)
    precondition(displayTheme == .dark && configuredAppearance?.name == .darkAqua)
    testArguments["displayTheme"] = "invalid"
    UserDefaults.standard.setVolatileDomain(testArguments, forName: UserDefaults.argumentDomain)
    precondition(displayTheme == .system && configuredAppearance == nil)
    UserDefaults.standard.setVolatileDomain(originalArguments, forName: UserDefaults.argumentDomain)
    print("Passed: quotas, prediction fields, versions, update URLs, language, appearance modes, Beijing parsing, time zones, DST, countdowns and screen geometry.")
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
    if delegate.smokeTest && !delegate.resultSucceeded { exit(1) }
}
