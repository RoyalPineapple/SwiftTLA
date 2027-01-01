@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct ServiceClaimSelectionTests {
    @Test("A checked service reads each reply and error domain once per choice")
    func selectedServiceDomains() throws {
        enum Failure: Error { case declined }
        var values = 0
        var errors = 0
        func replies() -> [Int] { values += 1; return [17] }
        func failures() -> [Failure] { errors += 1; return [.declined] }
        for branch in [0, 1] {
            let script = ChoiceScript()
            script.start([branch, 0])
            let (accepted, value, error) = try _serviceAttempt(replies(), failures(), site: "submit", services: nil, choices: script) {
                _ async throws(Failure) -> Int in fatalError("A check cannot run the gateway")
            }
            #expect(accepted == (branch == 0))
            #expect(value == 17 && error == .declined)
            #expect(values == branch + 1)
            #expect(errors == branch + 1)
        }

        let script = ChoiceScript()
        script.start([1, 0])
        let (finished, error) = try _serviceAttemptReturn(failures(), site: "cancel", services: nil, choices: script) {
            _ async throws(Failure) in fatalError("A check cannot run the gateway")
        }
        #expect(!finished && error == .declined)
        #expect(errors == 3)
    }

    @Test("The first runnable turn consumes one slot, a refused turn consumes none")
    func selectedOnly() throws {
        var execution = LiveExecution(stepLimit: 1)
        var visits: [Int] = []
        #expect(throws: LiveExecutionError.turnOutsideRun) {
            _ = try execution.next(count: 3) { _, _ in
                Issue.record("A turn was requested outside a run")
                return 0
            }
        }
        try execution.begin(inDomain: true)
        let first = try execution.next(count: 3) { position, allowed -> Int? in
            #expect(allowed)
            visits.append(position)
            return position == 2 ? 17 : nil
        }
        #expect(first?.number == 2 && first?.taken == 17)
        #expect(visits == [1, 2])
        #expect(execution.scheduler.order == [1, 3, 2])
        #expect(execution.committed == 1)
        #expect(throws: MachineRunError.stillRunning(steps: 1)) {
            _ = try execution.next(count: 3) { position, allowed -> Int? in
                #expect(!allowed)
                visits.append(position)
                return 23
            }
        }
        #expect(visits == [1, 2, 3])
        #expect(execution.scheduler.order == [1, 3, 2] && execution.committed == 1)
    }

    @Test("A temporal-only check never asks the subject to evaluate unselected state claims")
    func temporalOnly() throws {
        let machine = ReplyProbe()
        let report = try checkReport(named: "ReplyProbe", claims: ["steady"],
                                     failing: [], fairness: nil, maximumStates: 4) { [machine] }
        #expect(report.claims == ["steady": .held])
        #expect(machine.bindings.withLock { $0 } == 1)
        #expect(machine.entries.withLock { $0 } == 1)
        let queries = machine.stateQueries.withLock { $0 }
        #expect(queries.isEmpty)
    }

    @Test("Rendering a recorded reply never enters the subject again")
    func renderingUsesRecordedAnswer() throws {
        let machine = ReplyProbe(failOnAnswer: true)
        let selection = try ClaimSelection<ReplyProbe>(model: "ReplyProbe", selection: ["safe"])
        let search = try machine.checkReport(properties: selection.checked, checkDeadlock: false, maximumStates: 2)
        let attempts = machine.entries.withLock { $0 }
        try #require(attempts >= 2)
        for _ in 0..<2 {
            let report = try SwiftTLATesting.CheckReport(model: "ReplyProbe", search: search,
                                                         describedBy: machine, claims: selection)
            #expect(report.outcome == .violated("safe"))
            let steps = try #require(report.trace).steps
            try #require(steps.count == 2)
            #expect(steps[1].choice == RecordedChoice(taken: [1], sizes: [2], values: [.int(1)], inside: 1))
            #expect(machine.entries.withLock { $0 } == attempts)
        }
    }

    @Test("A silent reply preserves a genuine hold and leaves unselected formulas unread")
    func reportsOnlySelectedTemporalClaims() throws {
        let machine = ReplyProbe()
        let report = try checkReport(named: "ReplyProbe", claims: ["safe", "startsHere", "steady"],
                                     failing: [], fairness: nil, maximumStates: 4) { [machine] }

        #expect(report.claims == ["safe": .held, "startsHere": .reached, "steady": .held])
        #expect(report.outcome == .held)
        #expect(report.claimsLeftOut == ["unselected"])
        #expect(report.distinctStates == 1)
        #expect(report.transitions == 1)
        let reads = machine.bindings.withLock { $0 }
        #expect(reads == 1)
        let attempts = machine.entries.withLock { $0 }
        #expect(attempts == 1)
        #expect(machine.stateQueries.withLock { $0.sorted() } == ["goal", "invariant"])
    }
}

