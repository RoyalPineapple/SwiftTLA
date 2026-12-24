import Foundation

/// One line the traced child writes to standard error before it runs a piece of the author's code. The process can
/// die in the next call, so each line must stand alone: the parent reads the last one to learn what was running.
enum TraceEvent: Equatable {
    /// What the check checks, as the JSON of a `CheckSetup`. The last one written holds.
    case setup(String)
    /// The initial states are about to be built.
    case initial
    /// A newly reached state, with the state it was reached from, and the step into it as the JSON of a
    /// `CheckReport.Step`. Written after the step that made it.
    case state(id: Int, parent: Int?, step: String)
    /// The invariants, reachability predicates and state constraint of a state are about to be evaluated.
    case properties(id: Int)
    /// An action is about to run from a state.
    case step(id: Int, action: String)
    /// The action constraint is about to be evaluated on a step of an action from a state.
    case actionConstraint(id: Int, action: String)
    /// The `@Assumption` property of an assumption-only model with this Swift name is about to run.
    case assumption(String)

    static let prefix = "SWIFTTLA-TRACE"

    func write() { writeToStandardError(line) }

    /// A value as one line of JSON, for a field of an event.
    static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// Tab-separated fields with tabs, newlines and backslashes escaped, so one event is one line.
    var line: String {
        let fields = switch self {
        case .setup(let json): ["setup", json]
        case .initial: ["initial"]
        case .state(let id, let parent, let step): ["state", String(id), parent.map(String.init) ?? "", step]
        case .properties(let id): ["properties", String(id)]
        case .step(let id, let action): ["step", String(id), action]
        case .actionConstraint(let id, let action): ["actionConstraint", String(id), action]
        case .assumption(let name): ["assumption", name]
        }
        return ([Self.prefix] + fields.map(Self.escape)).joined(separator: "\t") + "\n"
    }

    /// Nil for a line the child did not write as an event, such as a message from the Swift runtime.
    init?(line: Substring) {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(Self.unescape)
        guard fields.count >= 2, fields[0] == Self.prefix else { return nil }
        switch (fields[1], fields.count) {
        case ("setup", 3):
            self = .setup(fields[2])
        case ("initial", 2):
            self = .initial
        case ("state", 5):
            guard let id = Int(fields[2]) else { return nil }
            self = .state(id: id, parent: Int(fields[3]), step: fields[4])
        case ("properties", 3):
            guard let id = Int(fields[2]) else { return nil }
            self = .properties(id: id)
        case ("step", 4):
            guard let id = Int(fields[2]) else { return nil }
            self = .step(id: id, action: fields[3])
        case ("actionConstraint", 4):
            guard let id = Int(fields[2]) else { return nil }
            self = .actionConstraint(id: id, action: fields[3])
        case ("assumption", 3):
            self = .assumption(fields[2])
        default:
            return nil
        }
    }

    private static func escape(_ text: String) -> String {
        var escaped = ""
        for character in text {
            switch character {
            case "\\": escaped += "\\\\"
            case "\t": escaped += "\\t"
            case "\n": escaped += "\\n"
            case "\r", "\r\n": escaped += "\\n"
            default: escaped.append(character)
            }
        }
        return escaped
    }

    private static func unescape(_ text: Substring) -> String {
        var result = ""
        var escaping = false
        for character in text {
            if escaping {
                let unescaped: Character = switch character {
                case "t": "\t"
                case "n": "\n"
                default: character
                }
                result.append(unescaped)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }
}

/// What the traced child wrote before it died: what it checks, every state it reached and the last thing it started.
struct TraceLog {
    private var states: [Int: (parent: Int?, step: CheckReport.Step)] = [:]
    private var setup: CheckSetup?
    private var last: TraceEvent?

    init(_ standardError: String) {
        let decoder = JSONDecoder()
        for line in standardError.split(separator: "\n") {
            guard let event = TraceEvent(line: line) else { continue }
            switch event {
            case .state(let id, let parent, let step):
                if let step = try? decoder.decode(CheckReport.Step.self, from: Data(step.utf8)) { states[id] = (parent, step) }
            case .setup(let json):
                if let decoded = try? decoder.decode(CheckSetup.self, from: Data(json.utf8)) { setup = decoded }
            default:
                last = event
            }
        }
    }

    /// The report of a check whose first child crashed. The search did not finish, so it has no counts; every checked
    /// claim is undetermined. `failure` is what the Swift runtime wrote, `signal` the signal that stopped the first
    /// child. When the traced rerun did not crash, `crashed` is false and the report cannot say what was running.
    func report(model: String, maximumStates: Int, signal: String, failure: RuntimeFailure,
                crashed: Bool) -> CheckReport {
        let during: String?
        var trace: CheckReport.Trace?
        switch crashed ? last : nil {
        case .step(let id, let action):
            during = "action " + action
            trace = self.trace(to: id)
        case .actionConstraint(let id, let action):
            during = "the action constraint on a step of " + action
            trace = self.trace(to: id)
        case .properties(let id):
            during = "the claims and constraints of a state"
            trace = self.trace(to: id)
        case .initial:
            during = "building the initial states"
        case .assumption(let name):
            during = "assumption " + name
        default:
            during = nil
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

    /// The steps from a starting state to the state `id`, where the crashing piece of code started.
    private func trace(to id: Int) -> CheckReport.Trace? {
        var steps: [CheckReport.Step] = []
        var current: Int? = id
        // Each state is reached once, so a walk longer than the number of states means a broken log, not a trace.
        while let node = current, let state = states[node], steps.count <= states.count {
            steps.append(state.step)
            current = state.parent
        }
        return steps.isEmpty ? nil : CheckReport.Trace(steps: steps.reversed())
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
