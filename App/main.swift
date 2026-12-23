import AppKit
import ApplicationServices
import IOKit.pwr_mgt
import ProtectionCore
import ServiceManagement
import SwiftUI
import UserNotifications

private enum TaskState: String, Codable {
    case idle = "空闲"
    case running = "运行中"
    case uncertain = "状态不确定"
    case completed = "已完成"
    case failed = "失败"
}

private struct MonitoredApplication: Identifiable, Codable, Hashable, Sendable {
    var id: String { bundleIdentifier }
    let name: String
    let bundleIdentifier: String
    let path: String
    var enabled: Bool
    var mode: ProtectionMode
    var uncertainMinutes: Int

    static let defaults = [
        MonitoredApplication(name: "ChatGPT", bundleIdentifier: "com.openai.codex", path: "/Applications/ChatGPT.app", enabled: true, mode: .taskAware, uncertainMinutes: -1),
        MonitoredApplication(name: "Codex 命令行", bundleIdentifier: "", path: "codex", enabled: true, mode: .taskAware, uncertainMinutes: -1),
        MonitoredApplication(name: "终端", bundleIdentifier: "com.apple.Terminal", path: "/System/Applications/Utilities/Terminal.app", enabled: false, mode: .foreground, uncertainMinutes: 10)
    ]

}

private struct MonitoredAppState: Identifiable {
    let app: MonitoredApplication
    let isRunning: Bool
    let isFrontmost: Bool
    let requestsProtection: Bool
    var id: String { app.id.isEmpty ? app.path : app.id }
    var taskState: TaskState {
        guard app.enabled else { return .idle }
        switch app.mode {
        case .foreground: return isFrontmost ? .running : .idle
        case .process: return isRunning ? .running : .idle
        case .taskAware: return isRunning ? .uncertain : .idle
        case .manual: return .idle
        }
    }
    var title: String {
        guard app.enabled else { return "监控已关闭" }
        switch app.mode {
        case .foreground: return isFrontmost ? "前台使用中，符合保护条件" : "未在前台"
        case .process: return isRunning ? "程序运行中，符合保护条件" : "程序未运行"
        case .taskAware: return isRunning ? (requestsProtection ? "任务状态不确定，策略允许保护" : "任务状态不确定，当前不自动保护") : "程序未运行"
        case .manual: return "仅手动保护"
        }
    }
}

private struct AgentStatus {
    let runningNames: [String]
    let recentlyWriting: Bool
    let lastWrite: Date?
    let lastWritePath: String?
    let watchedPath: String
    let detectionFailed: Bool
    let recentCodexActivity: Date?

    var isActive: Bool { (!runningNames.isEmpty && recentlyWriting) || (runningNames.contains("Codex 命令行") && recentCodexActivity != nil) }
    var requestsProtection: Bool { isActive || detectionFailed }
    var taskState: TaskState {
        if detectionFailed { return .uncertain }
        if runningNames.isEmpty { return .idle }
        return isActive ? .running : .uncertain
    }
    var summary: String {
        if detectionFailed { return "检测失败，Agent 状态不确定" }
        if runningNames.isEmpty { return "未检测到 Agent 软件" }
        if recentCodexActivity != nil && runningNames.contains("Codex 命令行") { return "检测到 Codex 任务活动" }
        if recentlyWriting { return "检测到近期项目写入：\(runningNames.joined(separator: "、"))" }
        return "已运行但暂未检测到编写：\(runningNames.joined(separator: "、"))"
    }

    static let idle = AgentStatus(runningNames: [], recentlyWriting: false, lastWrite: nil, lastWritePath: nil, watchedPath: "", detectionFailed: false, recentCodexActivity: nil)

    static func detect(root: URL) -> AgentStatus {
        let processResult = ProcessSnapshot.readResult()
        let processes = processResult.processes
        let definitions: [(String, [String])] = [
            ("Claude Code", ["/claude", " claude"]),
            ("Cursor", ["/cursor", " cursor"]),
            ("Windsurf", ["/windsurf", " windsurf"]),
            ("VS Code", ["/visual studio code", "/code helper", " code helper"])
        ]
        var names = Set<String>()
        for process in processes where process.pid != ProcessInfo.processInfo.processIdentifier {
            let lower = process.searchText
            if lower.contains("chatgpt awake") || lower.contains("chatgpt-awake") || lower.contains("合盖防休眠") { continue }
            if process.isChatGPTMainExecutable { names.insert("ChatGPT") }
            if process.isCodexExecutable { names.insert("Codex 命令行") }
            for (name, markers) in definitions where markers.contains(where: { lower.contains($0) }) {
                names.insert(name)
            }
        }
        let sessionActivity = names.contains("Codex 命令行") ? recentCodexSessionActivity(within: 90) : nil
        let write = recentProjectWrite(root: root, within: 90)
        return AgentStatus(runningNames: names.sorted(), recentlyWriting: write.date != nil, lastWrite: write.date, lastWritePath: write.path, watchedPath: root.path, detectionFailed: processResult.failed, recentCodexActivity: sessionActivity)
    }

    private static func recentCodexSessionActivity(within seconds: TimeInterval) -> Date? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions")
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        let cutoff = Date().addingTimeInterval(-seconds)
        var newest: Date?
        var inspected = 0
        for case let url as URL in enumerator {
            inspected += 1
            if inspected > 20_000 { break }
            guard url.pathExtension == "jsonl",
                  let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modified = values.contentModificationDate, modified >= cutoff else { continue }
            if newest == nil || modified > newest! { newest = modified }
        }
        return newest
    }

    private static func recentProjectWrite(root: URL, within seconds: TimeInterval) -> (date: Date?, path: String?) {
        let fm = FileManager.default
        // A home-directory crawl can stall the monitor on cloud or system folders.
        // Require a project folder for file-based activity detection.
        if root.standardizedFileURL == fm.homeDirectoryForCurrentUser.standardizedFileURL {
            return (nil, nil)
        }
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return (nil, nil)
        }
        let cutoff = Date().addingTimeInterval(-seconds)
        var newest: (Date, String)?
        var inspected = 0
        for case let url as URL in enumerator {
            inspected += 1
            if inspected > 10_000 { break }
            let path = url.path
            let excludedDirectories = ["/.build/", "/dist/", "/.git/", "/node_modules/", "/DerivedData/", "/Library/"]
            if excludedDirectories.contains(where: { path.contains($0) }) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey]), values.isDirectory != true,
                  let modified = values.contentModificationDate, modified >= cutoff else { continue }
            if newest == nil || modified > newest!.0 { newest = (modified, path) }
        }
        return (newest?.0, newest?.1)
    }
}

