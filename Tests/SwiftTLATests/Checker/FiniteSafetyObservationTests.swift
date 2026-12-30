@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

private struct SafetyOccurrence: StateMachine {
    typealias Snapshot = Int
    enum Action: Hashable, Sendable { case stay }
    enum Property: String, CaseIterable, Sendable { case finite, rawGoal, missing }
    let snapshot: Int
    let claim: TemporalCondition<@Sendable (Int, Int) throws -> Bool>

    enum Tail { case excluded, admitted, overBudget, fault }
    var tail: Tail = .excluded

    enum Arrival: CaseIterable, Sendable { case back, redirect, outside, budget }
    enum Observation: Equatable, Sendable { case offer(Int), pair(Int, Int), fault }
    var arrival: Arrival?
    var observations: Locked<[Observation]>?
    var idReads: Locked<Int>?

    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] {
        Dictionary(uniqueKeysWithValues: Property.allCases.map { ($0, $0.rawValue) })
    }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [.rawGoal] }
    static var refinementProperties: [Property] { [] }

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { tail != .excluded || snapshot < 2 }

    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        checking.contains(.finite) ? [.finite: claim] : [:]
    }
    func temporalPropertyIds(checking: Set<Property>) throws -> [Property: [String]] {
        guard checking.contains(.finite), let idReads else { return [:] }
        try idReads.withLock { reads in
            reads += 1
            if reads > 1 { throw ProbeFault.repeated }
        }
        return [.finite: ["zeta", "alpha"]]
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] {
        checking.contains(.rawGoal) && snapshot == 2 ? [.rawGoal] : []
    }
    func actionCandidates() throws -> [Action] { [.stay] }
    func successors() throws -> [(action: Action, machine: Self)] { throw ProbeFault.replayed }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard selected == nil || selected == .stay else { return }
        guard try visit(.attempt(.stay)) else { return }
        func send(_ next: Self) throws -> Bool {
            try visit(.step(.init(action: .stay, successor: next)))
        }
        if let arrival {
            // The second move has a real predecessor. A redirect maps 2 to 1,
            // so substituting the representative makes the failing pair pass.
            let target = snapshot == 0 ? 1 : (arrival == .back ? 0 : 2)
            observations?.withLock { $0.append(.offer(target)) }
            let more = try send(.init(snapshot: target, claim: claim, tail: tail, arrival: arrival, observations: observations))
            if snapshot == 1 && more {
                observations?.withLock { $0.append(.fault) }
                throw MachineActionEvaluationFailure(action: Action.stay, reason: .divisionByZero)
            }
            return
        }
        if tail == .overBudget || tail == .fault {
            if snapshot == 0 {
                _ = try send(.init(snapshot: 1, claim: claim, tail: tail))
            } else if snapshot == 1, try send(.init(snapshot: 0, claim: claim, tail: tail)) {
                if tail == .fault { throw ProbeFault.unselected }
                _ = try send(.init(snapshot: 2, claim: claim, tail: tail))
            }
            return
        }
        // Two equal explicit arrivals, a possible boundary, a move back to the root and a
        // physical self-loop, which is not the implicit state observation.
        for value in (snapshot == 0 ? [1, 1, 2] : [0, 1]) {
            if try !send(.init(snapshot: value, claim: claim, tail: tail)) { break }
        }
    }
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw ExplorationError.configurationMismatch }
    func formalCall(for action: Action) throws -> FormalActionCall { throw ExplorationError.configurationMismatch }
}

private enum ProbeFault: Error, Equatable { case repeated, unselected, replayed }

struct FiniteSafetyObservationTests {
    private typealias Graph = ReachabilityGraph<SafetyOccurrence>
    private typealias Claim = TemporalCondition<@Sendable (Int, Int) throws -> Bool>

    private func retained(_ claim: Claim) throws -> Graph {
        try Graph(initialMachines: [.init(snapshot: 0, claim: claim)], maximumStates: 2,
                  checking: .init(properties: [.finite], checkDeadlock: false))
    }

