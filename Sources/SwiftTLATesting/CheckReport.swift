import Foundation
import SwiftTLA

/// What `#check` found, for a test to assert on with ordinary `#expect`.
///
/// ```swift
/// @Test func holds() async throws {
///     let report = try await #check(CyclingCounter.self)
///     #expect(report.distinctStates == 3)
/// }
/// ```
///
/// A check that does not hold has already recorded an issue when the report arrives, so a test needs no assertion
/// to fail on a violation. The counts are those of the search the checker ran in its child process.
public struct CheckReport: Sendable, Equatable, Codable {
    /// How the search ended.
    public enum Outcome: Sendable, Equatable, Codable {
        /// The search finished and every claim of the model held.
        case held
        /// A claim, named as the report names it, failed. The first by name when several failed.
        case violated(String)
        /// A reached state has no enabled action, and the model checks deadlock.
        case deadlocked
        /// The search stopped at its state limit before it finished.
        case stateLimitReached
        /// The search finished, but the checker could not decide a claim, named as the report names it.
        case undetermined(String)
    }

    public let outcome: Outcome
    /// The distinct states the search reached.
    public let distinctStates: Int
    /// The transitions between them that the search kept.
    public let transitions: Int
    /// The highest breadth-first level the search reached: 1 when only initial states were reached.
    public let depth: Int
    /// The claims that held, sorted by name. A `@Reachable` claim holds when the search reached it.
    public let claimsHeld: [String]
    /// The Swift names of the model's `@Constraint` and `@ActionConstraint` declarations, which limited the search.
    public let constraintsApplied: [String]
    /// The fairness the search assumed, as the report writes it: `weak advance`, `strong serve`.
    public let fairnessAssumed: [String]

    public init(outcome: Outcome, distinctStates: Int, transitions: Int, depth: Int, claimsHeld: [String],
                constraintsApplied: [String], fairnessAssumed: [String]) {
        self.outcome = outcome
        self.distinctStates = distinctStates
        self.transitions = transitions
        self.depth = depth
        self.claimsHeld = claimsHeld
        self.constraintsApplied = constraintsApplied
        self.fairnessAssumed = fairnessAssumed
    }

    /// The summary of the checker's report. Nil when the search did not count its traversal.
    init?<Machine: StateMachine>(_ report: SwiftTLA.CheckReport<Machine>) {
        let coverage = report.coverage
        guard let traversal = coverage.context.traversal else { return nil }
        func name(_ property: Machine.Property) -> String {
            Machine.propertyDisplayNames[property] ?? String(describing: property)
        }
        let results = coverage.propertyResults
        let failed = results.filter { $0.value.expected != nil && $0.value.observed != $0.value.expected }
        let violated = failed.filter { $0.value.observed != nil }.keys.map(name).sorted()
        let undecided = failed.filter { $0.value.observed == nil }.keys.map(name).sorted()
        let met = switch coverage.selectionSummary {
        case .metWithinScope, .noRequirements: true
        case .failed, .undetermined: false
        }
        outcome = if coverage.stopReason == .exhausted && met {
            .held
        } else if let first = violated.first {
            .violated(first)
        } else if coverage.deadlockResult?.observed == .violated {
            .deadlocked
        } else if coverage.stopReason == .stateLimit {
            .stateLimitReached
        } else {
            .undetermined(undecided.first ?? "deadlock")
        }
        distinctStates = traversal.distinctStates
        transitions = traversal.retainedTransitions
        depth = traversal.maximumLevel
        claimsHeld = results.filter { $0.value.observed == .satisfied }.keys.map(name).sorted()
        constraintsApplied = Machine.stateConstraintNames + Machine.actionConstraintNames
        fairnessAssumed = coverage.context.fairnessResolution == .resolved
            ? coverage.context.traversalFairness.map(\.reportDescription) : []
    }
}

/// `#check` returns no report when the check stopped before the checker could write one: the model trapped, the child
/// could not start or run, or the platform has no child processes. The issue recorded at the `#check` says why.
public struct CheckReportUnavailable: Error, CustomStringConvertible {
    public let model: String

    public var description: String {
        "\(model) has no check report: the check stopped before it finished. The issue recorded at the #check says why."
    }
}

/// The report as the first child writes it on standard output, between two marker lines, and as the parent reads it.
/// The author's own code may print too, so the markers say where the report is.
enum ReportOutput {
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
