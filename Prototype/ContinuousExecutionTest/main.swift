import Darwin
import Foundation
import IOKit
import IOKit.ps

struct Heartbeat: Codable {
    let sequence: UInt64
    let wallTime: Date
    let pid: Int32
    let processElapsedSeconds: Double
    let machAbsoluteNanoseconds: UInt64
    let machContinuousNanoseconds: UInt64
    let powerSource: String
    let clamshellClosed: Bool?
}

func nanoseconds(_ ticks: UInt64, timebase: mach_timebase_info_data_t) -> UInt64 {
    let value = Double(ticks) * Double(timebase.numer) / Double(timebase.denom)
    return UInt64(value)
}

func powerSource() -> String {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else {
        return "unknown"
    }
    let label = source as String
    if label == "AC Power" { return "AC" }
    if label == "Battery Power" { return "Battery" }
    return label
}

func clamshellClosed() -> Bool? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard service != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(service) }
    guard let property = IORegistryEntryCreateCFProperty(
        service,
        "AppleClamshellState" as CFString,
        kCFAllocatorDefault,
        0
    )?.takeRetainedValue() else { return nil }
    return property as? Bool
}

func run() throws {
    let arguments = CommandLine.arguments
    guard arguments.count == 3 || arguments.count == 4,
          let interval = Int(arguments[2]), (1...5).contains(interval) else {
        throw NSError(domain: "ContinuousExecutionTest", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Usage: continuous-execution-test OUTPUT.jsonl INTERVAL_SECONDS(1...5) [DURATION_SECONDS(1...7200)]"])
    }
    let duration: Int?
    if arguments.count == 4 {
        guard let parsed = Int(arguments[3]), (1...7200).contains(parsed) else {
            throw NSError(domain: "ContinuousExecutionTest", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Duration must be an integer from 1 to 7200 seconds."])
        }
        duration = parsed
    } else {
        duration = nil
    }
    let outputURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
    let directory = outputURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: outputURL.path) {
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
    }
    let handle = try FileHandle(forWritingTo: outputURL)
    defer { try? handle.close() }
    try handle.seekToEnd()
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let startedAbsolute = mach_absolute_time()
    var sequence: UInt64 = 0
    let startedWall = Date()
    let durationDescription = duration.map { "\($0)s" } ?? "until interrupted"
    print("Writing heartbeats to \(outputURL.path); interval=\(interval)s; duration=\(durationDescription); pid=\(getpid())")
    while true {
        sequence += 1
        let nowAbsolute = mach_absolute_time()
        let nowContinuous = mach_continuous_time()
        let beat = Heartbeat(
            sequence: sequence,
            wallTime: Date(),
            pid: getpid(),
            processElapsedSeconds: Double(nanoseconds(nowAbsolute - startedAbsolute, timebase: timebase)) / 1e9,
            machAbsoluteNanoseconds: nanoseconds(nowAbsolute, timebase: timebase),
            machContinuousNanoseconds: nanoseconds(nowContinuous, timebase: timebase),
            powerSource: powerSource(),
            clamshellClosed: clamshellClosed()
        )
        var data = try encoder.encode(beat)
        data.append(0x0A)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        let lidState = beat.clamshellClosed.map { $0 ? "closed" : "open" } ?? "unknown"
        print("heartbeat \(sequence) \(beat.wallTime) AC=\(beat.powerSource) lid=\(lidState)")
        if let duration, Date().timeIntervalSince(startedWall) >= Double(duration) { break }
        Thread.sleep(forTimeInterval: TimeInterval(interval))
    }
    print("Finished after \(Int(Date().timeIntervalSince(startedWall))) wall-clock seconds.")
}

do {
    try run()
} catch {
    fputs("continuous-execution-test: \(error)\n", stderr)
    exit(1)
}
