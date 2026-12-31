import Testing
@testable import SwiftTLA

/// Sampling picks advance in either order. Fairness uses declaration order,
/// and the first moving action is enough to satisfy the shared scope.
private struct SampledOrder: StateMachine {
    typealias Action = ExplorationDriverProbe.Action
    enum Property: Hashable, CaseIterable, Sendable { case allowed, reachedTerminal, level, finite }
    typealias Snapshot = Int
    enum Fault: Error, Equatable { case unexpected, rejected }

    enum Schedule: Equatable { case single, cycle, duplicateSlots, terminal }
    var schedule: Schedule = .single
    var snapshot = 0
    let actions: [Action]
    let visits = Locked<[Action]>([])
    let formulas = Locked<Int>(0)
    let levels = Locked<[Int]>([])
    static var readsCheckingLevel: Bool { true }
    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] {
        [.allowed: "EventuallyVisited", .reachedTerminal: "ZLast", .level: "Level", .finite: "Finite"]
    }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [.level] }
    static var refinementProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }

    func hasSameConfiguration(as other: Self) -> Bool { actions == other.actions && schedule == other.schedule }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { true }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] {
        if checking.contains(.level) { levels.withLock { $0.append(level) } }
        return []
    }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] {
        [("either", false, { _ in true }, nil)]
    }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        formulas.withLock { $0 += 1 }
        if checking == [.finite] { return [.finite: .all([.always { _, after in after <= 1 }])] }
        let target = schedule == .single || schedule == .duplicateSlots ? 1 : 2
        var claims: [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] =
            [.allowed: .eventually { _, after in after == target }]
        if checking.contains(.reachedTerminal) {
            claims[.reachedTerminal] = .eventually { _, _ in throw Fault.unexpected }
        }
        return claims
    }
    func actionCandidates() throws -> [Action] {
        if schedule == .terminal && snapshot == 1 { return [.advance, .finish] }
        return snapshot == 0 || schedule == .cycle ? actions : []
    }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        let requested = try selected.map { [$0] } ?? actionCandidates()
        for action in requested {
            guard try visit(.attempt(action)) else { return }
            let event = visits.withLock { log in
                log.append(action)
                return log.count
            }
            if schedule == .terminal && snapshot == 1 {
                // A silent success, then a move, then a fault if this slot is still needed.
                if action == .advance {
                    guard try visit(.step(.init(action: action, successor: self, visible: false))) else { return }
                    visits.withLock { $0.append(action) }
                }
                var next = self
                next.snapshot = action == .advance ? 2 : 3
                guard try visit(.step(.init(action: action, successor: next))) else { return }
                if action == .advance {
                    visits.withLock { $0.append(action) }
                    throw Fault.rejected
                }
                continue
            }
            guard action == .advance else { throw Fault.rejected }
            if schedule == .duplicateSlots && event == 1 { continue }
            var next = self
            next.snapshot = schedule == .cycle ? 1 - snapshot : 1
            if try !visit(.step(.init(action: action, successor: next))) { return }
        }
    }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw Fault.unexpected }
    func formalCall(for action: Action) throws -> FormalActionCall { throw Fault.unexpected }
}

struct SampledVisitTests {
    @Test func fairnessUsesTheSampledMoveOnce() throws {
        let start = SampledOrder(actions: [.advance, .reject])
        var first = FirstCandidateGenerator()
        let result = try MachineSimulator.run(initialMachines: [start], maximumDepth: 1,
            checking: .init(properties: [.allowed], checkDeadlock: false), using: &first)
        guard case .inconclusive(let trace, _) = result else {
            Issue.record("A sample cannot establish progress")
            return
        }
        #expect(trace.map { $0.state } == [0, 1])
        #expect(start.visits.withLock { $0 } == [.advance])
    }