private struct ChatGPTAccessibilityStatus {
    let summary: String
    let inspectedButtons: Int
    let candidateStopButtons: Int
    let permissionGranted: Bool

    static let notChecked = ChatGPTAccessibilityStatus(summary: "尚未检查", inspectedButtons: 0, candidateStopButtons: 0, permissionGranted: false)

    static func probe() -> ChatGPTAccessibilityStatus {
        guard AXIsProcessTrusted() else {
            return ChatGPTAccessibilityStatus(summary: "辅助功能权限未开启", inspectedButtons: 0, candidateStopButtons: 0, permissionGranted: false)
        }
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .first(where: { $0.bundleURL?.lastPathComponent == "ChatGPT.app" }) else {
            return ChatGPTAccessibilityStatus(summary: "ChatGPT 主程序未运行", inspectedButtons: 0, candidateStopButtons: 0, permissionGranted: true)
        }
        let application = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.25)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else {
            return ChatGPTAccessibilityStatus(summary: "无法读取 ChatGPT 窗口控件", inspectedButtons: 0, candidateStopButtons: 0, permissionGranted: true)
        }
        var inspected = 0
        var buttonCount = 0
        var candidateCount = 0
        var queue = windows.map { ($0, 0) }
        let deadline = Date().addingTimeInterval(5)
        let markers = ["stop generating", "stop response", "停止生成", "停止回答", "停止响应"]
        while !queue.isEmpty && inspected < 2_000 && Date() < deadline {
            let (element, depth) = queue.removeFirst()
            inspected += 1
            AXUIElementSetMessagingTimeout(element, 0.25)
            var roleValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleValue) == .success,
               let role = roleValue as? String, role == (kAXButtonRole as String) {
                buttonCount += 1
                for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute] {
                    var value: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
                          let label = value as? String else { continue }
                    if markers.contains(where: { label.localizedLowercase.contains($0) }) {
                        candidateCount += 1
                        break
                    }
                }
            }
            guard depth < 12 else { continue }
            var childrenValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenValue) == .success,
               let children = childrenValue as? [AXUIElement] {
                queue.append(contentsOf: children.map { ($0, depth + 1) })
            }
        }
        let summary = !queue.isEmpty ? "控件检查达到时间或数量上限，结果不完整"
            : candidateCount > 0 ? "发现候选生成停止控件，尚未验证任务状态" : "未发现已验证的生成状态控件"
        return ChatGPTAccessibilityStatus(summary: summary, inspectedButtons: buttonCount, candidateStopButtons: candidateCount, permissionGranted: true)
    }
}

private struct PowerStatus {
    let sleepDisabled: String
    let power: String
    let journal: String
    let hasJournal: Bool
    let canEnable: Bool
    let ownedChange: Bool
    let fixedZeroBaseline: Bool

    var isSleepDisabled: Bool {
        sleepDisabled.split(whereSeparator: { $0.isWhitespace }).last == "1"
    }

    var needsBaselineRestore: Bool {
        ownedChange || (fixedZeroBaseline && isSleepDisabled)
    }

    static func read() -> PowerStatus {
        let pmset = command("/usr/bin/pmset", arguments: ["-g"]).output
        let battery = command("/usr/bin/pmset", arguments: ["-g", "batt"]).output
        let sleep = pmset.split(separator: "\n").first(where: { $0.contains("SleepDisabled") }).map(String.init) ?? "SleepDisabled unavailable"
        let source = battery.contains("AC Power") ? "外接电源" : battery.contains("Battery Power") ? "电池供电" : "未知电源"
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/ChatGPTAwake/recovery.json").path
        let hasJournal = FileManager.default.fileExists(atPath: path)
        let record = (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap {
            (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any]
        }
        let ownedChange = (record?["changedByThisTool"] as? Bool == true)
            && (record?["phase"] as? String != "restored")
        let currentValue = sleep.split(whereSeparator: { $0.isWhitespace }).last.flatMap { Int($0) }
        let recordedValue = record?["originalSleepDisabled"] as? Int
        let baselineMatches = currentValue != nil && recordedValue == currentValue
        // The baseline remains valid while the journal is enabled/restoreIntent too.
        let fixedZeroBaseline = hasJournal && recordedValue == 0
        let usableJournal = hasJournal && fixedZeroBaseline && baselineMatches && !ownedChange
        let description: String
        if ownedChange {
            description = "本应用有未恢复改动，请先恢复原设置"
        } else if fixedZeroBaseline && currentValue == 1 {
            description = "固定基线为 0；当前运行值为 1，空闲时将恢复为 0"
        } else if usableJournal {
            description = "恢复基线已保存"
        } else if hasJournal && currentValue != nil && !baselineMatches {
            description = recordedValue == 0 ? "当前值偏离固定基线 0，请恢复固定基线" : "恢复基线无效；项目基线固定为 0"
        } else if hasJournal {
            description = "恢复记录未结束，请更新当前基线"
        } else {
            description = "尚未保存恢复记录"
        }
        return PowerStatus(sleepDisabled: sleep, power: source, journal: description, hasJournal: hasJournal, canEnable: usableJournal, ownedChange: ownedChange, fixedZeroBaseline: fixedZeroBaseline)
    }

    static func helperURL() -> URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/awake-recovery")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        let debug = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/debug/awake-recovery")
        return FileManager.default.isExecutableFile(atPath: debug.path) ? debug : nil
    }

    static func command(_ path: String, arguments: [String]) -> (output: String, exitCode: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            // Drain the pipe while the process runs. `ps` can produce more than a pipe buffer.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (String(data: data, encoding: .utf8) ?? "", process.terminationStatus)
        } catch { return (error.localizedDescription, 1) }
    }
}

private final class PowerAssertionManager {
    private var assertionID: IOPMAssertionID?
    var isActive: Bool { assertionID != nil }