    @Test("Missing temporal bindings stop a retained check before its first transition")
    func missingBinding() {
        let observations = Locked<[SafetyOccurrence.Observation]>([])
        let root = SafetyOccurrence(snapshot: 0, claim: .always { _, _ in true }, arrival: .back, observations: observations)
        #expect(throws: ExplorationError.unsupportedValidationProperty("missing")) {
            _ = try Graph(initialMachines: [root], maximumStates: 2,
                          checking: .init(properties: [.missing], checkDeadlock: false))
        }
        #expect(observations.withLock { $0.isEmpty })
    }

    @Test("A report names the failing outer member twice without rebinding the initial domain")
    func reportsBoundId() throws {
        let reads = Locked(0)
        let root = SafetyOccurrence(snapshot: 0, claim: .all([
            .all([]), .all([.eventually { _, _ in false }, .eventually { _, _ in true }])
        ]), tail: .admitted, idReads: reads)
        let search = try root.checkReport(properties: [.finite], checkDeadlock: false, maximumStates: 3)
        #expect(reads.withLock { $0 } == 1)
        let selection = ClaimSelection<SafetyOccurrence>(checked: [.finite], failing: [.finite], leftOut: [])
        for _ in 0..<2 {
            let report = try SwiftTLATesting.CheckReport(model: "SafetyOccurrence", search: search,
                describedBy: root, claims: selection)
            #expect(report.outcome == .violated("finite"))
            #expect(report.violatedId == "alpha")
        }
        #expect(reads.withLock { $0 } == 1)
    }

    @Test("A decisive finite prefix names its outer member at the start, on a move and beyond a constraint",
          arguments: [0, 1, 2])
    func finiteBoundId(failingState: Int) throws {
        let reads = Locked(0)
        let root = SafetyOccurrence(snapshot: 0, claim: .all([
            .all([]), .all([.always { _, after in after != failingState }])
        ]), idReads: reads)
        let search = try root.checkReport(properties: [.finite], checkDeadlock: false, maximumStates: 2)
        guard case .counterexample(let violation) = search.outcome else {
            Issue.record("Expected a decisive safety prefix")
            return
        }
        let path = failingState == 0 ? [0] : [0, failingState]
        #expect(violation.trace.map(\.state) == path)
        if failingState == 2 { #expect(violation.admission == .excludedByStateConstraint) }
        let selection = ClaimSelection<SafetyOccurrence>(checked: [.finite], failing: [.finite], leftOut: [])
        let report = try SwiftTLATesting.CheckReport(model: "SafetyOccurrence", search: search,
            describedBy: root, claims: selection)
        #expect(report.outcome == .violated("finite"))
        #expect(report.violatedId == "alpha")
        #expect(report.trace?.steps.count == path.count)
        #expect(reads.withLock { $0 } == 1)
    }

    @Test("A failing edge to the root precedes a later state limit or fault")
    func backEdge() {
        for tail in [SafetyOccurrence.Tail.overBudget, .fault] {
            #expect(throws: Never.self) {
                let start = SafetyOccurrence(snapshot: 0, claim: .always { $0 != 1 || $1 != 0 }, tail: tail)
                let result = try Graph.check(initialMachines: [start], maximumStates: 2,
                                             checking: .init(properties: [.finite], checkDeadlock: false))
                guard case .counterexample(let violation) = result else {
                    Issue.record("Lost the first conclusive transition")
                    return
                }
                #expect(violation.trace.map { $0.state } == [0, 1, 0])
                #expect(violation.trace.compactMap { $0.action } == [.stay, .stay])
            }
        }
    }

    @Test("An exhaustive traversal still observes a fault after a failing back edge")
    func faultAfterRepeat() {
        let start = SafetyOccurrence(snapshot: 0, claim: .always { $0 != 1 || $1 != 0 }, tail: .fault)
        #expect(throws: ProbeFault.unselected) {
            _ = try Graph(initialMachines: [start], maximumStates: 2,
                          checking: .init(properties: [.finite], checkDeadlock: false))
        }
    }

    @Test("The same physical row serves arrival, all-only temporal judgment and reporting")
    func parallel() throws {
        let work = Locked<[Int]>([])
        let leaf = Claim.always { before, after in
            work.withLock { $0.append(10 * before + after) }
            return true
        }
        let graph = try retained(.all([.eventually { _, after in after == 0 }, .all([leaf])]))
        #expect(graph.temporalResults[.finite]?.status == .satisfied)
        // The rejected 2 is tested raw. Number 1 supplies two distinct parallel
        // edges and a real self move. The repeated 0 has already been expanded.
        #expect(work.withLock { $0 } == [0, 11, 1, 11, 1, 22, 2, 0, 10, 11, 11])
    }

    @Test("A transition to an existing identity can fail, yet no new state is needed")
    func existing() throws {
        let visits = Locked(0)
        let graph = try retained(.always { before, after in
            guard before == 1 && after == 0 else { return true }
            return visits.withLock { $0 += 1; return false }
        })
        let prefix = try #require(graph.temporalResults[.finite]?.safetyPrefix)
        #expect(prefix.states == [0, 1, 0])
        #expect(prefix.actions.count == 2)
        #expect(!prefix.isOutsideRetainedGraph)
        #expect(visits.withLock { $0 } == 1)
    }

    @Test("Equal VIEW roots each have an arrival, including the root retained directly by identity")
    func repeatedRoots() throws {
        let reads = Locked<[Int]>([])
        let root = SafetyOccurrence(snapshot: 0, claim: .always { before, after in
            reads.withLock { $0.append(10 * before + after) }
            return true
        })
        let starts = [root, root]
        let graph = try Graph(initialMachines: starts, maximumStates: 2,
            checking: .init(properties: [.finite], checkDeadlock: false),
            behavior: .specification, fairness: []) { checking, safety, reachability, fairness, retain, observe in
            try CheckerRun.validate(initialMachines: starts, maximumStates: 2, checking: checking,
                stopOnViolation: safety, stopOnReachability: reachability, fairness: fairness,
                retaining: retain, identity: { machine, _ in machine.snapshot }, observe: observe)
        }
        #expect(graph.stateCount == 2)
        // The first two zeros are the two initial evaluations. The next zero
        // is the arrival on 1 → 0, immediately followed by that physical move.
        let actual = reads.withLock { $0 }
        #expect(actual == [0, 0, 11, 1, 11, 1, 22, 2, 0, 10, 11, 11])
        #expect(graph.temporalResults[.finite]?.status == .satisfied)
    }

    @Test("A later edge can disprove an earlier declaration after a shallower sibling already failed")
    func declarationOrder() throws {
        let graph = try retained(.all([
            .all([.always { before, after in before != 1 || after != 0 }]),
            .always { before, after in before != 0 || after != 1 }
        ]))
        let prefix = try #require(graph.temporalResults[.finite]?.safetyPrefix)
        #expect(prefix.states == [0, 1, 0])
        #expect(prefix.actions == [.stay, .stay])
        #expect(!prefix.isOutsideRetainedGraph)
    }

    @Test("Sealed finite evidence keeps its outer conjunct and needs no fair suffix", arguments: [false, true])
    func finiteWithoutFairRows(failing: Bool) throws {
        let changes = Locked<[Int]>([])
        let fairness: [MachineFairnessCondition<Int, SafetyOccurrence.Action>] = [
            ("stay", false, { _ in true }, { before, after in
                let visits = changes.withLock { values in values.append(10 * before + after); return values.count }
                if visits > 2 { throw ProbeFault.repeated }
                return before != after
            })
        ]
        let leaf = Claim.always { before, after in !failing || before != 1 || after != 0 }
        let root = SafetyOccurrence(snapshot: 0, claim: .all([
            .all([]), .all([.always { _, _ in true }, leaf])
        ]))
        let graph = try Graph(initialMachines: [root], maximumStates: 2,
            checking: .init(properties: [.finite], checkDeadlock: false), behavior: .specification, fairness: fairness)
        let result = try #require(graph.temporalResults[.finite])
        #expect(result.status == (failing ? .violated : .satisfied))
        #expect(result.conjunct == (failing ? 1 : nil))
        #expect(result.safetyPrefix?.states == (failing ? [0, 1, 0] : nil))
        #expect(changes.withLock { $0 } == [1, 10])

        // A fair leaf before the same nested conjunction really does need the
        // second parallel action. Its fault is terminal.
        changes.withLock { $0 = [] }
        let mixed = SafetyOccurrence(snapshot: 0, claim: .all([.eventually { _, _ in true }, root.claim]))
        #expect(throws: ProbeFault.repeated) {
            _ = try Graph(initialMachines: [mixed], maximumStates: 2,
                checking: .init(properties: [.finite], checkDeadlock: false), behavior: .specification, fairness: fairness)
        }
        #expect(changes.withLock { $0 } == [1, 10, 1])
    }

    @Test("An omitted move binds to its concrete arrival and has no retained slot")
    func excluded() throws {
        let observed = Locked(0)
        let graph = try retained(.always { before, after in
            guard before == 0 && after == 2 else { return true }
            return observed.withLock { $0 += 1; return false }
        })
        let prefix = try #require(graph.temporalResults[.finite]?.safetyPrefix)
        #expect(prefix.states == [0, 2])
        #expect(prefix.actions == [.stay])
        #expect(prefix.isOutsideRetainedGraph)
        #expect(observed.withLock { $0 } == 1)
    }

    @Test("A retained tie wins over the excluded boundary without starting the unneeded fair suffix")
    func equalBoundary() throws {
        let graph = try retained(.all([
            .always { before, after in before == after },
            .eventually { _, _ in throw ProbeFault.unselected }
        ]))
        let report = try #require(graph.temporalResults[.finite])
        let prefix = try #require(report.safetyPrefix)
        #expect(prefix.states == [0, 1])
        #expect(prefix.actions == [.stay])
        #expect(!prefix.isOutsideRetainedGraph)
        #expect(report.conjunct == 0)
    }

    @Test("A conditional stays in its selected behavior, even beside an unconditional finite leaf")
    func conditional() throws {
        let selected = Locked<[Int]>([])
        let claim = Claim.conditional({ _, _ in true }, then: .always { _, after in
            selected.withLock { $0.append(after) }
            return true
        }, else: .always { _, _ in throw ProbeFault.unselected })
        let graph = try retained(.all([.always { _, _ in true }, claim]))
        #expect(graph.temporalResults[.finite]?.status == .satisfied)
        let reads = selected.withLock { $0 }
        #expect(!reads.isEmpty)
        #expect(!reads.contains(2))
    }

    @Test("A throwing safety probe stops at the original ordinal, before the next sibling")
    func rawFault() throws {
        let reads = Locked<[Int]>([])
        #expect(throws: ProbeFault.repeated) {
            _ = try retained(.always { before, after in
                let visits = reads.withLock { values in values.append(10 * before + after); return values.count }
                if visits == 5 { throw ProbeFault.repeated }
                return true
            })
        }
        #expect(reads.withLock { $0 } == [0, 11, 1, 11, 1])
    }

    @Test("A nested finite conjunction stops at admission without consulting another sibling")
    func nestedStop() throws {
        let start = SafetyOccurrence(snapshot: 0, claim: .all([
            .always { _, _ in true },
            .all([.always { _, after in after == 0 }, .always { _, after in
                if after == 1 { throw ProbeFault.unselected }
                return true
            }])
        ]))
        let result = try Graph.check(initialMachines: [start], maximumStates: 1,
                                     checking: .init(properties: [.finite], checkDeadlock: false))
        guard case .counterexample(let violation) = result else {
            Issue.record("Lost the first conclusive state leaf")
            return
        }
        #expect(violation.trace.map { $0.state } == [0, 1])
        #expect(violation.trace.compactMap { $0.action } == [.stay])
    }

    @Test("A concrete excluded target keeps its finite receipt on a nonstopping traversal")
    func excludedDoesNotStop() throws {
        let graph = try retained(.always { _, after in after != 2 })
        #expect(graph.transitions[1]?.map(\.target) == [0, 1])
        let prefix = try #require(graph.temporalResults[.finite]?.safetyPrefix)
        #expect(prefix.isOutsideRetainedGraph)
        #expect(prefix.states == [0, 2])
    }

    @Test("AdmissionVerdict preserves the physical arrival and stops only on a decisive finite claim",
          arguments: [false, true], [false, true])
    func admissionVerdict(stop: Bool, fairOnly: Bool) throws {
        for arrival in SafetyOccurrence.Arrival.allCases {
            try checkArrival(arrival, stop: stop, fairOnly: fairOnly)
        }
    }

    private func checkArrival(_ arrival: SafetyOccurrence.Arrival, stop: Bool, fairOnly: Bool) throws {
        let observations = Locked<[SafetyOccurrence.Observation]>([])
        let direct = Claim.always { before, after in
            if before != after { observations.withLock { $0.append(.pair(before, after)) } }
            return before != 1 || after == 1
        }
        let claim = fairOnly ? Claim.conditional({ _, _ in true }, then: direct, else: .all([])) : direct
        let root = SafetyOccurrence(snapshot: 0, claim: claim, tail: arrival == .outside ? .excluded : .admitted,
                                    arrival: arrival, observations: observations)
        let checks = ModelChecks<SafetyOccurrence.Property>(properties: [.finite, .rawGoal],
                                                             checkDeadlock: false).retainingInvocationScope
        let target = arrival == .back ? 0 : 2
        let path = [0, 1, target]
        let decisive = stop && !fairOnly
        let hasGoal = arrival == .outside || arrival == .budget
        var goals: [Int] = []
        var edges: [Int] = []
        let search: Graph.Search = { checking, safety, reachability, fairness, retain, observe in
            #expect(safety == stop)
            func record(_ item: MachineValidationObservation<SafetyOccurrence>) throws {
                switch item.event {
                case .edge(_, _, let to): edges.append(to)
                case .reachability(.rawGoal, let state, let from, let action):
                    #expect(from == 1 && action == .stay)
                    goals.append(state)
                default: break
                }
                try observe(item)
            }
            let result: CheckerRun.Validation<SafetyOccurrence>
            if arrival == .redirect {
                result = try CheckerRun.validate(initialMachines: [root], maximumStates: 2, checking: checking,
                    stopOnViolation: safety, stopOnReachability: reachability, fairness: fairness,
                    retaining: retain, identity: { machine, _ in min(machine.snapshot, 1) }, observe: record)
            } else {
                result = try Graph.search([root], maximumStates: 2)(checking, safety, reachability, fairness, retain, record)
            }
            if case .evaluationFailure = result.summary.completion {
                #expect(result.graph == nil)
                let partial = try #require(result.summary.partialFindings as? Graph.PartialFindings)
                #expect(partial.goals[.rawGoal]?.map(\.state) == (hasGoal ? path : nil))
                #expect(partial.temporalSafety[.finite]?.map(\.state) == (fairOnly ? nil : path))
                if !fairOnly {
                    #expect(partial.temporalSafety[.finite]?.map(\.action) == [nil, .stay, .stay])
                }
            }
            return result
        }
        do {
            if stop {
                guard case .counterexample(let violation) = try Graph.check(initialMachines: [root], maximumStates: 2,
                    checking: checks, behavior: .specification, fairness: [], search: search) else {
                    Issue.record("Expected a decisive violation, limit or fault at \(arrival)")
                    return
                }
                #expect(decisive)
                #expect(violation.violations == [.invariant(.finite)])
                #expect(violation.trace.map(\.state) == path)
                #expect(violation.trace.map(\.action) == [nil, .stay, .stay])
                #expect(violation.reached[.rawGoal]?.map(\.state) == (hasGoal ? path : nil))
            } else {
                _ = try Graph(initialMachines: [root], maximumStates: 2, checking: checks,
                              behavior: .specification, fairness: [], search: search)
                Issue.record("Expected a limit or fault at \(arrival)")
            }
        } catch let limit as ObservedNativeStateLimit {
            try #require(arrival == .budget && !decisive)
            #expect(limit.maximumStates == 2 && limit.traversal.retainedTransitions == 1)
            let partial = try #require(limit.partialFindings as? Graph.PartialFindings)
            #expect(partial.goals[.rawGoal]?.map(\.state) == path)
            #expect(partial.temporalSafety[.finite]?.map(\.state) == (fairOnly ? nil : path))
            if !fairOnly {
                #expect(partial.temporalSafety[.finite]?.map(\.action) == [nil, .stay, .stay])
            }
        } catch NativeMachineEvaluationError.divisionByZero {
            #expect(!decisive && arrival != .budget)
        }
        #expect(goals == (hasGoal ? [2] : []))
        var expected: [SafetyOccurrence.Observation] = fairOnly
            ? [.offer(1), .offer(target)]
            : [.offer(1), .pair(0, 1), .offer(target), .pair(1, target)]
        if !decisive && arrival != .budget { expected.append(.fault) }
        #expect(observations.withLock { $0 } == expected, "Arrival: \(arrival)")
        let retainsSecond = !decisive && (arrival == .back || arrival == .redirect)
        #expect(edges == (retainsSecond ? [1, arrival == .back ? 0 : 1] : [1]))
    }

    @Test("A later state limit keeps the earlier failing move back to the root")
    func retainedFailureBeforeLimit() throws {
        let root = SafetyOccurrence(snapshot: 0, claim: .always { $0 != 1 || $1 != 0 }, tail: .overBudget)
        let checks = ModelChecks<SafetyOccurrence.Property>(properties: [.finite], checkDeadlock: false)
        do {
            _ = try Graph(initialMachines: [root], maximumStates: 2, checking: checks.retainingInvocationScope)
            Issue.record("Expected the third identity to exceed the budget")
        } catch let limit as ObservedNativeStateLimit {
            let partial = try #require(limit.partialFindings as? Graph.PartialFindings)
            let failure = try #require(partial.temporalSafety[.finite])
            #expect(failure.map(\.state) == [0, 1, 0])
            #expect(failure.map(\.action) == [nil, .stay, .stay])
        }
    }

    @Test("A later failing move cannot replace the first excluded start", arguments: [[2, 0], [0, 2]])
    func excludedStartBeforeStop(_ order: [Int]) throws {
        let reads = Locked(0)
        // The excluded start fails alpha. The first move from zero fails zeta.
        let condition = Claim.all([.always { _, after in after != 1 }, .always { _, after in after != 2 }])
        let starts = order.map { SafetyOccurrence(snapshot: $0, claim: condition, idReads: reads) }
        let report = try SwiftTLA.CheckReport(initial: starts, checking: .init(properties: [.finite], checkDeadlock: false),
            maximumStates: 2, behavior: .specification, fairness: nil,
            search: (.fullSnapshot, nil, Graph.search(starts, maximumStates: 2)))
        guard case .counterexample(let violation) = report.outcome else {
            Issue.record("Expected a second failure on the first step from zero")
            return
        }
        #expect(violation.trace.map(\.state) == [2])
        #expect(violation.trace.first?.action == nil)
        #expect(violation.admission == .excludedByStateConstraint)
        #expect(violation.turnReceipts.isEmpty)
        #expect(report.partialSafety[.finite]?.map(\.state) == [2])
        #expect(report.violatedTemporalIds[.finite] == "alpha")
        #expect(reads.withLock { $0 } == 1)
        #expect(report.propertyResults[.finite]?.temporalReason == .violatingSafetyPrefix)
    }

    @Test("Only a finite failure before the first unresolved fair clause can decide at the state limit")
    func mixedConjunctionBeforeLimit() throws {
        let fails = Claim.always { before, after in before != 0 || after != 1 }
        let holds = Claim.always { _, _ in true }
        let fair = Claim.eventually { _, _ in throw ProbeFault.unselected }
        func report(_ children: [Claim]) throws -> SwiftTLA.CheckReport<SafetyOccurrence> {
            let root = SafetyOccurrence(snapshot: 0, claim: .all(children))
            return try root.checkReport(properties: [.finite], checkDeadlock: false, maximumStates: 1)
        }

        let first = try report([fails, fair])
        guard case .counterexample(let violation) = first.outcome else {
            Issue.record("The first finite clause failed before the budget was charged")
            return
        }
        #expect(violation.violations == [.invariant(.finite)])
        #expect(violation.trace.map(\.state) == [0, 1])
        #expect(violation.trace.map(\.action) == [nil, .stay])
        #expect(first.propertyResults[.finite]?.observed == .violated)

        for children in [[fair, fails], [holds, fair, fails]] {
            let interrupted = try report(children)
            #expect(interrupted.coverage.stopReason == .stateLimit)
            #expect(interrupted.selectionSummary == .undetermined)
            let answer = try #require(interrupted.propertyResults[.finite])
            #expect(answer.observed == nil)
        }
    }

    @Test("An excluded witness survives a satisfied sibling without evaluating later fair leaves")
    func boundaryAfterFairSuccess() throws {
        let graph = try retained(.all([
            .all([.eventually { _, after in after == 0 }, .always { _, after in after != 2 }]),
            .eventually { _, _ in throw ProbeFault.unselected }
        ]))
        let report = try #require(graph.temporalResults[.finite])
        let prefix = try #require(report.safetyPrefix)
        #expect(report.status == .violated)
        #expect(report.conjunct == 0)
        #expect(prefix.isOutsideRetainedGraph)
        #expect(prefix.states == [0, 2])
    }

    @Test("An excluded failure names its outer conjunct even when the earlier sibling has no finite leaves")
    func excludedConjunct() throws {
        let graph = try retained(.all([
            .eventually { _, after in after == 0 },
            .all([.always { _, after in after != 2 }])
        ]))
        let report = try #require(graph.temporalResults[.finite])
        #expect(report.conjunct == 1)
        #expect(report.safetyPrefix?.isOutsideRetainedGraph == true)
        #expect(report.safetyPrefix?.states == [0, 2])
    }

    @Test("A later arrival can disprove an earlier leaf than an excluded start")
    func earlierBoundaryLeaf() throws {
        let condition = Claim.all([
            .always { before, after in before != 0 || after != 2 },
            .eventually { _, _ in throw ProbeFault.unselected },
            .always { _, after in after != 2 }
        ])
        let roots = [2, 0].map { SafetyOccurrence(snapshot: $0, claim: condition) }
        let graph = try Graph(initialMachines: roots, maximumStates: 2,
                              checking: .init(properties: [.finite], checkDeadlock: false))
        let report = try #require(graph.temporalResults[.finite])
        #expect(report.conjunct == 0)
        let prefix = try #require(report.safetyPrefix)
        #expect(prefix.isOutsideRetainedGraph)
        #expect(prefix.states == [0, 2])
        #expect(prefix.actions == [.stay])
    }

    @Test("An earlier leaf replaces a raw witness only on its first failing visit")
    func firstVisitOfEarlierLeaf() throws {
        let condition = Claim.all([
            .always { _, after in after < 3 },
            .always { _, after in after < 2 }
        ])
        // Root 2 fails the second leaf, 3 and 4 fail the first. The retained
        // root 0 later produces another excluded arrival at 2.
        let roots = [2, 3, 4, 0].map { SafetyOccurrence(snapshot: $0, claim: condition) }
        let graph = try Graph(initialMachines: roots, maximumStates: 2,
                              checking: .init(properties: [.finite], checkDeadlock: false))
        let report = try #require(graph.temporalResults[.finite])
        #expect(report.conjunct == 0)
        let prefix = try #require(report.safetyPrefix)
        #expect(prefix.isOutsideRetainedGraph)
        #expect(prefix.states == [3])
        #expect(prefix.actions.isEmpty)
    }

    @Test("An admitted or excluded finite leaf cannot replace an earlier fair violation", arguments: [0, 2])
    func fairSiblingWins(failingState: Int) throws {
        let reads = Locked(0)
        let root = SafetyOccurrence(snapshot: 0, claim: .all([
            .eventually { _, _ in false },
            .always { _, after in after != failingState }
        ]), idReads: reads)
        let result = try Graph.check(initialMachines: [root], maximumStates: 2,
                                     checking: .init(properties: [.finite], checkDeadlock: false))
        guard case .exhausted(let graph) = result else {
            Issue.record("The finite suffix seized a mixed conjunction")
            return
        }
        let answer = try #require(graph.temporalResults[.finite])
        #expect(graph.violatedTemporalIds[.finite] == "zeta")
        #expect(reads.withLock { $0 } == 1)
        #expect(answer.status == .violated)
        #expect(answer.reason == .violatingFairLasso)
        #expect(answer.witness != nil)
        #expect(answer.safetyPrefix == nil)
    }

    @Test("The first false leaf preempts a faulting suffix on the same arrival")
    func stopsAtFinding() throws {
        let start = SafetyOccurrence(snapshot: 0, claim: .all([
            .always { _, _ in false },
            .always { _, _ in throw ProbeFault.unselected }
        ]))
        let result = try Graph.check(initialMachines: [start], maximumStates: 2,
                                     checking: .init(properties: [.finite], checkDeadlock: false))
        guard case .counterexample(let violation) = result else {
            Issue.record("The first raw initial was not decisive")
            return
        }
        #expect(violation.trace.map { $0.state } == [0])
    }

    @Test("The first false answer forbids reading an out-of-budget suffix")
    func decisiveStep() throws {
        let start = SafetyOccurrence(snapshot: 0, claim: .always { before, after in
            if after == 2 { throw ProbeFault.unselected }
            return before == after
        })
        let result = try Graph.check(initialMachines: [start], maximumStates: 1,
                                     checking: .init(properties: [.finite], checkDeadlock: false))
        guard case .counterexample(let violation) = result else {
            Issue.record("A forbidden transition used the destination's budget")
            return
        }
        #expect(violation.trace.map { $0.state } == [0, 1])
    }

    @Test("A redirect keeps its concrete failure outside the retained graph")
    func redirect() throws {
        let root = SafetyOccurrence(snapshot: 0, claim: .always { _, after in after != 1 })
        let graph = try Graph(initialMachines: [root], maximumStates: 2,
            checking: .init(properties: [.finite], checkDeadlock: false),
            behavior: .specification, fairness: []) { checking, safety, reachability, fairness, retain, observe in
            try CheckerRun.validate(initialMachines: [root], maximumStates: 2, checking: checking,
                stopOnViolation: safety, stopOnReachability: reachability, fairness: fairness,
                retaining: retain, identity: { _, _ in 0 }, observe: observe)
        }
        let prefix = try #require(graph.temporalResults[.finite]?.safetyPrefix)
        #expect(prefix.states == [0, 1])
        #expect(prefix.isOutsideRetainedGraph)
        #expect(graph.initialStates == [0])
    }

    @Test("Sampling tests each candidate before clipping and discharges successful safety without a rescan")
    func sample() throws {
        let reads = Locked<[Int]>([])
        let root = SafetyOccurrence(snapshot: 0, claim: .always { before, after in
            reads.withLock { $0.append(10 * before + after) }
            return true
        })
        var generator = SystemRandomNumberGenerator()
        _ = try MachineSimulator.run(initialMachines: [root], maximumDepth: 1,
            checking: .init(properties: [.finite], checkDeadlock: false), using: &generator)
        #expect(reads.withLock { $0 } == [0, 11, 1, 11, 1, 22, 2])
    }

    @Test("Two equal arrivals do not increase the odds of selecting their destination")
    func sampleDistinct() throws {
        struct Draw: RandomNumberGenerator {
            var count = 0
            mutating func next() -> UInt64 {
                count += 1
                return 0xA000_0000_0000_0000
            }
        }
        let root = SafetyOccurrence(snapshot: 0, claim: .always { _, _ in true }, tail: .admitted)
        #expect(try root.successors(for: .stay).map(\.snapshot) == [1, 2])
        // A draw at 5/8 selects index 1 in [1, 2] and also in [1, 1, 2].
        var generator = Draw()
        let result = try MachineSimulator.run(initialMachines: [root], maximumDepth: 1,
            checking: .init(properties: [.finite], checkDeadlock: false), using: &generator)
        guard case .inconclusive(let path, .maximumDepth) = result else {
            Issue.record("Expected one sampled transition")
            return
        }
        #expect(path.map(\.state) == [0, 2])
        #expect(generator.count == 2)
    }

    @Test("Nested leaves keep their order and separate state and move reads on equal explicit slots")
    func orderedLeafReads() throws {
        let work = Locked<[Int]>([])
        func leaf(_ number: Int) -> Claim {
            .always { before, after in
                work.withLock { $0.append(100 * number + 10 * before + after) }
                return true
            }
        }
        let claim = Claim.all([leaf(1), .all([leaf(2)])])
        let start = SafetyOccurrence(snapshot: 0, claim: claim)
        var generator = SystemRandomNumberGenerator()
        _ = try MachineSimulator.run(initialMachines: [start], maximumDepth: 1,
            checking: .init(properties: [.finite], checkDeadlock: false), using: &generator)
        // Each candidate supplies its arrival and move to leaf one before leaf two.
        // The two parallel slots precede the rejected destination in both runs.
        let first = [100, 200, 111, 101, 211, 201, 111, 101, 211, 201, 122, 102, 222, 202]
        let sampled = work.withLock { log in
            defer { log.removeAll() }
            return log
        }
        #expect(sampled == first)

        let graph = try retained(claim)
        #expect(graph.temporalResults[.finite]?.status == .satisfied)
        // The back edge and explicit self-loop supply two more complete pairs.
        let actual = work.withLock { $0 }
        #expect(actual == first + [100, 110, 200, 210, 111, 111, 211, 211])
    }

    @Test("Known prefixes use their exact arrival and never start another reachability search")
    func completedPrefix() throws {
        let graph = SwiftTLA.StateGraph(count: 2, offsets: [0, 3, 3], targets: [2, 2, 2], initial: [1])
        let input = TemporalGraph(graph: graph, fairness: Fairness(strong: [], takes: [], enabled: []),
            stateRanks: [1, 2], actionRanks: [3, 1, 1, 2])
        var run = _ModelRun(model: TemporalJudge(), schedule: _TurnOrder(guarded: false))
        var replies: [TemporalJudge.Output] = []
        func settle() throws {
            let accepted = try run.drive(take: _checkingMove,
                publish: { model in
                    replies += model._said
                    model._said.removeAll()
                }, settle: { _, _ in })
            #expect(accepted)
            #expect(run.model.paths.queue.isEmpty)
        }
        let failure = SwiftTLA.Trace(path: [1, 2], loop: [], edges: [2])
        #expect(throws: Refusal.self) { try run.model.collected(prefix: failure) }
        run.model.judge(input: input, formula: [.init(kind: .all, children: 2),
            .init(kind: .collected, children: 0), .init(kind: .collected, children: 0)],
            safetyPrefixes: true, fairnessAvailable: false)
        try settle()
        #expect(replies == [.evaluate(index: 2, on: .init(members: []), safety: true)])
        replies.removeAll()
        try run.model.collected(prefix: .init(path: [], loop: [], edges: []))
        try settle()
        #expect(replies == [.evaluate(index: 3, on: .init(members: []), safety: true)])
        replies.removeAll()
        #expect(throws: Refusal.self) { try run.model.collected(prefix: .init(path: [2], loop: [], edges: [])) }
        try run.model.collected(prefix: failure)
        try settle()
        #expect(replies == [.answer(result: .init(status: .violated, trace: failure, conjunct: 2,
            fair: [], rejected: [], reportsFairness: false))])
        #expect(throws: Refusal.self) { try run.model.collected(prefix: failure) }
    }

    @Test("A conditional never consumes a root receipt. Equal labels preserve original one-based failure slots")
    func permutedReceipt() throws {
        let checker = TemporalGraphAdapter<Int, Int, Int>(
            graph: .init(count: 2, offsets: [0, 4, 5], targets: [2, 2, 2, 2, 2], initial: [1]),
            actions: [9, 3, 3, 7, 5], redirects: [1], fairness: [],
            takes: { _, _, _ in
                Issue.record("No fairness obligation was supplied")
                return false
            }, actionOrder: { $0 < $1 })
        var receipt = FiniteSafetyReceipt()
        receipt.failure = (0, SwiftTLA.Trace(path: [1, 2], loop: [], edges: [3]))
        let condition = Claim.all([
            .conditional({ _, _ in true }, then: .always { _, _ in true },
                         else: .always { _, _ in throw ProbeFault.unselected }),
            .always { _, _ in throw ProbeFault.repeated }
        ])
        for invalid in [-1, 2, Int.max] {
            let refused = try checker.evaluate(condition, initialStates: [0, invalid], checkSafetyPrefixes: true,
                                               finiteSafety: receipt, renderScope: { "scope \($0)" })
            #expect(refused.report.status == .unavailable)
            #expect(refused.report.reason == .missingInitialStateIdentity)
            #expect(refused.trace.path.isEmpty && refused.trace.edges.isEmpty)
        }
        let result = try checker.evaluate(condition, initialStates: [0], checkSafetyPrefixes: true,
                                          finiteSafety: receipt, renderScope: { "scope \($0)" })
        #expect(result.report.status == .violated)
        #expect(result.trace == SwiftTLA.Trace(path: [1, 2], loop: [], edges: [3]))
        #expect(result.report.safetyPrefix?.actions == [3])
        #expect(result.report.conjunct == 1)
    }
}
