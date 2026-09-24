import Foundation

private struct Event {
    let date: Date
    let kind: String
    let line: String
}

private func parseDate(_ value: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    formatter.isLenient = false
    return formatter.date(from: value)
}

private func parseISODate(_ value: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value)
}

private func run() throws -> Int32 {
    guard CommandLine.arguments.count == 4,
          let start = parseISODate(CommandLine.arguments[2]),
          let end = parseISODate(CommandLine.arguments[3]), start < end else {
        fputs("Usage: sleep-log-analyze PMSET_LOG START_ISO8601 END_ISO8601\n", stderr)
        return 2
    }
    let content = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    let timestampPattern = try NSRegularExpression(pattern: "^(\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2} [+-]\\d{4})\\s+(.*)$")
    let relevantPattern = try NSRegularExpression(pattern: "^(Wake Requests|Sleep|Wake|DarkWake)\\s+(.*)$")
    var events: [Event] = []
    var coverageDates: [Date] = []
    for line in content.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
        let nsLine = line as NSString
        let whole = NSRange(location: 0, length: nsLine.length)
        guard let timestampMatch = timestampPattern.firstMatch(in: line, range: whole),
              let timestampRange = Range(timestampMatch.range(at: 1), in: line),
              let payloadRange = Range(timestampMatch.range(at: 2), in: line),
              let date = parseDate(String(line[timestampRange])) else { continue }
        coverageDates.append(date)
        let payload = String(line[payloadRange])
        let nsPayload = payload as NSString
        guard let eventMatch = relevantPattern.firstMatch(in: payload, range: NSRange(location: 0, length: nsPayload.length)),
              let kindRange = Range(eventMatch.range(at: 1), in: payload),
              let detailsRange = Range(eventMatch.range(at: 2), in: payload) else { continue }
        let rawKind = String(payload[kindRange])
        let kind = rawKind == "Wake Requests" ? "WakeRequests" : rawKind
        let rawDetails = String(payload[detailsRange])
        let publicDetails: String
        if kind == "WakeRequests" {
            publicDetails = "scheduled wake request details redacted"
        } else if let usingRange = rawDetails.range(of: " Using ") {
            publicDetails = String(rawDetails[..<usingRange.lowerBound])
        } else {
            publicDetails = rawDetails
        }
        events.append(Event(date: date, kind: kind, line: publicDetails))
    }
    guard let firstDate = coverageDates.min(), let lastDate = coverageDates.max() else {
        fputs("No timestamped pmset log entries found.\n", stderr)
        return 2
    }
    let startCovered = firstDate <= start
    let endCovered = lastDate >= end
    let inWindow = events.filter { $0.date >= start && $0.date <= end }.sorted { $0.date < $1.date }
    let sleepLike = inWindow.filter { $0.kind == "Sleep" || $0.kind == "DarkWake" }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    print("Requested window: \(formatter.string(from: start)) to \(formatter.string(from: end))")
    print("Log coverage: \(formatter.string(from: firstDate)) to \(formatter.string(from: lastDate))")
    print("Window covered by timestamped log: \(startCovered && endCovered ? "YES" : "NO")")
    print("Sleep entries: \(inWindow.filter { $0.kind == "Sleep" }.count); DarkWake entries: \(inWindow.filter { $0.kind == "DarkWake" }.count); Wake entries: \(inWindow.filter { $0.kind == "Wake" }.count); Wake Requests: \(inWindow.filter { $0.kind == "WakeRequests" }.count)")
    for event in inWindow {
        print("\(formatter.string(from: event.date)) \(event.kind): \(event.line)")
    }
    if !startCovered || !endCovered {
        print("Sleep log result: INCOMPLETE COVERAGE")
        return 2
    }
    if !sleepLike.isEmpty {
        print("Sleep log result: SLEEP ACTIVITY DETECTED")
        return 1
    }
    print("Sleep log result: NO SLEEP OR DARKWAKE ENTRY IN WINDOW")
    print("Correlate this result with the heartbeat analyzer; neither log alone proves the lid was physically closed.")
    return 0
}

do {
    exit(try run())
} catch {
    fputs("sleep-log-analyze: \(error)\n", stderr)
    exit(2)
}