    func setActive(_ enabled: Bool) throws {
        if enabled == isActive { return }
        if enabled {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "ChatGPT Awake: active task or manual idle protection" as CFString,
                &id
            )
            guard result == kIOReturnSuccess else {
                throw NSError(domain: "ChatGPTAwake.PowerAssertion", code: Int(result),
                              userInfo: [NSLocalizedDescriptionKey: "创建普通防休眠请求失败（\(result)）"])
            }
            assertionID = id
        } else if let id = assertionID {
            let result = IOPMAssertionRelease(id)
            guard result == kIOReturnSuccess else {
                throw NSError(domain: "ChatGPTAwake.PowerAssertion", code: Int(result),
                              userInfo: [NSLocalizedDescriptionKey: "释放普通防休眠请求失败（\(result)）"])
            }
            assertionID = nil
        }
    }

    deinit {
        if let assertionID { _ = IOPMAssertionRelease(assertionID) }
    }
}

@MainActor
private final class AppModel: ObservableObject {
    @Published var status = PowerStatus.read()
    @Published var agentStatus = AgentStatus.idle
    @Published var chatGPTAccessibility = ChatGPTAccessibilityStatus.notChecked
    @Published var message = "就绪"
    @Published var pendingAction: String?
    @Published var isWorking = false
    @Published var selectedSection = "概览"
    @Published var automaticProtection = UserDefaults.standard.object(forKey: "automaticProtection") as? Bool ?? true
    @Published var manualIdleProtection = UserDefaults.standard.bool(forKey: "manualIdleProtection")
    @Published private(set) var idleAssertionActive = false
    @Published var watchedPath = UserDefaults.standard.string(forKey: "watchedPath") ?? FileManager.default.homeDirectoryForCurrentUser.path
    @Published var monitoredApps = AppModel.loadApplications()
    @Published var appStates: [MonitoredAppState] = []
    @Published var history: [String] = UserDefaults.standard.stringArray(forKey: "eventHistory") ?? []
    @Published var notificationsEnabled = UserDefaults.standard.object(forKey: "notificationsEnabled") as? Bool ?? true
    @Published var autoStart = SMAppService.mainApp.status == .enabled
    @Published var disconnectGraceMinutes = UserDefaults.standard.object(forKey: "disconnectGraceMinutes") as? Int ?? 1
    private var monitorTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var previousAgentActivity = false
    private var previousTaskStates: [String: TaskState] = [:]
    private var agentDetectionInProgress = false
    private var uncertainSince: [String: Date] = [:]
    private var acDisconnectWork: DispatchWorkItem?
    private var quitAfterRecovery = false
    private var lastPowerWasAC = PowerStatus.read().power == "外接电源"
    private var batteryRecoveryDue = false
    private var nextBatteryRecoveryAttempt = Date.distantPast
    private var nextAutomaticEnableAttempt = Date.distantPast
    private var nextAutomaticRestoreAttempt = Date.distantPast
    private var nextSudoTicketRefresh = Date.distantPast
    private let assertionManager = PowerAssertionManager()

    var agentRequestsProtection: Bool { agentStatus.requestsProtection }

