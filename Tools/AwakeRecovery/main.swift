import Darwin
import Foundation
import IOKit.ps
import ProtectionCore

// Keep newly created journal files private even before their final chmod.
_ = umask(0o077)

private enum RecoveryError: Error, CustomStringConvertible {
    case usage
    case commandFailed(String)
    case commandTimedOut(String)
    case unreadablePowerState
    case invalidJournal
    case journalAlreadyExists
    case journalOwnedChange
    case noJournal
    case stateChanged(expected: Int, actual: Int)
    case verificationFailed(expected: Int, actual: Int)
    case acPowerRequired
    case fixedBaselineRequired(actual: Int)

    var description: String {
        switch self {
        case .usage: "Usage: awake-recovery status | snapshot | refresh | set-baseline-zero --confirmed-system-change [--interactive-auth] | enable --confirmed-system-change [--automatic | --interactive-auth] | restore --confirmed-system-change [--interactive-auth]"
        case .commandFailed(let message): "Command failed: \(message)"
        case .commandTimedOut(let command): "Command timed out: \(command)"
        case .unreadablePowerState: "Could not read an explicit SleepDisabled value from pmset -g; refusing to assume a default."
        case .invalidJournal: "Recovery journal is invalid or uses an unsupported schema."
        case .journalAlreadyExists: "An active recovery journal already exists. Use refresh when changedByThisTool is false; restore a tool-owned change before capturing a new baseline."
        case .journalOwnedChange: "This tool may own an active system change; restore it before refreshing the baseline."
        case .noJournal: "No recovery journal exists."
        case .stateChanged(let expected, let actual): "SleepDisabled changed externally: expected \(expected), found \(actual). Refusing to overwrite."
        case .verificationFailed(let expected, let actual): "Verification failed: expected SleepDisabled \(expected), found \(actual). Recovery journal remains active."
        case .acPowerRequired: "External power is required before enabling clamshell protection."
        case .fixedBaselineRequired(let actual): "The baseline is fixed at SleepDisabled=0. Current value is \(actual); restore it to 0 before capturing or refreshing the baseline."
        }
    }
}

private enum Phase: String, Codable {
    case captured
    case enableIntent
    case enabled
    case restoreIntent
    case restored
}

private struct Journal: Codable {
    let schemaVersion: Int
    let createdAt: Date
    let originalSleepDisabled: Int
    var phase: Phase
    var changedByThisTool: Bool
    var automaticOwner: Bool?
    var lastUpdatedAt: Date
}

private let journalURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/share/ChatGPTAwake/recovery.json")

private func runCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let stdout = Pipe()
    let stderr = Pipe()
    process.standardOutput = stdout
    process.standardError = stderr
    let finished = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in finished.signal() }
    try process.run()
    if finished.wait(timeout: .now() + timeout) == .timedOut {
        process.terminate()
        throw RecoveryError.commandTimedOut(executable)
    }
    let out = String(data: stdout.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let err = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    guard process.terminationStatus == 0 else {
        throw RecoveryError.commandFailed("\(executable) \(arguments.joined(separator: " ")): \(err.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    return out
}

private func currentSleepDisabled() throws -> Int {
    let output = try runCommand("/usr/bin/pmset", ["-g"], timeout: 10)
    let expression = try NSRegularExpression(pattern: "(?m)^\\s*SleepDisabled\\s+([01])\\s*$")
    let range = NSRange(output.startIndex..<output.endIndex, in: output)
    guard let match = expression.firstMatch(in: output, range: range),
          let valueRange = Range(match.range(at: 1), in: output),
          let value = Int(output[valueRange]) else {
        throw RecoveryError.unreadablePowerState
    }
    return value
}

private func isOnACPower() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
        return false
    }
    return (source as String) == "AC Power"
}

private func readJournal() throws -> Journal? {
    guard FileManager.default.fileExists(atPath: journalURL.path) else { return nil }
    let data = try Data(contentsOf: journalURL)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let journal = try? decoder.decode(Journal.self, from: data),
          journal.schemaVersion == 1,
          [0, 1].contains(journal.originalSleepDisabled) else {
        throw RecoveryError.invalidJournal
    }
    return journal
}

private func writeJournal(_ journal: Journal) throws {
    let directory = journalURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(journal).write(to: journalURL, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journalURL.path)
}

private func setSleepDisabled(_ value: Int, interactiveAuth: Bool) throws {
    guard value == 0 || value == 1 else { throw RecoveryError.invalidJournal }
    // Automatic requests never display a password prompt. Manual GUI actions may use
    // the system administrator dialog when no cached sudo authorization is available.
    do {
        _ = try runCommand("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", String(value)], timeout: 30)
    } catch {
        guard interactiveAuth else { throw error }
        let script = "do shell script \"/usr/bin/pmset -a disablesleep \(value)\" with administrator privileges"
        _ = try runCommand("/usr/bin/osascript", ["-e", script], timeout: 120)
    }
    let actual = try currentSleepDisabled()
    guard actual == value else {
        throw RecoveryError.verificationFailed(expected: value, actual: actual)
    }
}

