import Testing
@testable import SwiftTLA

struct ChoiceIdentityTests {
    @Test("The retained writer binds the first allowed parallel success to its actual choice")
    func retainAndConfirm() throws {
        let start = ParallelArms()
        let run = try CheckerRun.validate(initialMachines: [start], maximumStates: 2,
            checking: .init(properties: [], checkDeadlock: true), stopOnViolation: false,
            stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
        #expect(run.summary.states == 2)
        #expect(run.summary.edges == 2)
        #expect(run.summary.deadlockFound)
        // Arms 0 and 1 refuse. Arm 2 is excluded. Both 3 and 4 reach 1.
        // Confirming the deadlock must execute arm 3 alone after the complete row.
        #expect(start.attempts.withLock { $0 } == [0, 1, 2, 3, 4, 3])
    }

    @Test("The same application state with different output requests still names two slots")
    func outputIdentity() throws {
        let start = try EnumEffectDelivery.Machine.makeMachine()
        var context = CheckingContext(registers: try start.initialCheckingRegisters())
        var outcomes: [EnumEffectDelivery.Machine] = []
        var receipts: [ChoiceReceipt] = []
        _ = try start.visitSuccessors(for: .split, checking: &context) { next in
            outcomes.append(next)
            let n = outcomes.count
            receipts.append(.init(slot: n, visit: n, ordinal: n, script: try #require(recordedChoice())))
            return true
        }
        try #require(outcomes.count == 2)
        #expect(outcomes[0].state == outcomes[1].state)
        let effects = try outcomes.map { try $0.describeEffects(arrivingAt: $0.snapshot) }
        #expect(effects.map(\.count) == [1, 1])
        #expect(effects[0] != effects[1])

        for i in [0, 1] {
            let other = 1 - i
            let n = i + 1
            func confirm(_ receipt: ChoiceReceipt, target: Int) throws -> Bool {
                var cursor = try ConcreteReplay(start)
                return try cursor.confirm(from: start.snapshot, action: .split, target: outcomes[target].snapshot,
                                          ordinal: n, choice: receipt, at: (n, n))
            }
            #expect(try confirm(receipts[i], target: i))
            #expect(try !confirm(receipts[i], target: other))
            // Even swapping the receipt AND its corresponding effect-bearing
            // destination would pass the endpoint and domain checks alone.
            #expect(try !confirm(receipts[other], target: other))
        }
    }

    @Test("Refusals consume picks, a dropped arrival consumes a visit, and neither occupies a slot")
    func boundAttempt() throws {
        let start = ParallelArms()
        var context = CheckingContext(registers: ())
        var scripts: [RecordedChoice] = []
        _ = try start.visitSuccessors(for: .advance, checking: &context) { _ in
            scripts.append(try #require(recordedChoice()))
            return true
        }
        try #require(scripts.map(\.taken) == [[2], [3], [4]])
        #expect(start.attempts.withLock { $0 } == [0, 1, 2, 3, 4])
        // Earlier actions supplied visits 1–3. Of these successes visit 4
        // was excluded by a constraint. The remaining two both end at 1.
        let first = ChoiceReceipt(slot: 7, visit: 5, ordinal: 2, script: scripts[1])
        let second = ChoiceReceipt(slot: 8, visit: 6, ordinal: 3, script: scripts[2])
        func attempts(_ choice: ChoiceReceipt, slot: Int, visit: Int, ordinal: Int, expected: Bool) throws -> [Int] {
            start.attempts.withLock { $0.removeAll() }
            var replay = try ConcreteReplay(start)
            let accepted = try replay.confirm(from: 0, action: .advance, target: 1,
                                              ordinal: ordinal, choice: choice, at: (slot, visit))
            #expect(accepted == expected)
            return start.attempts.withLock { $0 }
        }
        #expect(try attempts(first, slot: 7, visit: 5, ordinal: 2, expected: true) == [3])
        #expect(try attempts(second, slot: 8, visit: 6, ordinal: 3, expected: true) == [4])
        #expect(try attempts(second, slot: 7, visit: 5, ordinal: 2, expected: false).isEmpty)
        #expect(try attempts(first, slot: 8, visit: 5, ordinal: 2, expected: false).isEmpty)
        #expect(try attempts(first, slot: 7, visit: 6, ordinal: 2, expected: false).isEmpty)
        #expect(try attempts(first, slot: 7, visit: 5, ordinal: 1, expected: false).isEmpty)
    }
}

/// Observe attempts inside the ordinary authored choice visitor, before refusal
/// and before equal successors can coalesce. No other boundary should be used.
private struct ParallelArms: StateMachine {
    typealias Action = ExplorationDriverProbe.Action
    typealias Property = ExplorationDriverProbe.Property
    typealias Failure = ExplorationDriverProbe.Failure
    let snapshot: Int
    let attempts: Locked<[Int]>

    init(snapshot: Int = 0, attempts: Locked<[Int]> = Locked([])) {
        self.snapshot = snapshot
        self.attempts = attempts
    }

    private struct Stop: Error {}
    func visitSuccessors(for action: Action, checking context: inout CheckingContext<Void>,
                         _ visit: (Self) throws -> Bool) throws -> Bool {
        guard action == .advance else { throw Failure.unexpectedBoundary }
        do {
            try _forEachAuthoredSuccessor(of: 0, { value in
                let choice = try _oneOf(0...4)
                attempts.withLock { $0.append(choice) }
                if choice < 2 { throw Refusal(reason: "closed") }
                value = choice == 2 ? 2 : 1
            }, { value in
                if try !visit(Self(snapshot: value, attempts: attempts)) { throw Stop() }
            })
        } catch is Stop {}
        return true
    }

    static var formalPropertyNames: [Property: String] { [:] }
    static var propertyDisplayNames: [Property: String] { [:] }
    static var checksDeadlock: Bool { true }
    static var invariantProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }
    func initialCheckingRegisters() throws {}
    func fairnessConditions() throws -> [MachineFairnessCondition<Int, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func hasSameConfiguration(as other: Self) -> Bool { attempts === other.attempts }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint() throws -> Bool { snapshot != 2 }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] {
        []
    }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }
    func actionCandidates() throws -> [Action] { snapshot == 0 ? [.advance] : [] }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedBoundary }
    func visitSuccessors(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool) throws -> Bool {
        guard snapshot == 0 else { return true }
        return try visitSuccessors(for: .advance, checking: &context) { try visit(.advance, $0) }
    }
    func formalProjection(of snapshot: Int) throws -> TLAStateProjection { throw Failure.unexpectedBoundary }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Failure.unexpectedBoundary }
}