    private static func loadApplications() -> [MonitoredApplication] {
        guard let data = UserDefaults.standard.data(forKey: "monitoredApplications"),
              let apps = try? JSONDecoder().decode([MonitoredApplication].self, from: data) else { return MonitoredApplication.defaults }
        let migrationKey = "activityGatedProtectionMigrationV2"
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return apps }
        let migrated = apps.map { app -> MonitoredApplication in
            var updated = app
            let isBuiltInAgent = app.bundleIdentifier == "com.openai.codex" || (app.bundleIdentifier.isEmpty && app.path == "codex")
            if isBuiltInAgent && app.mode != .manual {
                updated.mode = .taskAware
                updated.uncertainMinutes = -1
            }
            return updated
        }
        if let migratedData = try? JSONEncoder().encode(migrated) {
            UserDefaults.standard.set(migratedData, forKey: "monitoredApplications")
            UserDefaults.standard.set(true, forKey: migrationKey)
        }
        return migrated
    }

    init() {
        if !FileManager.default.fileExists(atPath: watchedPath) {
            watchedPath = FileManager.default.homeDirectoryForCurrentUser.path
        }
        refreshAgentStatus()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for notification in [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification
        ] {
            let observer = workspaceCenter.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refreshAgentStatus()
                    self.refreshApplicationStates()
                }
            }
            workspaceObservers.append(observer)
        }
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAgentStatus(); self?.refreshApplicationStates() }
        }
        refreshApplicationStates()
        appendHistory("应用已启动")
    }

    func refresh() { status = .read(); message = "状态已刷新"; appendHistory("刷新系统状态") }

    func appendHistory(_ entry: String) {
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        history.insert("\(stamp)  \(entry)", at: 0)
        history = Array(history.prefix(100))
        UserDefaults.standard.set(history, forKey: "eventHistory")
    }

    func clearHistory() {
        history.removeAll()
        UserDefaults.standard.removeObject(forKey: "eventHistory")
    }

    func setNotifications(_ enabled: Bool) {
        notificationsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "notificationsEnabled")
    }

    func setAutoStart(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            message = "请先安装应用，再设置登录启动。"
            return
        }
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            autoStart = SMAppService.mainApp.status == .enabled
            message = autoStart == enabled ? (enabled ? "已开启登录启动" : "已关闭登录启动") : "登录启动需要在系统设置中批准。"
            appendHistory(message)
        } catch {
            autoStart = SMAppService.mainApp.status == .enabled
            message = "设置登录启动失败：\(error.localizedDescription)"
            appendHistory(message)
        }
    }

    func setDisconnectGraceMinutes(_ value: Int) {
        disconnectGraceMinutes = value
        UserDefaults.standard.set(value, forKey: "disconnectGraceMinutes")
    }

    func refreshAgentStatus() {
        guard !agentDetectionInProgress else { return }
        agentDetectionInProgress = true
        let root = URL(fileURLWithPath: watchedPath)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let detected = AgentStatus.detect(root: root)
            Task { @MainActor in
                guard let self else { return }
                self.agentDetectionInProgress = false
                self.agentStatus = detected
                if self.previousAgentActivity != detected.isActive {
                    self.appendHistory(detected.isActive
                        ? "Agent 活动开始：\(detected.summary)（进程/本地文件时间）"
                        : "Agent 近期活动结束或超时（进程/本地文件时间）")
                }
                self.previousAgentActivity = detected.isActive
                self.refreshApplicationStates()
            }
        }
    }

    func probeChatGPTAccessibility() {
        chatGPTAccessibility = ChatGPTAccessibilityStatus(summary: "正在检查控件…", inspectedButtons: 0, candidateStopButtons: 0, permissionGranted: AXIsProcessTrusted())
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = ChatGPTAccessibilityStatus.probe()
            Task { @MainActor in self?.chatGPTAccessibility = result }
        }
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    func refreshApplicationStates() {
        status = .read()
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let runningIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let codexRunning = AgentStatus.codexProcessIsRunning()
        let terminalTaskRunning = AgentStatus.terminalTaskIsRunning()
        let now = Date()
        let states = monitoredApps.map { app -> MonitoredAppState in
            let running: Bool
            if app.bundleIdentifier.isEmpty {
                running = app.path == "codex" ? codexRunning : false
            } else if app.bundleIdentifier == "com.apple.Terminal" {
                running = runningIDs.contains(app.bundleIdentifier) || terminalTaskRunning
            } else {
                running = runningIDs.contains(app.bundleIdentifier)
            }
            let id = app.bundleIdentifier.isEmpty ? app.path : app.bundleIdentifier
            if app.enabled && app.mode == .taskAware && running {
                uncertainSince[id, default: now] = uncertainSince[id] ?? now
            } else {
                uncertainSince.removeValue(forKey: id)
            }
            let requestsProtection = ProtectionDecision.requestsProtection(
                enabled: app.enabled, mode: app.mode, isRunning: running,
                isFrontmost: frontmostID == app.bundleIdentifier,
                uncertainSince: uncertainSince[id], uncertainMinutes: app.uncertainMinutes, now: now
            )
            return MonitoredAppState(app: app, isRunning: running, isFrontmost: frontmostID == app.bundleIdentifier, requestsProtection: requestsProtection)
        }
        appStates = states
        for state in states where state.app.enabled {
            let current = state.taskState
            if let previous = previousTaskStates[state.id], previous != current {
                appendHistory("\(state.app.name)：\(previous.rawValue) → \(current.rawValue)（\(state.app.mode.rawValue)）")
            }
            previousTaskStates[state.id] = current
        }

        let powerIsAC = status.power == "外接电源"
        if ProtectionDecision.shouldScheduleDisconnectRecovery(wasAC: lastPowerWasAC, isAC: powerIsAC, ownsPowerChange: status.needsBaselineRestore) {
            if notificationsEnabled { notifyPowerDisconnected() }
            acDisconnectWork?.cancel()
            batteryRecoveryDue = false
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.batteryRecoveryDue = true
                self.refreshApplicationStates()
            }
            acDisconnectWork = work
            let delay = Double(max(0, disconnectGraceMinutes * 60))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            message = "外接电源已断开，将在 \(disconnectGraceMinutes) 分钟后恢复原休眠设置。"
            appendHistory("外接电源断开，进入恢复缓冲")
        } else if !powerIsAC && status.needsBaselineRestore && acDisconnectWork == nil {
            // A restart on battery must resume recovery even though no AC transition is observed.
            batteryRecoveryDue = true
        }
        if powerIsAC || !status.needsBaselineRestore {
            acDisconnectWork?.cancel()
            acDisconnectWork = nil
            batteryRecoveryDue = false
            nextBatteryRecoveryAttempt = .distantPast
        }
        lastPowerWasAC = powerIsAC

        if status.ownedChange && !isWorking && now >= nextSudoTicketRefresh {
            nextSudoTicketRefresh = now.addingTimeInterval(60)
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = PowerStatus.command("/usr/bin/sudo", arguments: ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "0"])
                if result.exitCode != 0 {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, !self.isWorking else { return }
                        self.message = "自动 pmset 权限不可用；请安装专用授权规则，或在控制面板手动恢复。"
                    }
                }
            }
        } else if !status.ownedChange {
            nextSudoTicketRefresh = .distantPast
            nextAutomaticRestoreAttempt = .distantPast
        }

        let shouldProtect = powerIsAC && ProtectionDecision.shouldProtect(
            automaticEnabled: automaticProtection,
            agentRequestsProtection: agentRequestsProtection,
            applicationRequests: states.map(\.requestsProtection)
        )
        do {
            let wasActive = assertionManager.isActive
            try assertionManager.setActive(shouldProtect || manualIdleProtection)
            idleAssertionActive = assertionManager.isActive
            if wasActive != idleAssertionActive {
                appendHistory(idleAssertionActive ? "普通防休眠请求已创建" : "普通防休眠请求已释放")
            }
        } catch {
            idleAssertionActive = assertionManager.isActive
            message = error.localizedDescription
        }
        if shouldProtect && !status.isSleepDisabled && !isWorking && now >= nextAutomaticEnableAttempt {
            if status.canEnable && powerIsAC {
                nextAutomaticEnableAttempt = now.addingTimeInterval(60)
                runRecovery("enable", confirmed: true, automatic: true)
            } else {
                message = "有受保护程序正在运行，但自动保护需要外接电源和已保存的恢复基线。"
            }
        } else if ProtectionDecision.shouldRestoreFixedBaseline(
            hasProtectionRequest: shouldProtect,
            isACPower: powerIsAC,
            hasFixedZeroBaseline: status.fixedZeroBaseline,
            currentSleepDisabled: status.isSleepDisabled ? 1 : 0
        ) && !isWorking && now >= nextAutomaticRestoreAttempt {
            nextAutomaticRestoreAttempt = now.addingTimeInterval(30)
            runRecovery("restore", confirmed: true)
        }
        if !powerIsAC && batteryRecoveryDue && status.needsBaselineRestore && !isWorking && now >= nextBatteryRecoveryAttempt {
            nextBatteryRecoveryAttempt = now.addingTimeInterval(30)
            runRecovery("restore", confirmed: true)
        }
    }

    private func notifyPowerDisconnected() {
        let content = UNMutableNotificationContent()
        content.title = "合盖防休眠"
        content.body = "外接电源已断开，\(disconnectGraceMinutes) 分钟后将恢复正常休眠设置。"
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func persistApplications() {
        guard let data = try? JSONEncoder().encode(monitoredApps) else { return }
        UserDefaults.standard.set(data, forKey: "monitoredApplications")
        refreshApplicationStates()
    }

    func addApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsOtherFileTypes = false
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "添加程序"
        guard panel.runModal() == .OK, let url = panel.url,
              let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        if monitoredApps.contains(where: { $0.bundleIdentifier == identifier }) { message = "该程序已在监控列表中。"; return }
        monitoredApps.append(MonitoredApplication(name: name, bundleIdentifier: identifier, path: url.path, enabled: true, mode: .foreground, uncertainMinutes: 10))
        persistApplications()
        message = "已添加程序：\(name)"
    }

    func removeApplication(_ app: MonitoredApplication) {
        monitoredApps.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
        persistApplications()
    }

    func setAutomaticProtection(_ enabled: Bool) {
        automaticProtection = enabled
        UserDefaults.standard.set(enabled, forKey: "automaticProtection")
        message = enabled ? "已开启程序自动保护" : "已关闭程序自动保护"
    }

    func quit() {
        guard !isWorking else { message = "正在执行系统操作，完成后再退出。"; return }
        guard status.ownedChange else {
            NSApplication.shared.terminate(nil)
            return
        }
        quitAfterRecovery = true
        runRecovery("restore", confirmed: true, interactiveAuth: true)
    }

    func setManualIdleProtection(_ enabled: Bool) {
        manualIdleProtection = enabled
        UserDefaults.standard.set(enabled, forKey: "manualIdleProtection")
        refreshApplicationStates()
        if enabled && !idleAssertionActive { return }
        message = enabled ? "手动普通防休眠已开启；合盖保护需单独启用。"
            : idleAssertionActive ? "手动保护已关闭，自动任务仍在保持普通防休眠。" : "手动普通防休眠已关闭。"
        appendHistory(enabled ? "开启手动普通防休眠" : "关闭手动普通防休眠")
    }

    func chooseWatchedFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择监控目录"
        panel.message = "选择 Agent 正在编写的项目目录，应用只读取最近文件修改时间。"
        panel.directoryURL = URL(fileURLWithPath: watchedPath)
        if panel.runModal() == .OK, let url = panel.url {
            watchedPath = url.path
            UserDefaults.standard.set(watchedPath, forKey: "watchedPath")
            refreshAgentStatus()
            message = "已更新 Agent 监控目录"
        }
    }

    func openRecoveryInstructions() {
        let url = Bundle.main.url(forResource: "Recovery", withExtension: "md") ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Docs/Recovery.md")
        NSWorkspace.shared.open(url)
    }

    func runRecovery(_ action: String, confirmed: Bool = false, automatic: Bool = false, interactiveAuth: Bool = false) {
        guard confirmed || action == "snapshot" || action == "refresh" else { return }
        guard let helper = PowerStatus.helperURL() else { message = "恢复工具不可用"; return }
        // Reuse an existing baseline only when this application has no outstanding owned change.
        // `refresh` archives the old journal and captures the live value without touching pmset.
        let effectiveAction = action == "snapshot" && status.hasJournal && !status.ownedChange ? "refresh" : action
        let arguments = ["snapshot", "refresh"].contains(effectiveAction) ? [effectiveAction] : [effectiveAction, "--confirmed-system-change"]
            + (automatic && action == "enable" ? ["--automatic"] : [])
            + (interactiveAuth ? ["--interactive-auth"] : [])
        isWorking = true
        message = "正在执行..."
        DispatchQueue.global(qos: .userInitiated).async {
            let result = PowerStatus.command(helper.path, arguments: arguments)
            let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                self.status = .read()
                self.isWorking = false
                self.message = result.exitCode == 0 ? (text.isEmpty ? "已完成" : text) : (text.isEmpty ? "命令执行失败（退出码 \(result.exitCode)）" : "执行失败：\(text)")
                let label = effectiveAction == "enable" ? "启用防休眠" : effectiveAction == "restore" ? "恢复原设置" : effectiveAction == "snapshot" ? "保存恢复基线" : effectiveAction == "refresh" ? "更新恢复基线" : "刷新恢复状态"
                self.appendHistory("\(label)：\(result.exitCode == 0 ? "成功" : "失败")")
                if self.quitAfterRecovery {
                    self.quitAfterRecovery = false
                    if result.exitCode == 0 {
                        NSApplication.shared.terminate(nil)
                    } else {
                        self.message += "。恢复未完成，应用保持运行；请重试恢复后再退出。"
                    }
                }
            }
        }
    }
}

