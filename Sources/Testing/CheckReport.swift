import Foundation
import SwiftTLA

/// Everything `#check` found, for a test to assert on with ordinary `#expect` and for a reader to read.
///
/// ```swift
/// @Test func holds() async throws {
///     let report = try await #check(CyclingCounter.self)
///     #expect(report.outcome == .held)
///     #expect(report.distinctStates == 3)
/// }
/// ```
///
/// A check that does not hold has already recorded one issue when the report arrives, so a test needs no assertion to
/// fail on a finding. The issue's text is `description`. The report says what was checked and under which limits,
/// what the search reached, and, for every outcome but `.held`, the steps that lead to the finding. Print it, or read
/// `verboseDescription` for every field of every state of the trace.
public struct CheckReport: Sendable, Equatable, Codable, CustomStringConvertible {
    /// How the check ended.
    public enum Outcome: Sendable, Equatable, Codable {
        /// The search finished and every checked claim holds. A `@Reachable` claim the search did not reach is listed
        /// as `.notReached` in `claims`, and does not change the outcome.
        case held
        /// A claim, named by its Swift name, fails. The first by name when several fail. `trace` shows the steps.
        case violated(String)
        /// The search reached a state where a process has not finished and no step is possible. A model with no
        /// process never stops this way, and a process that reached its end is finished.
        case stopped
        /// The model's own code stopped the process: an overflow, a missing value, a failed `precondition`.
        case crashed(Crash)
        /// The built-in claim "every input leads to idle" fails: after the steps of `trace`, the model's inside steps
        /// (its processes' turns, its members' turns and deliveries) can repeat for ever, the cycle `trace.cycleStart`
        /// marks, with every turn that can run along it taking its turn. A `send` there may never return. Checked
        /// for a model with an input, once every claim holds.
        case neverIdle
        /// Every input leads to idle, but from the last state of `trace` one run takes `steps` inside steps: more than
        /// `guard`, the most a running model takes before it stops with `MachineRunError.stillRunning`.
        case runsPastGuard(steps: Int, guard: Int)
        /// The search reached `maximumStates` before it finished.
        case stateLimitReached
        /// The search finished, but the checker could not decide this claim.
        case undetermined(String)
    }

    /// Why a check left its search over linked classes and searched the concrete model with its whole state limit.
    public struct Recovery: Sendable, Equatable, Codable {
        public enum Reason: String, Sendable, Equatable, Codable {
            /// The search reached a state that no linked class holds. Discovery starts from the members the model
            /// starts with, and a step can build a member it never saw, so this is an ordinary limit of discovery.
            case projectionFailed = "a reached state has no linked class"
            /// A trace found with linked classes did not replay on the concrete model. Validated classes always
            /// replay, so this is a defect of SwiftTLA, and the check records an issue that says so.
            case replayFailed = "a witness did not replay on the concrete model"
            /// The model's code stopped while discovery tried inputs on a linked member that no reachable state may
            /// send. The concrete search runs only the steps the model takes.
            case discoveryStopped = "the model stopped while its linked members were explored"
        }

        public let reason: Reason
    }

    /// What `#check` records as an issue when the checker disagreed with itself, or nil.
    var checkerDefect: String? {
        guard recovery?.reason == .replayFailed else { return nil }
        return "SwiftTLA's linked classes disagreed with the concrete model. The result below comes from the concrete "
            + "search. Please report this."
    }

    /// What a checked claim's search found.
    public enum ClaimResult: String, Sendable, Equatable, Codable {
        /// The claim holds in every state or behavior the search reached.
        case held
        /// The claim fails.
        case violated
        /// A `@Reachable` claim: the search reached a state where it is true. `witnesses` has the steps.
        case reached
        /// A `@Reachable` claim: the finished search reached no state where it is true.
        case notReached
        /// The search ended before it could decide the claim, or the checker cannot decide it.
        case undetermined
    }

