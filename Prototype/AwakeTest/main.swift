import Foundation
import IOKit.pwr_mgt

enum AwakeTestError: Error, CustomStringConvertible {
    case invalidDuration
    case assertionFailed(IOReturn)

    var description: String {
        switch self {
        case .invalidDuration: "Duration must be an integer from 1 to 3600 seconds."
        case .assertionFailed(let code): "IOPMAssertionCreateWithName failed: \(code)"
        }
    }
}

func run() throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 1 || arguments.count == 2,
          let duration = Int(arguments.count == 2 ? arguments[1] : "15"),
          (1...3600).contains(duration) else {
        throw AwakeTestError.invalidDuration
    }

    let reason = "ChatGPT Awake Phase 0 ordinary idle sleep test"
    var assertionID = IOPMAssertionID(0)
    let result = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        reason as CFString,
        &assertionID
    )
    guard result == kIOReturnSuccess else {
        throw AwakeTestError.assertionFailed(result)
    }

    print("Created PreventUserIdleSystemSleep assertion id=\(assertionID)")
    print("Reason: \(reason)")
    print("Holding for \(duration) seconds. This does not prove lid-closed operation.")
    defer {
        let releaseResult = IOPMAssertionRelease(assertionID)
        if releaseResult == kIOReturnSuccess {
            print("Released assertion id=\(assertionID)")
        } else {
            fputs("Failed to release assertion id=\(assertionID): \(releaseResult)\n", stderr)
        }
    }
    Thread.sleep(forTimeInterval: TimeInterval(duration))
}

do {
    try run()
} catch {
    fputs("awake-test: \(error)\n", stderr)
    exit(1)
}
