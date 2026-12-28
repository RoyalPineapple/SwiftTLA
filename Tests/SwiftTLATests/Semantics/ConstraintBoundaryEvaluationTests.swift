import Foundation
@_spi(Checking) import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct ConstraintBoundaryEvaluationTests {
    #if os(macOS) || os(Linux)
    @Test("The first excluded successor still evaluates its enabled division at x=3")
    func reportsFailureOnExcludedSuccessor() async throws {
        // At x=3 the author's Int division traps. A thrown error, a skipped boundary
        // or a verdict would let the child return without the required signal.
        let child = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            SwiftTLATesting._runCheckInChild(named: "BoundaryDivision", claims: [], failing: [],
                                             fairness: nil, maximumStates: 20) {
                try BoundaryDivision.Machine.initialMachines()
            }
        }
        let output = String(decoding: child.standardErrorContent, as: UTF8.self)
        let site = try #require(CheckSite(from: output), "\(output)")
        defer { site.remove() }
        guard case .signal = child.exitStatus else {
            Issue.record("Expected an authored division trap, got \(child.exitStatus): \(output)")
            return
        }
        #expect(site.read()?.phase == "the actions of an excluded arrival")
        #expect(RuntimeFailure(output).message == "Division by zero", "\(output)")
    }
    #endif

    @Test("The check cannot report a failure beyond its boundary or from a skipped branch")
    func unobservedDivisionDoesNotFail() throws {
        let beforeBoundary = try DivisionAdmission.Machine.makeMachine(configuration: .init(
            stateLimit: 2, limitActions: false, guardDivision: false))
        let shortCircuited = try DivisionAdmission.Machine.makeMachine(configuration: .init(
            stateLimit: 4, limitActions: false, guardDivision: true))
        for (start, maximum) in [(beforeBoundary, 1), (shortCircuited, 3)] {
            let report = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 20)
            guard case .exhausted(let graph) = report.outcome else {
                Issue.record("Expected the admitted graph to exhaust")
                continue
            }
            #expect(graph.transitions.keys.map(\.state.x).max() == maximum)
        }
    }

    @Test("Pinned TLC reports the generated evaluation invariant at the excluded x=3 arrival",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCBoundaryFailure() throws {
        let bundle = try CheckedTurn(machine: BoundaryDivision.Machine.self, in: "ConstraintBoundaryEvaluationFixtures.swift").bundle
        let result = try pinnedTLCRun(bundle: bundle, id: "evaluation-constraint-boundary")
        try #require(result.outcome == .safetyViolation, "\(result.output)")
        try #require(result.output.contains("Invariant divide_defined is violated"), "\(result.output)")
        try requireExcludedTerminal(result.output, wireIntegers: bundle.usesConfiguredInt64)
        print("Semantic probe · evaluation-constraint-boundary · TLC=evaluation invariant at x=3")
    }
}

func requireExcludedTerminal(_ output: String, wireIntegers: Bool) throws {
    let start = try #require(output.range(of: "\nState ", options: .backwards), "\(output)")
    let lines = output[start.upperBound...].split(whereSeparator: \.isNewline).map { $0.filter { !$0.isWhitespace } }
    let value = wireIntegers ? #"<<"__SwiftTLA_UTF8_V1__INT64",0,0,0,3>>"# : "3"
    try #require(lines.contains("x=\(value)") || lines.contains("/\\x=\(value)"), "\(output)")
}
