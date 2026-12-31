import Foundation

/// The check setup and assumption names come from the original process, as does the crash signal.
/// An ordinary model check publishes the current operation through its mapped slot.
struct TraceLog {
    private var setup: CheckSetup?
    private var assumption: String?

    init(_ standardError: String) {
        let marker = "SWIFTTLA-ASSUMPTION "
        let fairness = "SWIFTTLA-FAIRNESS "
        for line in standardError.split(separator: "\n") {
            if line.hasPrefix(CheckSetup.marker) {
                let payload = Data(line.dropFirst(CheckSetup.marker.count).utf8)
                setup = try? JSONDecoder().decode(CheckSetup.self, from: payload)
            } else if line.hasPrefix(fairness) {
                let payload = Data(line.dropFirst(fairness.count).utf8)
                setup?.fairness = try? JSONDecoder().decode([String].self, from: payload)
            } else if line.hasPrefix(marker) {
                assumption = "assumption " + line.dropFirst(marker.count)
            }
        }
    }

    /// The process did not finish, so counts are unknown and every selected claim is undetermined.
    func report(model: String, maximumStates: Int, signal: String, failure: RuntimeFailure, location: CheckSite.Snapshot?,
                trace: CheckReport.Trace? = nil, complete: Bool = true) -> CheckReport {
        var during = location?.phase ?? assumption ?? "unknown phase (incomplete evidence)"
        if let source = location?.source, trace == nil || !complete {
            during += " (source \(source + 1), incomplete path)"
        }
        let crash = CheckReport.Crash(during: during, message: failure.message, file: failure.file, line: failure.line,
                                      signal: signal)
        return CheckReport(model: model, outcome: .crashed(crash),
                           claims: Dictionary(uniqueKeysWithValues: (setup?.claims ?? []).map { ($0, CheckReport.ClaimResult.undetermined) }),
                           claimsLeftOut: setup?.claimsLeftOut ?? [], constraintsApplied: setup?.constraints ?? [],
                           fairnessAssumed: setup?.fairness,
                           maximumStates: maximumStates, distinctStates: nil, transitions: nil, depth: nil,
                           trace: trace, witnesses: [:])
    }
}

/// What the Swift runtime wrote when it stopped the process: its message and the file and line it named. Each is nil
/// when the runtime wrote none, as for an overflow without a backtrace.
struct RuntimeFailure: Equatable {
    var message: String?
    var file: String?
    var line: Int?

    private static let markers = ["Fatal error: ", "Precondition failed: ", "Assertion failed: ", "Swift runtime failure: "]

    init(message: String? = nil, file: String? = nil, line: Int? = nil) {
        self.message = message
        self.file = file
        self.line = line
    }

    /// Reads `File.swift:58: Fatal error: Unexpectedly found nil …` and a backtrace's
    /// `… Swift runtime failure: arithmetic overflow at /path/File.swift:44:15`.
    init(_ standardError: String) {
        let lines = standardError.split(separator: "\n")
        guard let line = lines.first(where: { line in Self.markers.contains { line.contains($0) } }),
              let marker = Self.markers.first(where: { line.contains($0) }),
              let range = line.range(of: marker) else { return }
        var message = line[range.upperBound...]
        if marker == "Swift runtime failure: ", let at = message.range(of: " at ") { message = message[..<at.lowerBound] }
        self.message = message.trimmingCharacters(in: .whitespaces)
        if let place = Self.location(in: line) {
            (file, self.line) = place
        } else if let place = lines.lazy.compactMap({ Self.location(in: $0) }).first {
            (file, self.line) = place
        }
    }

    /// The first `path.swift:line` in `text`.
    static func location(in text: Substring) -> (String, Int)? {
        guard let suffix = text.range(of: ".swift:") else { return nil }
        let pathStart = text[..<suffix.lowerBound].lastIndex { $0 == " " || $0 == "\t" }.map { text.index(after: $0) }
            ?? text.startIndex
        let digits = text[suffix.upperBound...].prefix { $0.isNumber }
        guard let line = Int(digits) else { return nil }
        return (String(text[pathStart..<suffix.upperBound].dropLast()), line)
    }
}

/// What a child wrote to standard error, and the message it framed with `begin` and `end`.
struct ChildOutput {
    static let begin = "SWIFTTLA-CHECK-BEGIN"
    static let end = "SWIFTTLA-CHECK-END"

    let text: String

    init(_ standardError: [UInt8]) {
        text = String(decoding: standardError, as: UTF8.self)
    }

    /// The framed message, or everything the child wrote when it wrote no frame.
    var message: String {
        guard let start = text.firstRange(of: Self.begin + "\n"),
              let stop = text[start.upperBound...].firstRange(of: "\n" + Self.end) else { return text }
        return String(text[start.upperBound..<stop.lowerBound])
    }
}