private func snapshot() throws {
    if let old = try readJournal(), old.phase != .restored {
        throw RecoveryError.journalAlreadyExists
    }
    let original = try currentSleepDisabled()
    guard RecoveryBaseline.acceptsCapture(original) else {
        throw RecoveryError.fixedBaselineRequired(actual: original)
    }
    let now = Date()
    try writeJournal(Journal(schemaVersion: 1, createdAt: now, originalSleepDisabled: original,
                             phase: .captured, changedByThisTool: false, automaticOwner: false, lastUpdatedAt: now))
    print("Saved original SleepDisabled=\(original) to \(journalURL.path)")
    print("No system power setting was changed.")
}

private func refresh() throws {
    guard let old = try readJournal() else {
        try snapshot()
        return
    }
    guard !old.changedByThisTool || old.phase == .restored else { throw RecoveryError.journalOwnedChange }
    let actual = try currentSleepDisabled()
    guard RecoveryBaseline.acceptsCapture(actual) else {
        throw RecoveryError.fixedBaselineRequired(actual: actual)
    }
    let archive = journalURL.deletingLastPathComponent()
        .appendingPathComponent("recovery-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).json")
    // Preserve the live journal until the atomic replacement succeeds. If copying or
    // writing fails, the previous recovery instructions remain at journalURL.
    try FileManager.default.copyItem(at: journalURL, to: archive)
    let now = Date()
    try writeJournal(Journal(schemaVersion: 1, createdAt: now, originalSleepDisabled: actual,
                             phase: .captured, changedByThisTool: false, automaticOwner: false, lastUpdatedAt: now))
    print("Archived external baseline \(old.originalSleepDisabled) to \(archive.path)")
    print("Saved current SleepDisabled=\(actual). No system setting was changed.")
}

private func setBaselineZero(interactiveAuth: Bool = false) throws {
    guard isOnACPower() else { throw RecoveryError.acPowerRequired }
    if let old = try readJournal(), old.changedByThisTool && old.phase != .restored {
        throw RecoveryError.journalOwnedChange
    }

    let actual = try currentSleepDisabled()
    if actual != RecoveryBaseline.sleepDisabled {
        try setSleepDisabled(RecoveryBaseline.sleepDisabled, interactiveAuth: interactiveAuth)
    }
    let verified = try currentSleepDisabled()
    guard verified == RecoveryBaseline.sleepDisabled else {
        throw RecoveryError.verificationFailed(expected: RecoveryBaseline.sleepDisabled, actual: verified)
    }

    if try readJournal() != nil {
        let archive = journalURL.deletingLastPathComponent()
            .appendingPathComponent("recovery-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString).json")
        try FileManager.default.copyItem(at: journalURL, to: archive)
        print("Archived previous recovery journal to \(archive.path)")
    }
    let now = Date()
    try writeJournal(Journal(schemaVersion: 1, createdAt: now, originalSleepDisabled: RecoveryBaseline.sleepDisabled,
                             phase: .captured, changedByThisTool: false, automaticOwner: false, lastUpdatedAt: now))
    print("SleepDisabled=0 verified and saved as the fixed recovery baseline.")
}

private func enable(automatic: Bool = false, interactiveAuth: Bool = false) throws {
    guard isOnACPower() else { throw RecoveryError.acPowerRequired }
    guard var journal = try readJournal() else { throw RecoveryError.noJournal }
    guard journal.phase == .captured || journal.phase == .restored else { throw RecoveryError.invalidJournal }
    guard journal.originalSleepDisabled == RecoveryBaseline.sleepDisabled else {
        throw RecoveryError.fixedBaselineRequired(actual: journal.originalSleepDisabled)
    }
    let actual = try currentSleepDisabled()
    guard actual == journal.originalSleepDisabled else {
        throw RecoveryError.stateChanged(expected: journal.originalSleepDisabled, actual: actual)
    }
    if journal.phase == .restored {
        journal.phase = .captured
        journal.changedByThisTool = false
        journal.automaticOwner = false
        journal.lastUpdatedAt = Date()
        try writeJournal(journal)
    }
    if actual == 1 {
        journal.phase = .enabled
        journal.automaticOwner = false
        journal.lastUpdatedAt = Date()
        try writeJournal(journal)
        print("SleepDisabled was already 1 before this experiment. No system setting changed; ownership remains external.")
        return
    }
    journal.phase = .enableIntent
    journal.changedByThisTool = true
    journal.automaticOwner = automatic
    journal.lastUpdatedAt = Date()
    try writeJournal(journal) // Durable intent before the privileged operation.
    do {
        try setSleepDisabled(1, interactiveAuth: interactiveAuth)
    } catch {
        // If the privileged command failed before changing the setting, return the journal
        // to a reusable captured state. If it changed the value, keep enableIntent so the
        // normal restore path can safely recover it.
        if (try? currentSleepDisabled()) == journal.originalSleepDisabled {
            journal.phase = .captured
            journal.changedByThisTool = false
            journal.automaticOwner = false
            journal.lastUpdatedAt = Date()
            try? writeJournal(journal)
        }
        throw error
    }
    journal.phase = .enabled
    journal.lastUpdatedAt = Date()
    try writeJournal(journal)
    print("SleepDisabled=1 verified. Original value \(journal.originalSleepDisabled) is in the recovery journal.")
}

