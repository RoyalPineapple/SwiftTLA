import Foundation
import SwiftTLA
import Testing

struct ConstraintBoundaryEvaluationTests {
    @Test("The excluded successor x=3 still exposes the reached division by zero")
    func reportsFailureOnExcludedSuccessor() throws {
        let machine = try BoundaryDivision.Machine.makeMachine()
        let failure = MachineActionEvaluationFailure(action: BoundaryDivision.Action.divide, reason: .divisionByZero)
        #expect(throws: failure) {
            try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 20)
        }
    }
}

extension ConstraintBoundaryEvaluationTests {
    @Test("The same failure reaches admission, action rejection, an excluded initial probe and invariant precedence")
    func divisionBoundaryVariants() throws {
        let admitted = try DivisionAdmission.Machine.makeMachine(configuration: .init(
            stateLimit: 4, limitActions: false, guardDivision: false))
        let rejectedAction = try DivisionAdmission.Machine.makeMachine(configuration: .init(
            stateLimit: 4, limitActions: true, guardDivision: false))
        var excludedInitial = try DivisionAdmission.Machine.makeMachine(configuration: .init(
            stateLimit: 3, limitActions: false, guardDivision: false))
        for _ in 0..<3 { try excludedInitial.send(.inc) }
        try #require(excludedInitial.state.x == 3)
        let initialAdmitted = try excludedInitial.satisfiesStateConstraint()
        try #require(!initialAdmitted)
        let failure = MachineActionEvaluationFailure(action: DivisionAdmission.Action.divide, reason: .divisionByZero)
        let cases: [(DivisionAdmission.Machine, Set<DivisionAdmission.Machine.Property>)] = [
            (admitted, []), (rejectedAction, []), (excludedInitial, []), (admitted, [.BeforeZeroDivisor])
        ]
        for (start, properties) in cases {
            #expect(throws: failure) {
                try start.checkReport(properties: properties, checkDeadlock: false, maximumStates: 20)
            }
        }
    }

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

    @Test("A boundary uses reached registers and level without committing its probe writes")
    func boundaryCheckingContextIsIsolated() throws {
        typealias Machine = RegisterSensitiveBoundary.Machine
        let failing = try Machine.makeMachine(configuration: .init(failAtBoundary: true))
        let failure = MachineActionEvaluationFailure(action: RegisterSensitiveBoundary.Action.divide, reason: .divisionByZero)
        try #require(throws: failure) {
            try failing.checkReport(properties: [], checkDeadlock: false, maximumStates: 5)
        }

        let successful = try Machine.makeMachine(configuration: .init(failAtBoundary: false))
        let report = try successful.checkReport(properties: [], checkDeadlock: false, maximumStates: 5)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the boundary probe to finish without admitting its states")
            return
        }
        let retained = try #require(graph.transitions[successful.snapshot])
        try #require(retained.map(\.action) == [.observe])
        try #require(retained.map(\.target.state.receipt) == [1])
        try #require(graph.transitions.keys.allSatisfy { $0.state.x == 0 })
        print("Semantic probe · evaluation-boundary-context · native=actual register and level with isolated writes")
    }

    @Test("An excluded arrival carries the actual failed site and its unread preceding write")
    func boundaryOverflowRetainsUnreadWrite() throws {
        let machine = try BoundaryOverflowPrefix.Machine.makeMachine()
        let expected = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        do {
            _ = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 5)
            Issue.record("Expected checked overflow on the excluded arrival")
        } catch let failure as MachineActionEvaluationFailure<BoundaryOverflowPrefix.Action> {
            try #require(failure.action == .overflow && failure.reason == expected)
            let ordered = try #require(failure.orderedFailure)
            try #require(ordered.action == 1 && ordered.target == 2 && ordered.reason == expected)
            try #require(ordered.before.map(\.target) == [1])
            try #require(ordered.before.map(\.value) == [.int(7)])
            try #require(ordered.site != ordered.before[0].binding)
            print("Semantic probe · evaluation-boundary-overflow · native=unread prefix write 7")
        }
        #expect(machine.state.x == 0 && machine.state.note == 0 && machine.state.sum == 0)
    }

    @Test("Pinned TLC reports the generated evaluation invariant at the excluded x=3 arrival",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredTLCBoundaryFailure() throws {
        let source = try compiledFixture(BoundaryDivision.self, in: "ConstraintBoundaryEvaluationFixtures.swift")
        let rendered = try source.render()
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let result = try pinnedTLCRun(bundle: bundle, id: "evaluation-constraint-boundary")
        try #require(result.outcome == .safetyViolation, "\(result.output)")
        try #require(result.output.contains("Invariant __SwiftTLAEvaluationOK is violated"), "\(result.output)")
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
