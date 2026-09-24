import Foundation

struct Heartbeat: Decodable {
    let sequence: UInt64
    let wallTime: Date
    let pid: Int32
    let processElapsedSeconds: Double
    let machAbsoluteNanoseconds: UInt64
    let machContinuousNanoseconds: UInt64
    let powerSource: String
    let clamshellClosed: Bool?
}

func run() throws -> Int32 {
    guard CommandLine.arguments.count == 2 else {
        fputs("Usage: heartbeat-analyze INPUT.jsonl\n", stderr)
        return 2
    }
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let content = try String(contentsOf: url, encoding: .utf8)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let beats = try content.split(separator: "\n").map { try decoder.decode(Heartbeat.self, from: Data($0.utf8)) }
    guard let first = beats.first, let last = beats.last, beats.count >= 2 else {
        fputs("Need at least two complete heartbeats.\n", stderr)
        return 2
    }

    var maxWallGap = 0.0
    var maxSleepClockDelta = 0.0
    var anomalies: [String] = []
    for (previous, current) in zip(beats, beats.dropFirst()) {
        let wallGap = current.wallTime.timeIntervalSince(previous.wallTime)
        let clocksAdvanced = current.machAbsoluteNanoseconds > previous.machAbsoluteNanoseconds &&
            current.machContinuousNanoseconds > previous.machContinuousNanoseconds
        maxWallGap = max(maxWallGap, wallGap)
        if current.sequence != previous.sequence + 1 || current.pid != previous.pid ||
            current.processElapsedSeconds <= previous.processElapsedSeconds ||
            !clocksAdvanced {
            anomalies.append("sequence/PID/clock discontinuity near beat \(current.sequence)")
        }
        let sleepClockDelta: Double
        if clocksAdvanced {
            let absoluteGap = Double(current.machAbsoluteNanoseconds - previous.machAbsoluteNanoseconds) / 1e9
            let continuousGap = Double(current.machContinuousNanoseconds - previous.machContinuousNanoseconds) / 1e9
            sleepClockDelta = continuousGap - absoluteGap
            maxSleepClockDelta = max(maxSleepClockDelta, sleepClockDelta)
        } else {
            sleepClockDelta = 0
        }
        if wallGap > 10 {
            anomalies.append(String(format: "%.1fs heartbeat gap before beat %llu", wallGap, current.sequence))
        }
        if sleepClockDelta > 2 {
            anomalies.append(String(format: "%.1fs sleep-clock divergence before beat %llu", sleepClockDelta, current.sequence))
        }
    }
    let formatter = ISO8601DateFormatter()
    print("Start: \(formatter.string(from: first.wallTime))")
    print("End: \(formatter.string(from: last.wallTime))")
    print("Wall duration: \(Int(last.wallTime.timeIntervalSince(first.wallTime)))s")
    print("Heartbeats: \(beats.count); PID: \(first.pid)")
    print(String(format: "Largest heartbeat gap: %.2fs", maxWallGap))
    print(String(format: "Largest continuous-minus-absolute clock gap: %.2fs", maxSleepClockDelta))
    print("Power source at start/end: \(first.powerSource)/\(last.powerSource)")
    let closedSamples = beats.filter { $0.clamshellClosed == true }.count
    let openSamples = beats.filter { $0.clamshellClosed == false }.count
    let unknownSamples = beats.count - closedSamples - openSamples
    print("Clamshell samples: closed=\(closedSamples), open=\(openSamples), unknown=\(unknownSamples)")
    var segmentState = first.clamshellClosed
    var segmentStart = first.wallTime
    var segmentLast = first.wallTime
    var longestClosedSpan = 0.0
    for beat in beats.dropFirst() {
        if beat.clamshellClosed != segmentState {
            if segmentState == true {
                longestClosedSpan = max(longestClosedSpan, segmentLast.timeIntervalSince(segmentStart))
            }
            let label = beat.clamshellClosed.map { $0 ? "closed" : "open" } ?? "unknown"
            print("Clamshell state changed to \(label) at \(formatter.string(from: beat.wallTime))")
            segmentState = beat.clamshellClosed
            segmentStart = beat.wallTime
        }
        segmentLast = beat.wallTime
    }
    if segmentState == true {
        longestClosedSpan = max(longestClosedSpan, segmentLast.timeIntervalSince(segmentStart))
    }
    print(String(format: "Longest observed continuous closed span: %.1fs", longestClosedSpan))
    if anomalies.isEmpty {
        print("Heartbeat continuity: NO ANOMALY DETECTED")
    } else {
        print("Heartbeat continuity: ANOMALY")
        anomalies.prefix(20).forEach { print("- \($0)") }
    }
    print("This log alone cannot prove lid closure. Correlate with pmset sleep/wake log and physical test notes.")
    return anomalies.isEmpty ? 0 : 1
}

do {
    exit(try run())
} catch {
    fputs("heartbeat-analyze: \(error)\n", stderr)
    exit(2)
}