    /// Where the model's code stopped the process. Its last published site names what was running. Swift's message and the
    /// line it names come from what the Swift runtime wrote. Each is nil when it was not found.
    public struct Crash: Sendable, Equatable, Codable {
        /// What was running: `action sell(seat: 3)`, `the action constraint on a step of sell(seat: 3)`, `the claims and
        /// constraints of a state` or `building the initial states`. Nil when the original child left no usable site.
        public let during: String?
        /// What Swift said, such as `Unexpectedly found nil while unwrapping an Optional value`.
        public let message: String?
        /// The file and line Swift named.
        public let file: String?
        public let line: Int?
        /// The signal that stopped the process, such as `SIGILL`.
        public let signal: String

        public init(during: String?, message: String?, file: String?, line: Int?, signal: String) {
            self.during = during
            self.message = message
            self.file = file
            self.line = line
            self.signal = signal
        }
    }

    /// One state of a trace and the step into it.
    public struct Step: Sendable, Equatable, Codable {
        /// The step as Swift prints the action, with its arguments: `sell(seat: 3)`. Nil for a starting state.
        public let action: String?
        /// The action's arguments by label, each as Swift prints it: `["seat": "3"]`. An argument without a label is
        /// named by its position, `0`.
        public let arguments: [String: String]
        /// The state after the step: each field by name, as Swift prints its value. A member's field is under its role,
        /// `phone.state`, and the messages waiting on a wire are `phone.pairRequest waiting`.
        public let state: [String: String]

        /// The actual moves and FIFO events of this turn of a composed model, including its initial queues.
        public let turn: RecordedTurn?

        /// A composed turn already carries its own binding. A leaf retains it directly.
        var leafChoice: RecordedChoice?
        package var choice: RecordedChoice? { turn?.choice ?? leafChoice }

        public init(action: String?, arguments: [String: String], state: [String: String], turn: RecordedTurn? = nil) {
            self.turn = turn
            self.action = action
            self.arguments = arguments
            self.state = state
        }
    }

    /// One search with swaps: the claims it checked, the values it swapped and what it reached.
    public struct SwappedSearch: Sendable, Equatable, Codable {
        /// The claims, by Swift name, sorted.
        public let claims: [String]
        /// The values swapped, as the model's formal values write them: `blt`.
        public let swapped: [String]
        /// The values of the same enums that stayed in place, because the model's code or one of these claims names
        /// them.
        public let fixed: [String]
        /// The states the search kept: one for each family of states that swaps turn into each other.
        public let states: Int?
        public let transitions: Int?
        public let depth: Int?
        /// Whether the search reached `maximumStates` before it finished.
        public let reachedLimit: Bool
    }

    /// The steps from a starting state to a finding.
    public struct Trace: Sendable, Equatable, Codable {
        /// The starting state first, then one entry for each step.
        public let steps: [Step]
        /// For a behavior that repeats forever (a failing `@Temporal` claim): the position in `steps` of the state the
        /// cycle starts from. The last step returns to that state, and the steps after it repeat forever.
        public let cycleStart: Int?
        /// For a behavior that repeats forever: the actions possible in every state of the repeating part and never
        /// taken there, by Swift name. `@Fair` on one of them rules the behavior out.
        public let alwaysPossible: [String]
        /// For a behavior that repeats forever: the actions possible in some states of the repeating part and never
        /// taken there. `@Fair(.strong)` on one of them rules the behavior out.
        public let repeatedlyPossible: [String]

        public init(steps: [Step], cycleStart: Int? = nil, alwaysPossible: [String] = [], repeatedlyPossible: [String] = []) {
            self.steps = steps
            self.cycleStart = cycleStart
            self.alwaysPossible = alwaysPossible
            self.repeatedlyPossible = repeatedlyPossible
        }
    }

