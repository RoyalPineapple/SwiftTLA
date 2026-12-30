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

    @Test("A sampled occurrence keeps the raw ordinal, script and ordered outputs at a shared endpoint")
    func sampledBindings() throws {
        let start = ParallelArms(emit: true)
        var first = FirstCandidateGenerator()
        var last = LastCandidateGenerator()
        let checking = ModelChecks<ParallelArms.Property>(properties: [], checkDeadlock: true)
        let short = try MachineSimulator.run(initialMachines: [start], maximumDepth: 1, checking: checking, using: &first)
        let stopped = try MachineSimulator.run(initialMachines: [start], maximumDepth: 2, checking: checking, using: &last)
        guard case .inconclusive(let prefix, .maximumDepth) = short,
              case .counterexample(let witness) = stopped else {
            Issue.record("Only the second walk reaches the check for deadlock")
            return
        }
        let trace = try #require(witness.sampledTrace)
        try #require(prefix.count == 2 && trace.count == 2)
        #expect(witness.violations == [.deadlock])
        #expect(witness.trace.map(\.state) == [0, 1])
        #expect(prefix[1].state == trace[1].state)
        #expect(witness.turnReceipts[1] == trace[1].receipt)
        // 0 and 1 refused, 2 was excluded. The draw is over 3 and 4.
        for (index, step) in [prefix[1], trace[1]].enumerated() {
            #expect(step.action == .advance && step.slot == 1 && step.ordinal == index + 2)
            let script = try #require(step.receipt?.choice)
            #expect(script.taken == [index + 3] && script.sizes == [5])
            #expect(script.values == [.int(index + 3)])
            #expect(try step.outputs.map { try $0.value(as: Int.self) } == [index, 1 - index])
        }
        #expect(start.attempts.withLock { $0 } == [0, 1, 2, 3, 4, 0, 1, 2, 3, 4])

        for arrival in [trace[1], prefix[1]] {
            let script = try #require(arrival.receipt?.choice)
            try start.replayOccurrence(.advance, choice: script) { step in
                #expect(step.successor.snapshot == trace[1].state)
                #expect(step.recordedReceipt() == arrival.receipt)
                #expect((step.recordedReceipt() == trace[1].receipt) == (arrival.ordinal == 3))
                return true
            }
        }
        #expect(start.attempts.withLock { Array($0.dropFirst(10)) } == [4, 3])
    }

    @Test("The same application state with different output requests still names two slots")
    func outputIdentity() throws {
        let start = try EnumEffectDelivery(configuredWith: .init())
        var outcomes: [EnumEffectDelivery] = []
        var receipts: [ChoiceReceipt] = []
        try start.visitOutcomes(for: .split, resuming: nil) { event in
            guard case .step(let step) = event else { return true }
            outcomes.append(step.successor)
            let n = outcomes.count
            receipts.append(.init(slot: n, visit: n, ordinal: n, script: try #require(step.recordedBinding().choice)))
            return true
        }
        try #require(outcomes.count == 2)
        #expect(outcomes[0].stage == outcomes[1].stage)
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
        var scripts: [RecordedChoice] = []
        try start.visitOutcomes(for: .advance, resuming: nil) { outcome in
            guard case .step(let step) = outcome else { return true }
            scripts.append(try #require(step.recordedBinding().choice))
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
    let emit: Bool

    init(snapshot: Int = 0, attempts: Locked<[Int]> = Locked([]), emit: Bool = false) {
        self.snapshot = snapshot
        self.attempts = attempts
        self.emit = emit
    }

    private struct Stop: Error {}
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard snapshot == 0 else { return }
        let action = selected ?? .advance
        guard try visit(.attempt(action)) else { return }
        guard action == .advance else { throw Failure.unexpectedBoundary }
        do {
            try _forEachAuthoredSuccessor(of: 0, resuming: cursor, { value, choices, _ in
                let choice = try _oneOf(0...4, choices: choices)
                attempts.withLock { $0.append(choice) }
                if choice < 2 { throw Refusal(reason: "closed") }
                value = choice
            }, { choice, choices in
                let next = Self(snapshot: choice == 2 ? 2 : 1, attempts: attempts, emit: emit)
                let order = choice == 4 ? [1, 0] : [0, 1]
                let outputs = emit ? order.map { TransitionEffectObservation($0, named: "digit", fields: [.init("value", $0)]) } : []
                if try !visit(.step(.init(action: action, successor: next, outputs: outputs, choices: choices))) { throw Stop() }
            })
        } catch is Stop {}
    }

    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] { [:] }
    static var propertyDisplayNames: [Property: String] { [:] }
    static var checksDeadlock: Bool { true }
    static var invariantProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }

    func fairnessConditions() throws -> [MachineFairnessCondition<Int, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] { [:] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func hasSameConfiguration(as other: Self) -> Bool { attempts === other.attempts && emit == other.emit }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { snapshot != 2 }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        []
    }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func actionCandidates() throws -> [Action] { snapshot == 0 ? [.advance] : [] }
    func successors() throws -> [(action: Action, machine: Self)] { throw Failure.unexpectedBoundary }
    func formalProjection(of snapshot: Int) throws -> TLAStateProjection { throw Failure.unexpectedBoundary }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Failure.unexpectedBoundary }
}
