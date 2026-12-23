import Foundation
import ProtectionCore

struct Check {
    let name: String
    let passed: Bool
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let requiredFiles = [
    "Package.swift", "README.md", "App/main.swift", "Sources/ProtectionCore/ProtectionDecision.swift", "Tools/AwakeRecovery/main.swift",
    "Tools/HeartbeatAnalyze/main.swift", "Tools/SleepLogAnalyze/main.swift",
    "Tools/package_app.sh", "Tools/install_dev_app.sh", "Tools/install_launch_agent.sh",
    "Tools/uninstall_launch_agent.sh", "Docs/Recovery.md", "Docs/Testing.md", "Docs/AgentDetection.md", "Docs/RequirementsAudit.md"
]
var checks = requiredFiles.map { Check(name: "file \($0)", passed: FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)) }

let recoverySource = (try? String(contentsOf: root.appendingPathComponent("Tools/AwakeRecovery/main.swift"), encoding: .utf8)) ?? ""
let packageSource = (try? String(contentsOf: root.appendingPathComponent("Tools/package_app.sh"), encoding: .utf8)) ?? ""
let launchInstallSource = (try? String(contentsOf: root.appendingPathComponent("Tools/install_launch_agent.sh"), encoding: .utf8)) ?? ""
let appSource = (try? String(contentsOf: root.appendingPathComponent("App/main.swift"), encoding: .utf8)) ?? ""
checks += [
    Check(name: "privileged command uses sudo -n", passed: recoverySource.contains("sudo\", [\"-n\"")),
    Check(name: "enable requires explicit confirmation", passed: recoverySource.contains("enable --confirmed-system-change")),
    Check(name: "restore requires explicit confirmation", passed: recoverySource.contains("restore --confirmed-system-change")),
    Check(name: "recovery journal is private", passed: recoverySource.contains("0o600") && recoverySource.contains("0o700")),
    Check(name: "recovery baseline is fixed at zero", passed: recoverySource.contains("RecoveryBaseline.acceptsCapture(original)") && recoverySource.contains("RecoveryBaseline.acceptsCapture(actual)") && recoverySource.contains("RecoveryBaseline.sleepDisabled")),
    Check(name: "restored journal verifies the live system value", passed: recoverySource.contains("journal.phase == .restored && actual == journal.originalSleepDisabled")),
    Check(name: "package applies local signature", passed: packageSource.contains("codesign --force --deep --sign -")),
    Check(name: "login launch is user-scoped", passed: launchInstallSource.contains("Library/LaunchAgents") && launchInstallSource.contains("launchctl bootstrap \"gui/$UID\"")),
    Check(name: "app has Chinese dashboard UI", passed: appSource.contains("WindowGroup") && appSource.contains("合盖防休眠") && appSource.contains("NavigationSplitView") && appSource.contains("恢复管理")),
    Check(name: "application monitoring has Chinese dashboard section", passed: appSource.contains("程序与任务监控") && appSource.contains("添加程序") && appSource.contains("立即检测")),
    Check(name: "agent activity status is visible and protects", passed: appSource.contains("Codex 会话最近活动") && appSource.contains("lastWritePath") && appSource.contains("agentRequestsProtection") && appSource.contains("recentCodexSessionActivity")),
    Check(name: "ChatGPT accessibility probe avoids message values", passed: appSource.contains("AXIsProcessTrusted") && appSource.contains("kAXButtonRole") && !appSource.contains("kAXValueAttribute")),
    Check(name: "idle sleep assertion is separate from clamshell setting", passed: appSource.contains("IOPMAssertionCreateWithName") && appSource.contains("IOPMAssertionRelease") && appSource.contains("手动保持普通防休眠") && appSource.contains("合盖保护需单独启用")),
    Check(name: "per-application protection modes exist", passed: appSource.contains("ProtectionDecision.requestsProtection") && ProtectionMode.allCases.count == 4),
    Check(name: "uncertain task policy is configurable", passed: appSource.contains("uncertainMinutes") && appSource.contains("持续保护至程序退出")),
    Check(name: "automatic protection has durable ownership, fixed-baseline recovery, and AC guard", passed: appSource.contains("status.needsBaselineRestore") && appSource.contains("status.canEnable && powerIsAC") && recoverySource.contains("journal.automaticOwner = automatic")),
    Check(name: "login toggle uses system service", passed: appSource.contains("SMAppService.mainApp.register()") && appSource.contains("SMAppService.mainApp.unregister()")),
    Check(name: "custom applications can be added", passed: appSource.contains("addApplication") && appSource.contains("allowedContentTypes = [.application]")),
    Check(name: "power disconnect has notification and configurable grace period", passed: appSource.contains("notifyPowerDisconnected") && appSource.contains("disconnectGraceMinutes") && appSource.contains("断开外接电源后的恢复缓冲")),
    Check(name: "bundle is a menu bar agent", passed: packageSource.contains("LSUIElement</key><true/>"))
]

