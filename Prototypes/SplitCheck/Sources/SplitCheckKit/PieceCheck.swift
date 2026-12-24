import Foundation
import SwiftTLA
import SwiftTLATesting
import Testing

/// One `#check` of a piece (or of the full system), with how long it took.
///
/// `#check` is a macro that must be written where the model's type is known, so the test writes it and hands the
/// report here: `try await PieceCheck.run("KitchenHarness") { try await #check(KitchenHarness.self) }`.
public struct PieceCheck: Sendable {
    public let name: String
    public let report: SwiftTLATesting.CheckReport
    public let seconds: Double

    public init(name: String, report: SwiftTLATesting.CheckReport, seconds: Double) {
        self.name = name
        self.report = report
        self.seconds = seconds
    }

    public static func run(_ name: String, _ check: () async throws -> SwiftTLATesting.CheckReport) async throws -> PieceCheck {
        let start = Date()
        let report = try await check()
        return PieceCheck(name: name, report: report, seconds: Date().timeIntervalSince(start))
    }

    /// A check whose findings are data, not test failures: `#check` records an issue for each finding, which this
    /// marks as known. Nil when the check could not run.
    public static func quietly(_ name: String, _ check: () async throws -> SwiftTLATesting.CheckReport) async -> PieceCheck? {
        var result: PieceCheck?
        await withKnownIssue("a finding of \(name) is data for the verdict table", isIntermittent: true) {
            result = try await run(name, check)
        }
        return result
    }

    public var states: Int? { report.distinctStates }

    /// The claim's verdict, by the name the report gives it. Nil when this check did not check it.
    public func verdict(of claim: String) -> SwiftTLATesting.CheckReport.ClaimResult? { report.claims[claim] }

    /// The report's counterexample for `claim`, field by field: the report carries one trace, for the claim its
    /// outcome names. Nil for any other claim.
    public func counterexample(for claim: String) -> [Fields]? {
        guard report.outcome == .violated(claim), let trace = report.trace else { return nil }
        return trace.steps.map(\.state)
    }
}