private func restore(interactiveAuth: Bool = false) throws {
    guard var journal = try readJournal() else { throw RecoveryError.noJournal }
    let actual = try currentSleepDisabled()
    if journal.phase == .restored && actual == journal.originalSleepDisabled {
        print("Already restored and verified. Current SleepDisabled=\(actual), fixed baseline=\(journal.originalSleepDisabled).")
        return
    }
    if journal.phase == .restored && actual != journal.originalSleepDisabled {
        guard journal.originalSleepDisabled == RecoveryBaseline.sleepDisabled, actual == 1 else {
            throw RecoveryError.stateChanged(expected: journal.originalSleepDisabled, actual: actual)
        }
        // A restored journal can outlive a later runtime value of 1. Reassert the
        // fixed zero baseline instead of falsely reporting that the system is restored.
        journal.changedByThisTool = true
    }
    if !journal.changedByThisTool {
        guard actual == journal.originalSleepDisabled else {
            throw RecoveryError.stateChanged(expected: journal.originalSleepDisabled, actual: actual)
        }
        journal.phase = .restored
        journal.automaticOwner = false
        journal.lastUpdatedAt = Date()
        try writeJournal(journal)
        print("No setting was changed by this tool. Original SleepDisabled=\(actual) remains in place.")
        return
    }
    guard actual == 1 || actual == journal.originalSleepDisabled else {
        throw RecoveryError.stateChanged(expected: 1, actual: actual)
    }
    journal.phase = .restoreIntent
    journal.lastUpdatedAt = Date()
    try writeJournal(journal)
    if actual != journal.originalSleepDisabled {
        try setSleepDisabled(journal.originalSleepDisabled, interactiveAuth: interactiveAuth)
    }
    let verified = try currentSleepDisabled()
    guard verified == journal.originalSleepDisabled else {
        throw RecoveryError.verificationFailed(expected: journal.originalSleepDisabled, actual: verified)
    }
    journal.phase = .restored
    journal.changedByThisTool = false
    journal.automaticOwner = false
    journal.lastUpdatedAt = Date()
    try writeJournal(journal)
    print("Restored and verified SleepDisabled=\(verified).")
}

private func status() throws {
    let actual = try currentSleepDisabled()
    print("Current SleepDisabled=\(actual)")
    guard let journal = try readJournal() else {
        print("Recovery journal: absent")
        return
    }
    print("Recovery journal: \(journalURL.path)")
    print("Original SleepDisabled=\(journal.originalSleepDisabled); phase=\(journal.phase.rawValue); changedByThisTool=\(journal.changedByThisTool); automaticOwner=\(journal.automaticOwner == true)")
    if journal.phase != .restored && journal.changedByThisTool {
        print("RECOVERY MAY BE REQUIRED. Run restore with a valid sudo ticket.")
    }
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments {
    case ["status"]: try status()
    case ["snapshot"]: try snapshot()
    case ["refresh"]: try refresh()
    case ["set-baseline-zero", "--confirmed-system-change"]: try setBaselineZero()
    case ["set-baseline-zero", "--confirmed-system-change", "--interactive-auth"]: try setBaselineZero(interactiveAuth: true)
    case ["enable", "--confirmed-system-change"]: try enable()
    case ["enable", "--confirmed-system-change", "--automatic"]: try enable(automatic: true)
    case ["enable", "--confirmed-system-change", "--interactive-auth"]: try enable(interactiveAuth: true)
    case ["restore", "--confirmed-system-change"]: try restore()
    case ["restore", "--confirmed-system-change", "--interactive-auth"]: try restore(interactiveAuth: true)
    default: throw RecoveryError.usage
    }
} catch {
    fputs("awake-recovery: \(error)\n", stderr)
    exit(1)
}