let start = Date(timeIntervalSince1970: 1_000_000)
func decision(_ mode: ProtectionMode, enabled: Bool = true, running: Bool = true,
              frontmost: Bool = false, minutes: Int = 0, elapsed: TimeInterval = 0) -> Bool {
    ProtectionDecision.requestsProtection(
        enabled: enabled, mode: mode, isRunning: running, isFrontmost: frontmost,
        uncertainSince: start, uncertainMinutes: minutes, now: start.addingTimeInterval(elapsed)
    )
}
checks += [
    Check(name: "only SleepDisabled zero is accepted as a recovery baseline", passed:
        RecoveryBaseline.acceptsCapture(0) && !RecoveryBaseline.acceptsCapture(1)),
    Check(name: "quitting after restore preserves automatic protection preference", passed: {
        guard let start = appSource.range(of: "    func quit() {"),
              let end = appSource[start.upperBound...].range(of: "    func setManualIdleProtection") else { return false }
        return !appSource[start.lowerBound..<end.lowerBound].contains("setAutomaticProtection(false)")
    }()),
    Check(name: "foreground protects only while frontmost", passed:
        decision(.foreground, frontmost: true) && !decision(.foreground) && !decision(.foreground, enabled: false, frontmost: true)),
    Check(name: "process protection follows process presence", passed:
        decision(.process) && !decision(.process, running: false)),
    Check(name: "uncertain protection expires at the configured boundary", passed:
        decision(.taskAware, minutes: 10, elapsed: 599) && !decision(.taskAware, minutes: 10, elapsed: 600)),
    Check(name: "uncertain manual policy does not request protection", passed:
        !decision(.taskAware, minutes: -1) && !decision(.manual)),
    Check(name: "conservative policy lasts while process runs", passed:
        decision(.taskAware, minutes: 0, elapsed: 86_400) && !decision(.taskAware, running: false)),
    Check(name: "multiple requests keep protection until all end", passed:
        ProtectionDecision.shouldProtect(automaticEnabled: true, agentRequestsProtection: true, applicationRequests: [false, false])
        && ProtectionDecision.shouldProtect(automaticEnabled: true, agentRequestsProtection: false, applicationRequests: [false, true])
        && !ProtectionDecision.shouldProtect(automaticEnabled: true, agentRequestsProtection: false, applicationRequests: [false, false])
        && !ProtectionDecision.shouldProtect(automaticEnabled: false, agentRequestsProtection: true, applicationRequests: [true]))
    ,
    Check(name: "fixed baseline is retained through enabled journal phases", passed:
        appSource.contains("let fixedZeroBaseline = hasJournal && recordedValue == 0")),
    Check(name: "fixed baseline stays enabled during activity and restores after the last request", passed:
        !ProtectionDecision.shouldRestoreFixedBaseline(hasProtectionRequest: true, isACPower: true, hasFixedZeroBaseline: true, currentSleepDisabled: 1)
        && ProtectionDecision.shouldRestoreFixedBaseline(hasProtectionRequest: false, isACPower: true, hasFixedZeroBaseline: true, currentSleepDisabled: 1)
        && !ProtectionDecision.shouldRestoreFixedBaseline(hasProtectionRequest: false, isACPower: true, hasFixedZeroBaseline: false, currentSleepDisabled: 1)
        && !ProtectionDecision.shouldRestoreFixedBaseline(hasProtectionRequest: false, isACPower: false, hasFixedZeroBaseline: true, currentSleepDisabled: 1))
]

for check in checks { print("\(check.passed ? "PASS" : "FAIL"): \(check.name)") }
let failures = checks.filter { !$0.passed }.count
print("Self-test: \(checks.count - failures)/\(checks.count) checks passed")
exit(failures == 0 ? 0 : 1)