private extension AgentStatus {
    static func codexProcessIsRunning() -> Bool {
        ProcessSnapshot.readResult().processes.contains(where: \.isCodexExecutable)
    }

    static func terminalTaskIsRunning() -> Bool {
        let processes = ProcessSnapshot.readResult().processes
        let terminalPIDs = Set(processes.filter { $0.searchText.contains("terminal.app") }.map(\.pid))
        guard !terminalPIDs.isEmpty else { return false }
        let descendants = processes.filter { process in
            var parent = process.parentPID
            var visited = Set<Int32>()
            while parent > 0 && visited.insert(parent).inserted {
                if terminalPIDs.contains(parent) { return true }
                parent = processes.first(where: { $0.pid == parent })?.parentPID ?? 0
            }
            return false
        }
        let markers = ["codex", "claude", "python", "node", "npm", "pnpm", "yarn", "swift", "cargo", "make", "xcodebuild", "bash", "zsh"]
        return descendants.contains { process in
            let value = process.searchText
            guard markers.contains(where: { value.contains($0) }) else { return false }
            return !value.contains("chatgpt awake") && !value.contains("合盖防休眠")
        }
    }
}

private struct ProcessSnapshot {
    let pid: Int32
    let parentPID: Int32
    let command: String
    let arguments: String