/// One service answer stutters. A generated temporal leaf can be lazy, so
/// put the fault at formula binding, where rediscovering kinds would read it.
private struct ReplyProbe: ServiceMachine {
    enum Property: String, CaseIterable, Sendable { case safe, startsHere, steady, unselected }
    enum Action: Hashable, Sendable { case answer }
    enum Fault: Error, Equatable { case unselected, replayed }

    let bindings = Locked(0)
    let entries = Locked(0)
    let stateQueries = Locked([String]())
    var failOnAnswer = false
    var snapshot = 0
    var _swiftTLATurns = _TurnMemory()

    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] {
        Dictionary(uniqueKeysWithValues: Property.allCases.map { ($0, $0.rawValue) })
    }
    static var propertyDisplayNames: [Property: String] { [.steady: "Repeated reply"] }
    static var claimSwiftNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [.safe] }
    static var reachabilityProperties: [Property] { [.startsHere] }
    static var refinementProperties: [Property] { [] }

    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        if checking.contains(.unselected) { throw Fault.unselected }
        guard checking.contains(.steady) else { return [:] }
        bindings.withLock { $0 += 1 }
        return [.steady: .always { _, _ in true }]
    }

    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard try visit(.attempt(.answer)) else { return }
        try _forEachAuthoredSuccessor(of: self, resuming: cursor, { next, choices, _ in
            entries.withLock { $0 += 1 }
            if failOnAnswer {
                let value = try _oneOf(0...1, choices: choices)
                try _when(value == 1, "first answer refused")
                next.snapshot = value
            }
        }, { next, choices in
            _ = try visit(.step(.init(action: .answer, successor: next, inside: 1, choices: choices)))
        })
    }

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { true }
    func fairnessConditions() throws -> [MachineFairnessCondition<Int, Action>] { [] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        stateQueries.withLock { $0.append("invariant") }
        return snapshot == 0 ? [] : [.safe]
    }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        stateQueries.withLock { $0.append("goal") }
        return checking.contains(.startsHere) ? [.startsHere] : []
    }
    func actionCandidates() throws -> [Action] { [.answer] }
    func successors() throws -> [(action: Action, machine: Self)] { throw Fault.replayed }
    func formalProjection(of snapshot: Int) throws -> TLAStateProjection { throw ExplorationError.configurationMismatch }
    func formalCall(for action: Action) throws -> FormalActionCall { throw ExplorationError.configurationMismatch }

    typealias Output = Never
    var _liveState: Int { snapshot }
    static func _isInput(_ action: Action) -> Bool { false }
    func _acceptsArguments(_ action: Action) throws -> Bool { false }
    func isEnabled(_ action: Action) throws -> Bool { true }
    func enabledActions() throws -> [Action] { [] }
    mutating func _liveRunOnModel(_ action: Action?, cursor: _AuthoredCursor, services: ServiceCalls?, admitted: Bool, everyStep: Bool,
                                  schedule: inout _TurnOrder,
                                  deliver: ([Output], Self) throws -> Void) throws {
        throw Fault.replayed
    }
    static func _liveOutput(_ request: TransitionEffectObservation) throws -> Never { throw Fault.replayed }
}
