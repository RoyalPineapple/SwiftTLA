@testable import SwiftTLA
import SwiftTLATesting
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
            let (accepted, value, error) = try ChoiceScript.$current.withValue(script) {
                try _serviceAttempt(replies(), failures(), site: "submit", services: nil) {
                    _ async throws(Failure) -> Int in fatalError("A check cannot run the gateway")
                }
            }
            #expect(accepted == (branch == 0))
            #expect(value == 17 && error == .declined)
            #expect(values == branch + 1)
            #expect(errors == branch + 1)
        }

        let script = ChoiceScript()
        script.start([1, 0])
        let (finished, error) = try ChoiceScript.$current.withValue(script) {
            try _serviceAttemptReturn(failures(), site: "cancel", services: nil) {
                _ async throws(Failure) in fatalError("A check cannot run the gateway")
            }
        }
        #expect(!finished && error == .declined)
        #expect(errors == 3)
    }

    @Test("The first runnable turn consumes one slot, a refused turn consumes none")
    func selectedOnly() throws {
        var execution = LiveExecution(stepLimit: 1)
        var order: [Int] = []
        var visits: [Int] = []
        let first = try execution.next(count: 3, order: &order) { position, allowed -> Int? in
            #expect(allowed)
            visits.append(position)
            return position == 2 ? 17 : nil
        }
        #expect(first?.number == 2 && first?.taken == 17)
        #expect(visits == [1, 2])
        #expect(order == [1, 3, 2])
        #expect(execution.committed == 1)
        #expect(throws: MachineRunError.stillRunning(steps: 1)) {
            _ = try execution.next(count: 3, order: &order) { position, allowed -> Int? in
                #expect(!allowed)
                visits.append(position)
                return 23
            }
        }
        #expect(visits == [1, 2, 3])
        #expect(order == [1, 3, 2] && execution.committed == 1)
    }

    @Test("Scheduling never probes a held service site to count bindings")
    func heldTurnIsNotEvaluated() throws {
        let machine = ReplyProbe()
        var run = MachineRun<ReplyProbe>(holding: [1])
        let waiting = try run.take(machine)
        #expect(waiting == nil)
        #expect(run.taken == 0)
        var ready = MachineRun<ReplyProbe>()
        #expect(throws: ReplyProbe.Fault.replayed) { try ready.take(machine) }
        #expect(ready.taken == 0)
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

    @Test("A silent reply preserves a genuine hold and leaves unselected formulas unread")
    func reportsOnlySelectedTemporalClaims() throws {
        let machine = ReplyProbe()
        let report = try checkReport(named: "ReplyProbe", claims: ["safe", "startsHere", "steady"],
                                     failing: [], fairness: nil, maximumStates: 4) { [machine] }

        #expect(report.claims == ["safe": .held, "startsHere": .reached, "steady": .held])
        #expect(report.outcome == .held)
        #expect(report.claimsLeftOut == ["unselected"])
        #expect(report.claimsNotJudged == nil)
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
    let snapshot = 0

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

    func visitOutcomes(for selected: Action?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard try visit(.attempt(.answer)) else { return }
        entries.withLock { $0 += 1 }
        _ = try visit(.step(.init(action: .answer, successor: self, inside: 1)))
    }

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint() throws -> Bool { true }
    func fairnessConditions() throws -> [MachineFairnessCondition<Int, Action>] { [] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        stateQueries.withLock { $0.append("invariant") }
        return []
    }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] {
        stateQueries.withLock { $0.append("goal") }
        return checking.contains(.startsHere) ? [.startsHere] : []
    }
    func actionCandidates() throws -> [Action] { [.answer] }
    func successors() throws -> [(action: Action, machine: Self)] { throw Fault.replayed }
    func formalProjection(of snapshot: Int) throws -> TLAStateProjection { throw ExplorationError.configurationMismatch }
    func formalCall(for action: Action) throws -> FormalActionCall { throw ExplorationError.configurationMismatch }

    typealias Output = Never
    var _liveState: Int { snapshot }
    static var _liveInsideStepCount: Int { 1 }
    static func _isInput(_ action: Action) -> Bool { false }
    func _acceptsArguments(_ action: Action) throws -> Bool { false }
    func isEnabled(_ action: Action) throws -> Bool { true }
    func enabledActions() throws -> [Action] { [] }
    func _liveInputOutcomes(_ action: Action, services _: ServiceCalls?) throws -> [(machine: Self, requests: [TransitionEffectObservation])] { [] }
    func _liveInsideOutcomes(_ number: Int, services _: ServiceCalls?) throws -> [(machine: Self, requests: [TransitionEffectObservation])] {
        throw Fault.replayed
    }
    mutating func _liveRunOnModel(_ action: Action?, services: ServiceCalls?, admitted: Bool, everyStep: Bool, guarded: Bool,
                                  committed: inout Int, schedule: inout _TurnOrder,
                                  deliver: ([Output], Self) throws -> Void) throws {
        throw Fault.replayed
    }
    static func _liveOutput(_ request: TransitionEffectObservation) throws -> Never { throw Fault.replayed }
}
