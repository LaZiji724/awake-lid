import Foundation

public enum ProtectionMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case foreground = "前台运行时"
    case process = "程序运行时"
    case taskAware = "任务状态"
    case manual = "手动控制"

    public var id: String { rawValue }
}

public enum ProtectionDecision {
    public static func requestsProtection(
        enabled: Bool,
        mode: ProtectionMode,
        isRunning: Bool,
        isFrontmost: Bool,
        uncertainSince: Date?,
        uncertainMinutes: Int,
        now: Date
    ) -> Bool {
        guard enabled else { return false }
        switch mode {
        case .foreground:
            return isFrontmost
        case .process:
            return isRunning
        case .taskAware:
            guard isRunning, let uncertainSince else { return false }
            if uncertainMinutes == 0 { return true }
            guard uncertainMinutes > 0 else { return false }
            return now.timeIntervalSince(uncertainSince) < Double(uncertainMinutes * 60)
        case .manual:
            return false
        }
    }

    public static func shouldProtect(
        automaticEnabled: Bool,
        agentRequestsProtection: Bool,
        applicationRequests: [Bool]
    ) -> Bool {
        automaticEnabled && (agentRequestsProtection || applicationRequests.contains(true))
    }

    public static func shouldScheduleDisconnectRecovery(wasAC: Bool, isAC: Bool, ownsPowerChange: Bool) -> Bool {
        wasAC && !isAC && ownsPowerChange
    }

    public static func shouldRestoreFixedBaseline(
        hasProtectionRequest: Bool,
        isACPower: Bool,
        hasFixedZeroBaseline: Bool,
        currentSleepDisabled: Int
    ) -> Bool {
        !hasProtectionRequest && isACPower && hasFixedZeroBaseline && currentSleepDisabled == 1
    }
}

/// The user's configured idle baseline is fixed at SleepDisabled=0.
public enum RecoveryBaseline {
    public static let sleepDisabled = 0

    public static func acceptsCapture(_ value: Int) -> Bool {
        value == sleepDisabled
    }
}