    var searchText: String { "\(command) \(arguments)".lowercased() }
    private var executablePath: String? {
        arguments.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
    }
    var isChatGPTMainExecutable: Bool {
        guard let executablePath else { return false }
        return executablePath.lowercased().hasSuffix("/chatgpt.app/contents/macos/chatgpt")
    }
    var isCodexExecutable: Bool {
        guard let executablePath else { return false }
        return URL(fileURLWithPath: executablePath).lastPathComponent.lowercased() == "codex"
    }

    static func readResult() -> (processes: [ProcessSnapshot], failed: Bool) {
        let result = PowerStatus.command("/bin/ps", arguments: ["-axo", "pid=,ppid=,comm=,args="])
        guard result.exitCode == 0 else { return ([], true) }
        let processes: [ProcessSnapshot] = result.output.split(separator: "\n").compactMap { line -> ProcessSnapshot? in
            let parts = line.split(maxSplits: 3, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let parentPID = Int32(parts[1]) else { return nil }
            return ProcessSnapshot(pid: pid, parentPID: parentPID, command: String(parts[2]), arguments: String(parts[3]))
        }
        return (processes, false)
    }
}

private struct StatusCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.title2).foregroundStyle(tint).frame(width: 38, height: 38).background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.headline)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
}

private struct OverviewView: View {
    @ObservedObject var model: AppModel
    private var hasAC: Bool { model.status.power == "外接电源" }
    private var canAct: Bool { !model.isWorking && model.status.hasJournal }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("合盖防休眠").font(.largeTitle.bold())
                        Text("合上 Mac 屏幕后继续保持运行。").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { model.refresh() } label: { Label("刷新", systemImage: "arrow.clockwise") }.buttonStyle(.bordered).disabled(model.isWorking)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    StatusCard(title: "合盖休眠设置", value: model.status.isSleepDisabled ? (model.status.ownedChange ? "本应用已启用" : "系统原有设置") : "未启用", detail: model.status.sleepDisabled, systemImage: "moon.zzz.fill", tint: .indigo)
                    StatusCard(title: "电源状态", value: hasAC ? "外接电源" : "电池供电", detail: hasAC ? "可以使用合盖模式" : "请接入外接电源", systemImage: hasAC ? "bolt.fill" : "battery.25", tint: hasAC ? .green : .orange)
                    StatusCard(title: "恢复保护", value: model.status.ownedChange ? "本应用改动待恢复" : model.status.canEnable ? "基线已保存" : "需要保存基线", detail: model.status.journal, systemImage: model.status.canEnable ? "checkmark.shield.fill" : "exclamationmark.shield.fill", tint: model.status.canEnable ? .green : .orange)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("程序与任务监控", systemImage: "app.badge.checkmark").font(.headline)
                            Spacer()
                            Button { model.addApplication() } label: { Label("添加程序", systemImage: "plus") }.buttonStyle(.bordered)
                            Button { model.refreshAgentStatus(); model.refreshApplicationStates() } label: { Label("立即检测", systemImage: "magnifyingglass") }.buttonStyle(.bordered)
                        }
                        HStack(spacing: 10) {
                            Image(systemName: model.agentStatus.isActive ? "pencil.and.outline" : model.agentStatus.runningNames.isEmpty ? "person.crop.circle.badge.xmark" : "hourglass")
                                .foregroundStyle(model.agentStatus.isActive ? .green : .secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.agentStatus.summary).font(.callout.weight(.medium))
                                if let lastWrite = model.agentStatus.lastWrite {
                                    Text("最近写入：\(lastWrite.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text("检测 Agent 进程、Codex 会话活动和监控目录最近 90 秒的文件写入")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let activity = model.agentStatus.recentCodexActivity {
                                    Text("Codex 会话最近活动：\(activity.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let path = model.agentStatus.lastWritePath {
                                    Text(path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                }
                            }
                            Spacer()
                            if model.agentStatus.isActive {
                                Text("自动保护请求").font(.caption).foregroundStyle(.green)
                            }
                        }
                        HStack {
                            Text("Agent 监控目录：\(model.watchedPath)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Button("选择目录") { model.chooseWatchedFolder() }.buttonStyle(.link)
                        }
                        if model.watchedPath == FileManager.default.homeDirectoryForCurrentUser.path {
                            Text("请选择具体项目目录以检测文件写入；主目录范围过大，不进行文件扫描。Codex 会话活动仍会独立检测。")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        ForEach(model.monitoredApps.indices, id: \.self) { index in
                            let app = model.monitoredApps[index]
                            let state = model.appStates.first(where: { $0.id == (app.bundleIdentifier.isEmpty ? app.path : app.bundleIdentifier) })
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 28, height: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name).font(.callout.weight(.medium))
                                        Text(state?.title ?? "等待检测").font(.caption).foregroundStyle(state?.requestsProtection == true ? .green : .secondary)
                                    }
                                    Spacer()
                                    Toggle("监控", isOn: Binding(get: { model.monitoredApps[index].enabled }, set: { model.monitoredApps[index].enabled = $0; model.persistApplications() })).labelsHidden()
                                    Button(role: .destructive) { model.removeApplication(app) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("移除此程序")
                                }
                                HStack {
                                    Picker("保护条件", selection: Binding(get: { model.monitoredApps[index].mode }, set: { model.monitoredApps[index].mode = $0; model.persistApplications() })) {
                                        ForEach(ProtectionMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                                    }.frame(width: 190)
                                    if app.mode == .taskAware {
                                        Picker("状态不确定时", selection: Binding(get: { model.monitoredApps[index].uncertainMinutes }, set: { model.monitoredApps[index].uncertainMinutes = $0; model.persistApplications() })) {
                                            Text("持续保护至程序退出").tag(0)
                                            Text("保护 10 分钟").tag(10)
                                            Text("保护 30 分钟").tag(30)
                                            Text("保护 60 分钟").tag(60)
                                            Text("状态不确定时仅手动处理").tag(-1)
                                        }.frame(width: 210)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            if index < model.monitoredApps.count - 1 { Divider() }
                        }
                        Toggle("任一符合条件的程序或 Agent 活动时自动启用防休眠", isOn: Binding(get: { model.automaticProtection }, set: { model.setAutomaticProtection($0); model.refreshApplicationStates() }))
                            .disabled((!model.status.canEnable || !hasAC) && !model.automaticProtection)
                        Text("满足任一程序条件或 Agent 活动、并接入外接电源时立即启用；所有保护请求消失后自动恢复固定基线 0。应用切换、启动和退出会立即触发检测。Codex 会话活动与 Agent 文件写入按最近 90 秒判断。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(4)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack { Label("控制操作", systemImage: "slider.horizontal.3").font(.headline); Spacer(); if model.isWorking { ProgressView().controlSize(.small) } }
                        Toggle("手动保持普通防休眠", isOn: Binding(get: { model.manualIdleProtection }, set: { model.setManualIdleProtection($0) }))
                        Text(model.idleAssertionActive ? "普通 idle sleep 请求已建立；它不能单独保证合盖继续运行。" : "普通 idle sleep 请求未建立。")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            Button { model.runRecovery("snapshot") } label: { Label(model.status.hasJournal ? "更新当前基线" : "保存当前基线", systemImage: "square.and.arrow.down") }.buttonStyle(.bordered).disabled(model.isWorking || model.status.ownedChange)
                            Button { model.pendingAction = "enable" } label: { Label("启用防休眠", systemImage: "moon.zzz.fill") }.buttonStyle(.borderedProminent).disabled(!model.status.canEnable || !canAct || !hasAC)
                            Button { model.pendingAction = "restore" } label: { Label("恢复原设置", systemImage: "arrow.uturn.backward") }.buttonStyle(.bordered).disabled(!canAct)
                        }
                        Text(model.status.ownedChange ? "本应用已有未恢复改动；先恢复原值，才能重新保存基线。" : "修改系统设置前必须先保存当前基线。启用防休眠需要接入外接电源，并在确认框中明确确认。").font(.caption).foregroundStyle(.secondary)
                    }.padding(4)
                }
                HStack(alignment: .top, spacing: 18) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) { Label("运行状态", systemImage: "waveform.path.ecg").font(.headline); Text(model.message).font(.callout).textSelection(.enabled); Text("每次执行需要权限的操作后，恢复工具都会重新检查系统设置。").font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) { Label("需要帮助？", systemImage: "questionmark.circle").font(.headline); Button("打开恢复指南") { model.openRecoveryInstructions() }.buttonStyle(.link); Text("如果应用无法启动，指南中提供了手动恢复方法。").font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }
                }
            }.padding(28)
        }
    }
}

