/// One line the traced child writes to standard error before it runs a piece of the author's code. The process can
/// die in the next call, so each line must stand alone: the parent reads the last one to learn what was running.
enum TraceEvent: Equatable {
    /// The initial states are about to be built.
    case initial
    /// A newly reached state, with the state and action it was reached from. Written after the step that made it.
    case state(id: Int, parent: Int?, action: String?, description: String)
    /// The invariants, reachability predicates and state constraint of a state are about to be evaluated.
    case properties(id: Int)
    /// An action is about to run from a state.
    case step(id: Int, action: String)
    /// The action constraint is about to be evaluated on a step of an action from a state.
    case actionConstraint(id: Int, action: String)

    static let prefix = "SWIFTTLA-TRACE"

    func write() { writeToStandardError(line) }

    /// Tab-separated fields with tabs, newlines and backslashes escaped, so one event is one line.
    var line: String {
        let fields = switch self {
        case .initial: ["initial"]
        case .state(let id, let parent, let action, let description):
            ["state", String(id), parent.map(String.init) ?? "", action ?? "", description]
        case .properties(let id): ["properties", String(id)]
        case .step(let id, let action): ["step", String(id), action]
        case .actionConstraint(let id, let action): ["actionConstraint", String(id), action]
        }
        return ([Self.prefix] + fields.map(Self.escape)).joined(separator: "\t") + "\n"
    }

    /// Nil for a line the child did not write as an event, such as a message from the Swift runtime.
    init?(line: Substring) {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(Self.unescape)
        guard fields.count >= 2, fields[0] == Self.prefix else { return nil }
        switch (fields[1], fields.count) {
        case ("initial", 2):
            self = .initial
        case ("state", 6):
            guard let id = Int(fields[2]) else { return nil }
            self = .state(id: id, parent: Int(fields[3]), action: fields[4].isEmpty ? nil : fields[4], description: fields[5])
        case ("properties", 3):
            guard let id = Int(fields[2]) else { return nil }
            self = .properties(id: id)
        case ("step", 4):
            guard let id = Int(fields[2]) else { return nil }
            self = .step(id: id, action: fields[3])
        case ("actionConstraint", 4):
            guard let id = Int(fields[2]) else { return nil }
            self = .actionConstraint(id: id, action: fields[3])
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

/// What the traced child wrote before it died: every state it reached and the last thing it started.
struct TraceLog {
    private var states: [Int: (parent: Int?, action: String?, description: String)] = [:]
    private var last: TraceEvent?

    init(_ standardError: String) {
        for line in standardError.split(separator: "\n") {
            guard let event = TraceEvent(line: line) else { continue }
            if case .state(let id, let parent, let action, let description) = event {
                states[id] = (parent, action, description)
            } else {
                last = event
            }
        }
    }

    /// The issue text: what was running, from which state, and the trace from an initial state to it.
    /// What trapped, then `detail` (where Swift stopped and what it said), then the trace to the state. The reader
    /// wants the failing line first; the trace explains how the model got there.
    func finding(model: String, detail: String = "") -> String {
        switch last {
        case .step(let id, let action):
            "\(model) trapped in action \(action) from state \(describe(id))." + detail + "\n" + trace(to: id)
        case .actionConstraint(let id, let action):
            "\(model) trapped while evaluating its action constraint on a step of action \(action) from state "
                + "\(describe(id))." + detail + "\n" + trace(to: id)
        case .properties(let id):
            "\(model) trapped while evaluating its invariants, reachability predicates or state constraint "
                + "in state \(describe(id))." + detail + "\n" + trace(to: id)
        case .initial:
            "\(model) trapped while building its initial states." + detail
        default:
            "\(model) trapped before the traced rerun named a step." + detail
        }
    }

    private func describe(_ id: Int) -> String { states[id]?.description ?? "#\(id)" }

    /// One line per state, in the report's form: the start, then `.action → state` for each step.
    private func trace(to id: Int) -> String {
        var lines: [String] = []
        var current: Int? = id
        // Each state is reached once, so a walk longer than the number of states means a broken log, not a trace.
        while let node = current, let state = states[node], lines.count <= states.count {
            lines.append(state.action.map { ".\($0) → \(state.description)" } ?? "start \(state.description)")
            current = state.parent
        }
        return "The trace to this state:\n" + lines.reversed().map { "  " + $0 }.joined(separator: "\n")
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