    /// The model's type name, as `#check` names it.
    public let model: String
    public internal(set) var outcome: Outcome
    /// For a violated claim made once for each id, the id whose promise fails: `ann` in `everyoneEats[ann]`.
    public internal(set) var violatedId: String?
    /// Every checked claim by its Swift name, with what the search found. A member's claim is `role.name`.
    public internal(set) var claims: [String: ClaimResult]
    /// The model's claims that `claims:` left out, sorted. They were not evaluated at all.
    public let claimsLeftOut: [String]
    /// The names of the model's `@Constraint` and `@ActionConstraint` declarations, which limited the search.
    public let constraintsApplied: [String]
    /// The fairness the search assumed, as the report writes it: `weak advance`, `strong serve`. Nil when the check
    /// crashed before the fairness was known.
    public let fairnessAssumed: [String]?
    /// The state limit of the check, as `#check` was given it. A recovered check gives its concrete search the whole
    /// limit.
    public let maximumStates: Int
    /// Set when the search over linked classes could not stand and the check searched the concrete model instead.
    public internal(set) var recovery: Recovery?
    /// The distinct states the search reached. Nil when the check crashed, because the search did not finish
    /// counting, and nil when linked classes stood in for reached states: then `exploredKeys` counts the search.
    public internal(set) var distinctStates: Int?
    /// Validated local evidence for this model. The reusable table stays in checker storage.
    public internal(set) var reduction: LinkedReductionSummary?
    /// Why the current check did not publish reusable local evidence.
    public internal(set) var reductionUnavailable: String?
    /// The linked roles considered by this check and the reason each stayed concrete, if any.
    public internal(set) var linkedRoles: [LinkedCheckScope]?
    /// The keys the search explored when linked classes stood in for reached states: each key is one class of
    /// equivalent states, so this is not a count of reached states. Nil for every other check, which counts
    /// `distinctStates`.
    public internal(set) var exploredKeys: Int?
    /// True when the checker replayed all reported reduced witnesses on concrete machines.
    public internal(set) var replayedLinkedWitnesses: Bool?
    /// The searches the check made with swaps of values the compiler proved the model treats alike, such as the
    /// fillings of a deli's orders. Each visited one state of each family of states that swaps turn into each other.
    /// Nil when the check swapped nothing; then `distinctStates` counts its one search.
    public internal(set) var swappedSearches: [SwappedSearch]?
    /// Why the check searched without swaps although the compiler proved some values interchangeable.
    public internal(set) var swapsUnavailable: String?
    /// For a check whose VIEW values were compared by 64-bit fingerprints: the chance that two of the
    /// `distinctStates` stored fingerprints are equal, assuming uniform independent hashes. A collision merges two
    /// different VIEW values, so the result is probabilistic. Nil when the check compared VIEW values exactly or
    /// had no VIEW.
    public internal(set) var viewFingerprintCollisionOdds: Double?
    /// The transitions between them that the search kept. Nil when the check crashed.
    public let transitions: Int?
    /// The actions that ran Swift the export cannot translate. TLC trusts the results this check recorded for them: it
    /// checks the search, the claims and the guards, but takes those actions' writes from the check.
    public internal(set) var untranslatedActions: [String]?
    /// How many separate runs, each with a fresh hash seed, gave the same results for those actions.
    public internal(set) var untranslatedRuns: Int?
    /// Whether every reached state's untranslated actions also ran again on copies with rebuilt Sets and Dictionaries.
    /// False when the model's state is not one value the check can rebuild.
    public internal(set) var untranslatedRebuilt: Bool?
    /// The highest breadth-first level the search reached: 1 when only starting states were reached. Nil when the
    /// check crashed.
    public let depth: Int?
    /// The steps to the finding, for every outcome but `.held`, `.stateLimitReached` and `.undetermined`. Nil when
    /// the checker has no trace for the finding.
    public internal(set) var trace: Trace?
    /// For each `@Reachable` claim the search reached, the steps to a state where it is true.
    public let witnesses: [String: Trace]
    /// For a model with an input whose every run stops: the most inside steps one run takes, after an input or at
    /// the start. Nil when the model takes no input, or when the check did not get that far.
    public internal(set) var longestRun: Int?
    /// Why the built-in claim "every input leads to idle" was not judged, when it was not: a model with no input has
    /// no `send` to hang, so the claim leaves it alone, and its outcome says nothing about whether its runs stop.
    public internal(set) var idleNotJudged: String?
    /// The bound the check put on each of the model's dictionary members, by name, `["devices": 3]`: what holds,
    /// holds within them. Empty for a model without one, whose check is exhaustive.
    public let copies: [String: Int]

