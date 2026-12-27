import Testing
@testable import SwiftTLA

/// Sampling picks advance in either order. Fairness uses declaration order,
/// and the first moving action is enough to satisfy the shared scope.
private struct SampledOrder: StateMachine {
    typealias Action = ExplorationDriverProbe.Action
    typealias Property = ExplorationDriverProbe.Property
    typealias Snapshot = Int
    enum Fault: Error, Equatable { case unexpected, rejected }

    enum Schedule: Equatable { case single, cycle, contextSwitch, duplicateSlots }
    var schedule: Schedule = .single
    var snapshot = 0
    let actions: [Action]
    let visits = Locked<[Action]>([])
    let levels = Locked<[Int]>([])
    let formulas = Locked<Int>(0)
    static var formalPropertyNames: [Property: String] {
        [.allowed: "EventuallyVisited", .reachedTerminal: "ZLast"]
    }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }
    func initialCheckingRegisters() throws {}
    func hasSameConfiguration(as other: Self) -> Bool { actions == other.actions && schedule == other.schedule }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint() throws -> Bool { true }
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] {
        [("either", false, { _ in true }, nil)]
    }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        formulas.withLock { $0 += 1 }
        let target = schedule == .single || schedule == .duplicateSlots ? 1 : 2
        var claims: [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] =
            [.allowed: .eventually { _, after in after == target }]
        if checking.contains(.reachedTerminal) {
            claims[.reachedTerminal] = .eventually { _, _ in throw Fault.unexpected }
        }
        return claims
    }
    func actionCandidates() throws -> [Action] { snapshot == 0 || schedule == .cycle ? actions : [] }
    func visitSuccessors(for action: Action, checking context: inout CheckingContext<Void>,
                         _ visit: (Self) throws -> Bool) throws -> Bool {
        let event = visits.withLock { log in
            log.append(action)
            return log.count
        }
        let level = context.level
        levels.withLock { $0.append(level) }
        guard action == .advance else { throw Fault.rejected }
        var next = self
        switch schedule {
        case .duplicateSlots where event == 1: return false
        case .cycle: next.snapshot = 1 - snapshot
        case .contextSwitch: next.snapshot = context.level > 1 ? 1 : 0
        default: next.snapshot = 1
        }
        _ = try visit(next)
        return true
    }
    func successors() throws -> [(action: Action, machine: Self)] { throw Fault.unexpected }
    func visitSuccessors(checking context: inout CheckingContext<Void>,
        _ visit: (Action, Self) throws -> Bool) throws -> Bool { throw Fault.unexpected }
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

    @Test("Equal snapshots visited at different levels can disagree on enabledness")
    func repeatedContextStaysInconclusive() throws {
        let start = SampledOrder(schedule: .contextSwitch, actions: [.advance])
        var first = FirstCandidateGenerator()
        let result = try MachineSimulator.run(initialMachines: [start], maximumDepth: 1,
            checking: .init(properties: [.allowed], checkDeadlock: false), using: &first)
        guard case .inconclusive(let trace, .maximumDepth) = result else {
            Issue.record("The enabled terminal contradicts the earlier refusal of progress")
            return
        }
        #expect(trace.map(\.state) == [0, 0])
        #expect(start.levels.withLock { $0 } == [1, 2])
    }

    @Test("A sampled fair return preserves every physical occurrence and answers once")
    func repeatedSlotsAndEarlyStop() throws {
        let start = SampledOrder(schedule: .cycle, actions: [.advance])
        var first = FirstCandidateGenerator()
        var reports = 0
        var completed = 0
        let result = try Sampling.run(initialMachines: [start], maximumDepth: 4, traceCount: 3,
            checking: .init(properties: [.allowed, .reachedTerminal], checkDeadlock: false),
            behavior: .specification, fairness: nil,
            onTrace: { _ in reports += 1 }, onCompletion: { count, _ in completed = count }, using: &first)
        guard case .temporalCounterexample(let claim, let lasso, let trace) = result else {
            Issue.record("Expected a concrete fair return through both sampled rows")
            return
        }
        #expect(claim == .allowed)
        #expect(trace.map(\.state) == [0, 1, 0, 1, 0])
        #expect(lasso.cycle.first == lasso.cycle.last)
        #expect(lasso.cycleActions == [.advance, .advance])
        #expect(start.levels.withLock { $0 } == [1, 2, 3, 4, 5])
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