    @Test func fairnessStillObservesAnEarlierFault() throws {
        let start = SampledOrder(actions: [.reject, .advance])
        var last = LastCandidateGenerator()
        #expect(throws: SampledOrder.Fault.rejected) {
            _ = try MachineSimulator.run(initialMachines: [start], maximumDepth: 1,
                checking: .init(properties: [.allowed], checkDeadlock: false), using: &last)
        }
        #expect(start.visits.withLock { $0 } == [.advance, .reject])
    }

    @Test("Only an unsatisfied promise can demand a missing action", arguments: [false, true])
    func demandMissingSlot(required: Bool) throws {
        let start = SampledOrder(actions: [.advance, .reject])
        let matched = Locked<[Int]>([])
        let promises: [MachineFairnessCondition<Int, SampledOrder.Action>] = [
            ("enabled", false, { action in
                matched.withLock { $0.append(action == .advance ? 1 : 2) }
                return true
            }, nil),
            ("pending", true, { action in
                matched.withLock { $0.append(action == .advance ? 3 : 4) }
                return required && action == .reject
            }, nil)
        ]
        var first = FirstCandidateGenerator()
        do {
            let result = try Sampling.run(initialMachines: [start], maximumDepth: 1,
                checking: .init(properties: [.allowed], checkDeadlock: false), behavior: .specification,
                fairness: promises, using: &first)
            guard case .inconclusive(let trace, .maximumDepth) = result else {
                Issue.record("Expected an incomplete finite sample")
                return
            }
            #expect(!required)
            #expect(trace.map(\.state) == [0, 1])
        } catch SampledOrder.Fault.rejected {
            #expect(required)
        }
        #expect(start.visits.withLock { $0 } == (required ? [.advance, .reject] : [.advance]))
        #expect(matched.withLock { $0 } == [1, 3, 4])
    }

    @Test("A sampled safety conjunction does not probe the next move for fairness")
    func finitePrefixNeedsNoFairSuffix() throws {
        let start = SampledOrder(schedule: .terminal, actions: [.advance])
        let promises: [MachineFairnessCondition<Int, SampledOrder.Action>] = [
            ("finish", true, { _ in true }, { _, target in target == 3 })
        ]
        var generator = FirstCandidateGenerator()
        let result = try Sampling.run(initialMachines: [start], maximumDepth: 1,
            checking: .init(properties: [.finite], checkDeadlock: false), behavior: .specification,
            fairness: promises, using: &generator)
        guard case .inconclusive(let trace, .maximumDepth) = result else {
            Issue.record("A finite sample cannot prove all future arrivals")
            return
        }
        #expect(trace.map(\.state) == [0, 1])
        #expect(start.visits.withLock { $0 } == [.advance])
    }

    @Test("Terminal fairness demands additional occurrences only for matching scopes", arguments: [false, true])
    func terminalWitness(shared: Bool) throws {
        let start = SampledOrder(schedule: .terminal, actions: [.advance])
        let promises: [MachineFairnessCondition<Int, SampledOrder.Action>] = [
            ("advance", false, { $0 == .advance }, nil),
            ("finish", true, { $0 == .finish || shared }, { _, target in target == 3 })
        ]
        var generator = FirstCandidateGenerator()
        do {
            let result = try Sampling.run(initialMachines: [start], maximumDepth: 1,
                checking: .init(properties: [.allowed], checkDeadlock: false), behavior: .specification,
                fairness: promises, using: &generator)
            guard case .inconclusive(let trace, .maximumDepth) = result else {
                Issue.record("Fairness-only moves must stay outside the sample")
                return
            }
            #expect(!shared)
            #expect(trace.map(\.state) == [0, 1])
        } catch SampledOrder.Fault.rejected {
            #expect(shared)
        }
        let last: SampledOrder.Action = shared ? .advance : .finish
        #expect(start.visits.withLock { $0 } == [.advance, .advance, .advance, last])
    }

    @Test("The first silent occurrence can answer an explicit fairness projection")
    func silentTerminalWitness() throws {
        let start = SampledOrder(schedule: .terminal, actions: [.advance])
        let promises: [MachineFairnessCondition<Int, SampledOrder.Action>] = [
            ("advance", false, { $0 == .advance }, { _, target in target == 1 })
        ]
        var generator = FirstCandidateGenerator()
        let result = try Sampling.run(initialMachines: [start], maximumDepth: 1,
            checking: .init(properties: [.allowed], checkDeadlock: false), behavior: .specification,
            fairness: promises, using: &generator)
        guard case .inconclusive(let trace, .maximumDepth) = result else {
            Issue.record("The enabled promise rules out a stutter-only counterexample")
            return
        }
        #expect(trace.map(\.state) == [0, 1])
        #expect(start.visits.withLock { $0 } == [.advance, .advance])
    }

    @Test("Conflicting terminal enabledness for a revisited state cannot certify a fair loop")
    func inconsistentTerminalWitness() throws {
        let start = SampledOrder(schedule: .cycle, actions: [.advance])
        let observations = Locked<[Int]>([])
        // The second scope deliberately contradicts its own first answer at 0.
        let promises: [MachineFairnessCondition<Int, SampledOrder.Action>] = [
            ("consistent", false, { _ in true }, nil),
            ("inconsistent", true, { _ in true }, { before, _ in
                observations.withLock { sources in
                    sources.append(before)
                    return sources.count < 3
                }
            })
        ]
        var generator = FirstCandidateGenerator()
        let result = try Sampling.run(initialMachines: [start], maximumDepth: 2,
            checking: .init(properties: [.allowed], checkDeadlock: false), behavior: .specification,
            fairness: promises, using: &generator)
        guard case .inconclusive(let trace, .maximumDepth) = result else {
            Issue.record("The two visits to 0 disagree about the second promise")
            return
        }
        #expect(trace.map(\.state) == [0, 1, 0])
        #expect(observations.withLock { $0 } == [0, 1, 0])
        #expect(start.visits.withLock { $0 } == [.advance, .advance, .advance])
    }

    @Test("Equal labels still name distinct bindings; a refused slot is not evaluated again")
    func equalBindingsRemainSeparate() throws {
        let start = SampledOrder(schedule: .duplicateSlots, actions: [.advance, .advance])
        var first = FirstCandidateGenerator()
        let result = try MachineSimulator.run(initialMachines: [start], maximumDepth: 1,
            checking: .init(properties: [.allowed], checkDeadlock: false), using: &first)
        guard case .inconclusive(let trace, .maximumDepth) = result else {
            Issue.record("A finite observation cannot establish an eventuality")
            return
        }
        #expect(trace.map(\.state) == [0, 1])
        #expect(start.visits.withLock { $0 } == [.advance, .advance])
        #expect(start.formulas.withLock { $0 } == 1)
    }

    @Test("A sampled fair return preserves every physical occurrence and answers once")
    func repeatedSlotsAndEarlyStop() throws {
        let start = SampledOrder(schedule: .cycle, actions: [.advance])
        var first = FirstCandidateGenerator()
        var reports = 0
        var completed = 0
        let result = try Sampling.run(initialMachines: [start], maximumDepth: 4, traceCount: 3,
            checking: .init(properties: [.allowed, .reachedTerminal, .level], checkDeadlock: false),
            behavior: .specification, fairness: nil,
            onTrace: { _ in reports += 1 }, onCompletion: { count, _ in completed = count }, using: &first)
        guard case .temporalCounterexample(let claim, let lasso, let trace) = result else {
            Issue.record("Expected a concrete fair return through both sampled rows")
            return
        }
        #expect(claim == .allowed)
        #expect(trace.map(\.state) == [0, 1, 0, 1, 0])
        #expect(trace.map(\.slot) == [nil, 1, 1, 1, 1])
        #expect(trace.map(\.ordinal) == [1, 1, 1, 1, 1])
        #expect(start.levels.withLock { $0 } == [1, 2, 3, 4, 5])
        #expect(lasso.cycle.first == lasso.cycle.last)
        #expect(lasso.cycleActions == [.advance, .advance])
        #expect(start.visits.withLock { $0 } == Array(repeating: .advance, count: 5))
        #expect(start.formulas.withLock { $0 } == 1)
        #expect(reports == 1 && completed == 1)
    }

    @Test("The first fault suppresses later trace and completion callbacks")
    func throwingScopeDoesNotComplete() throws {
        let start = SampledOrder(actions: [.reject, .advance])
        var last = LastCandidateGenerator()
        var reports = 0
        var completed = 0
        #expect(throws: SampledOrder.Fault.rejected) {
            _ = try Sampling.run(initialMachines: [start], maximumDepth: 1, traceCount: 2,
                checking: .init(properties: [.allowed], checkDeadlock: false), behavior: .specification, fairness: nil,
                onTrace: { _ in reports += 1 }, onCompletion: { _, _ in completed += 1 }, using: &last)
        }
        #expect(reports == 0 && completed == 0)
        #expect(start.visits.withLock { $0 } == [.advance, .reject])
    }
}