    public init(model: String, outcome: Outcome, claims: [String: ClaimResult], claimsLeftOut: [String],
                constraintsApplied: [String], fairnessAssumed: [String]?, maximumStates: Int,
                distinctStates: Int?, transitions: Int?, depth: Int?, trace: Trace?, witnesses: [String: Trace],
                copies: [String: Int] = [:]) {
        self.model = model
        self.outcome = outcome
        self.claims = claims
        self.claimsLeftOut = claimsLeftOut
        self.constraintsApplied = constraintsApplied
        self.fairnessAssumed = fairnessAssumed
        self.maximumStates = maximumStates
        self.distinctStates = distinctStates
        self.transitions = transitions
        self.depth = depth
        self.trace = trace
        self.witnesses = witnesses
        self.copies = copies
    }

    /// The bounds as the report states them: `3 devices at once`, by name.
    public var bounds: [String] { copies.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key) at once" } }

    /// The checked claims, sorted.
    public var claimsChecked: [String] { claims.keys.sorted() }

    /// The checked claims that held or were reached, sorted.
    public var claimsHeld: [String] {
        claims.filter { $0.value == .held || $0.value == .reached }.keys.sorted()
    }

    /// The report as text: the outcome first, then what was checked under which limits, what the search reached and
    /// the steps to the finding, each step with only the fields it changed.
    public var description: String { CheckReportText.render(self, verbose: false) }

    /// `description` with every field of every state of each trace.
    public var verboseDescription: String { CheckReportText.render(self, verbose: true) }
}

/// `#check` returns no report when the check could not run: the child could not start, the model could not be
/// checked, or the platform has no child processes. The issue recorded at the `#check` says why.
public struct CheckReportUnavailable: Error, CustomStringConvertible {
    public let model: String

    public var description: String {
        "\(model) has no check report: the check could not run. The issue recorded at the #check says why."
    }
}

/// The report as the first child writes it on standard output, between two marker lines, and as the parent reads it.
/// The author's own code may print too, so the markers say where the report is.
enum ReportOutput {
    static let discovery = "SWIFTTLA-LINKED-DISCOVERY\n"
    static let discovered = "SWIFTTLA-LINKED-READY\n"
    static let begin = "SWIFTTLA-REPORT-BEGIN"
    static let end = "SWIFTTLA-REPORT-END"

    static func text(_ report: CheckReport) throws -> String {
        let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        return begin + "\n" + json + "\n" + end + "\n"
    }

    /// Nil when the child wrote no report, or one this version cannot read.
    static func report(in standardOutput: [UInt8]) -> CheckReport? {
        let text = String(decoding: standardOutput, as: UTF8.self)
        guard let start = text.firstRange(of: begin + "\n"),
              let stop = text[start.upperBound...].firstRange(of: "\n" + end) else { return nil }
        return try? JSONDecoder().decode(CheckReport.self, from: Data(text[start.upperBound..<stop.lowerBound].utf8))
    }
}

extension CheckReport {
    /// This report, from the concrete search, as the check it recovers.
    func recovered(because reason: Recovery.Reason) -> Self {
        var report = self
        report.recovery = Recovery(reason: reason)
        report.reductionUnavailable = "concrete recovery: " + reason.rawValue
        return report
    }

    /// What the check found that the test did not expect, as the first lines of its issue, or nil when the check went as
    /// expected: every claim held, except that each claim of `failing` failed (violated, or not reached).
    func surprise(failing: Set<String>) -> String? {
        if failing.isEmpty { return outcome == .held ? nil : "" }
        switch outcome {
        case .crashed, .stopped, .stateLimitReached, .neverIdle, .runsPastGuard: return ""
        case .undetermined(let claim) where !failing.contains(claim): return ""
        default: break
        }
        let others = claims.filter { !failing.contains($0.key) }
        let unexpected = others.filter { $0.value == .violated || $0.value == .notReached }.keys.sorted()
        let undecided = others.filter { $0.value == .undetermined }.keys.sorted()
        let missing = failing.filter { claims[$0] != .violated && claims[$0] != .notReached }.sorted()
        var lines: [String] = []
        if !unexpected.isEmpty { lines.append("Failed, and not named in `failing:`: \(unexpected.joined(separator: ", ")).") }
        if !undecided.isEmpty {
            lines.append("Not decided, and not named in `failing:`: \(undecided.joined(separator: ", ")). "
                + "The check stops at the first failure, so check these claims in a check of their own.")
        }
        if !missing.isEmpty { lines.append("Named in `failing:`, but did not fail: \(missing.joined(separator: ", ")).") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n") + "\n\n"
    }
}