private struct RecoveryView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("恢复管理").font(.largeTitle.bold())
                Text("每次执行需要权限的命令前都会记录当前设置，确保操作中断后仍然可以恢复。").foregroundStyle(.secondary)
                GroupBox { VStack(alignment: .leading, spacing: 10) { Label("当前恢复记录", systemImage: "doc.text.magnifyingglass").font(.headline); Text(model.status.journal); Text("恢复记录保存在 ~/.local/share/ChatGPTAwake/recovery.json，并使用受限权限保护。").font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(4) }
                GroupBox { VStack(alignment: .leading, spacing: 10) { Label("恢复流程", systemImage: "arrow.triangle.2.circlepath").font(.headline); Text("1. 保存当前基线。\n2. 仅在接入外接电源时启用防休眠。\n3. 使用完成后恢复原设置。").fixedSize(horizontal: false, vertical: true); Button("打开完整恢复指南") { model.openRecoveryInstructions() }.buttonStyle(.bordered) }.frame(maxWidth: .infinity, alignment: .leading).padding(4) }
            }.padding(28)
        }
    }
}

private struct HistoryView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("历史记录").font(.largeTitle.bold())
                    Text("仅记录保护状态和恢复操作，不记录聊天内容、提示词、回答或终端命令。")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("清空记录", role: .destructive) { model.clearHistory() }
                    .disabled(model.history.isEmpty)
            }
            if model.history.isEmpty {
                ContentUnavailableView("暂无历史记录", systemImage: "clock", description: Text("保护和恢复事件会显示在这里。"))
            } else {
                List(model.history, id: \.self) { entry in
                    Label(entry, systemImage: "clock")
                        .labelStyle(.titleOnly)
                        .textSelection(.enabled)
                }
                .listStyle(.inset)
            }
        }
        .padding(28)
    }
}

private struct DiagnosticsView: View {
    @ObservedObject var model: AppModel
    private var systemVersion: String { ProcessInfo.processInfo.operatingSystemVersionString }
    private var architecture: String { ProcessInfo.processInfo.environment["PROCESSOR_ARCHITECTURE"] ?? "macOS 原生环境" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("诊断").font(.largeTitle.bold())
                Text("用于确认监控、恢复记录和电源状态；不会上传本机数据。")
                    .foregroundStyle(.secondary)
                GroupBox {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("系统环境", systemImage: "desktopcomputer").font(.headline)
                        LabeledContent("系统版本", value: systemVersion)
                        LabeledContent("运行架构", value: architecture)
                        LabeledContent("电源状态", value: model.status.power)
                        LabeledContent("SleepDisabled", value: model.status.sleepDisabled)
                        LabeledContent("普通防休眠请求", value: model.idleAssertionActive ? "已建立" : "未建立")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Agent 监控", systemImage: "eye").font(.headline)
                        LabeledContent("当前状态", value: model.agentStatus.summary)
                        LabeledContent("监控目录", value: model.watchedPath)
                        LabeledContent("最近写入", value: model.agentStatus.lastWrite?.formatted(date: .abbreviated, time: .shortened) ?? "未发现")
                        LabeledContent("Codex 会话活动", value: model.agentStatus.recentCodexActivity?.formatted(date: .abbreviated, time: .shortened) ?? "未发现")
                        LabeledContent("自动保护请求", value: model.agentRequestsProtection ? "是" : "否")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("ChatGPT 任务控件诊断", systemImage: "accessibility").font(.headline)
                        LabeledContent("检查结果", value: model.chatGPTAccessibility.summary)
                        LabeledContent("已检查按钮", value: "\(model.chatGPTAccessibility.inspectedButtons)")
                        LabeledContent("候选停止控件", value: "\(model.chatGPTAccessibility.candidateStopButtons)")
                        HStack {
                            Button("检查控件") { model.probeChatGPTAccessibility() }
                            if !model.chatGPTAccessibility.permissionGranted {
                                Button("打开辅助功能设置") { model.openAccessibilitySettings() }
                            }
                        }
                        Text("仅读取控件角色和按钮标签；不读取聊天正文。候选控件不会直接触发自动保护决策。")
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
                GroupBox {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("恢复状态", systemImage: "checkmark.shield").font(.headline)
                        LabeledContent("恢复基线", value: model.status.journal)
                        LabeledContent("最近状态", value: model.message)
                        Button { model.refresh() } label: { Label("重新读取状态", systemImage: "arrow.clockwise") }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }
            }.padding(28)
        }
    }
}

private struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("常规") {
                Toggle("登录后自动启动", isOn: Binding(get: { model.autoStart }, set: { model.setAutoStart($0) }))
                Toggle("发送系统通知", isOn: Binding(get: { model.notificationsEnabled }, set: { model.setNotifications($0) }))
                Picker("断开外接电源后的恢复缓冲", selection: Binding(get: { model.disconnectGraceMinutes }, set: { model.setDisconnectGraceMinutes($0) })) {
                    Text("立即恢复").tag(0)
                    Text("1 分钟").tag(1)
                    Text("5 分钟").tag(5)
                    Text("10 分钟").tag(10)
                }
            }
            Section("自动保护") {
                Toggle("任一符合条件的程序或 Agent 活动时自动保护", isOn: Binding(get: { model.automaticProtection }, set: { model.setAutomaticProtection($0); model.refreshApplicationStates() }))
                Toggle("手动保持普通防休眠", isOn: Binding(get: { model.manualIdleProtection }, set: { model.setManualIdleProtection($0) }))
                Text("自动保护只在外接电源和恢复基线都满足时执行。检测不确定时会按各程序的保护策略处理。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("数据") {
                LabeledContent("监控目录", value: model.watchedPath)
                LabeledContent("历史记录数量", value: "\(model.history.count)")
                Text("设置和摘要记录保存在本机用户偏好中。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding(18)
    }
}

private struct DashboardView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        NavigationSplitView {
            List(["概览", "恢复管理", "历史记录", "诊断", "设置"], id: \.self, selection: $model.selectedSection) { item in
                Label(item, systemImage: ["概览": "gauge.with.dots.needle.67percent", "恢复管理": "arrow.counterclockwise.circle", "历史记录": "clock", "诊断": "stethoscope", "设置": "gearshape"][item] ?? "circle").tag(item)
            }
            .navigationTitle("合盖防休眠")
            .safeAreaInset(edge: .bottom) { VStack(alignment: .leading, spacing: 5) { Label("菜单栏运行中", systemImage: "circle.fill").font(.caption).foregroundStyle(.green); Text("版本 0.1.0").font(.caption2).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).padding(12) }
        } detail: {
            switch model.selectedSection {
            case "恢复管理": RecoveryView(model: model)
            case "历史记录": HistoryView(model: model)
            case "诊断": DiagnosticsView(model: model)
            case "设置": SettingsView(model: model)
            default: OverviewView(model: model)
            }
        }
        .frame(minWidth: 720, minHeight: 480)
        .confirmationDialog(model.pendingAction == "enable" ? "确定启用合盖防休眠吗？" : "确定恢复之前的设置吗？", isPresented: Binding(get: { model.pendingAction != nil }, set: { if !$0 { model.pendingAction = nil } }), titleVisibility: .visible) {
            Button(model.pendingAction == "enable" ? "启用" : "恢复", role: model.pendingAction == "restore" ? .destructive : nil) { if let action = model.pendingAction { model.runRecovery(action, confirmed: true, interactiveAuth: true) }; model.pendingAction = nil }
            Button("取消", role: .cancel) { model.pendingAction = nil }
        } message: { Text("此操作将使用已保存的恢复记录执行需要权限的 pmset 命令。恢复之前的设置前，系统休眠行为可能会受到影响。") }
    }
}

@main
struct ChatGPTAwakeApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.openWindow) private var openWindow
    private func showDashboard() {
        openWindow(id: "dashboard")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
    var body: some Scene {
        WindowGroup("合盖防休眠", id: "dashboard") { DashboardView(model: model) }.defaultSize(width: 900, height: 600)
            .commands { CommandGroup(after: .appInfo) { Button("打开控制面板") { showDashboard() }.keyboardShortcut("0", modifiers: [.command]) } }
        MenuBarExtra("合盖防休眠", systemImage: "moon.zzz.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Text("合盖防休眠").font(.headline)
                Button { showDashboard() } label: { Label("打开控制面板", systemImage: "macwindow") }
                Text(model.status.sleepDisabled).font(.system(.body, design: .monospaced))
                if model.status.isSleepDisabled { Text(model.status.ownedChange ? "由本应用修改" : "系统原有设置").font(.caption).foregroundStyle(.secondary) }
                Text(model.status.power)
                Text(model.status.journal).foregroundStyle(.secondary)
                Text(model.idleAssertionActive ? "普通防休眠：已建立" : "普通防休眠：未建立").font(.caption)
                if model.status.ownedChange {
                    Text("本应用有未恢复改动；恢复原设置后才能重新启用保护。").font(.caption).foregroundStyle(.orange)
                } else if !model.status.canEnable {
                    Text("修改系统休眠设置前，请先保存当前基线。").font(.caption).foregroundStyle(.orange)
                }
                Divider()
                Button("刷新状态") { model.refresh() }.disabled(model.pendingAction != nil || model.isWorking)
                Toggle("手动保持普通防休眠", isOn: Binding(get: { model.manualIdleProtection }, set: { model.setManualIdleProtection($0) }))
                Button(model.status.hasJournal ? "更新当前基线" : "保存当前基线") { model.runRecovery("snapshot") }.disabled(model.pendingAction != nil || model.isWorking || model.status.ownedChange)
                Button("启用合盖防休眠") { model.pendingAction = "enable" }.disabled(model.status.power != "外接电源" || !model.status.canEnable || model.isWorking)
                Button("恢复之前的设置") { model.pendingAction = "restore" }.disabled(!model.status.hasJournal || model.isWorking)
                Button("打开恢复指南") { model.openRecoveryInstructions() }
                Divider()
                Text(model.message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                Button("退出") { model.quit() }
            }.padding(14).frame(width: 290)
        }.menuBarExtraStyle(.window)
    }
}
