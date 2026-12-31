@_spi(Checking) @testable import SwiftTLA
import Testing

private struct FairVisit: StateMachine {
    typealias Snapshot = Int
    typealias Action = Int
    enum Property: String, CaseIterable, Sendable { case reachesOne }
    let snapshot: Int
    var produced: Locked<[Int]>?
    var promisesOutside = false
    private static let attempts = [(4, 2), (9, 3), (2, 1), (2, 1), (1, 1)]
    static var _actionConstraint: (@Sendable (Self, Self, _AuthoredCursor.Query) throws -> Bool)? { nil }
    static var formalPropertyNames: [Property: String] {
        Dictionary(uniqueKeysWithValues: Property.allCases.map { ($0, $0.rawValue) })
    }
    static var propertyDisplayNames: [Property: String] { formalPropertyNames }
    static var checksDeadlock: Bool { false }
    static var invariantProperties: [Property] { [] }
    static var reachabilityProperties: [Property] { [] }
    static var refinementProperties: [Property] { [] }

    func hasSameConfiguration(as other: Self) -> Bool { true }
    func assumptionsHold() throws -> Bool { true }
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { snapshot != 2 }

    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] {
        promisesOutside ? [("outside", false, { @Sendable in $0 == 4 }, nil)] : []
    }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        checking.contains(.reachesOne) ? [.reachesOne: .eventually { _, after in after == 1 }] : [:]
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func actionCandidates() throws -> [Action] { produced == nil ? [4, 9, 2, 1] : [4, 1] }
    func successors() throws -> [(action: Action, machine: Self)] { throw VisitFault.replayed }

    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard snapshot == 0 else { return }
        if let produced, let selected {
            produced.withLock { $0.append(selected) }
            guard try visit(.attempt(selected)) else { return }
            for value in (selected == 4 ? [2] : [2, 0, 0, 1]) {
                let next = Self(snapshot: value, produced: produced)
                guard try visit(.step(.init(action: selected, successor: next))) else { break }
            }
            return
        }
        for (action, target) in Self.attempts where selected == nil || selected == action {
            produced?.withLock { $0.append(action) }
            guard try visit(.attempt(action)),
                  try visit(.step(.init(action: action, successor: .init(snapshot: target)))) else { return }
        }
    }

    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw ExplorationError.configurationMismatch }
    func formalCall(for action: Action) throws -> FormalActionCall { throw ExplorationError.configurationMismatch }
}

private enum VisitFault: Error, Equatable { case replayed, representative, first, later }

struct FairnessVisitTests {
    private typealias Scope = MachineFairnessCondition<Int, Int>
    private typealias Graph = ReachabilityGraph<FairVisit>

    // Visit 1 is excluded. Visit 2 redirects 3 to the start in this VIEW.
    // The remaining three equal endpoints get distinct slots, even for action 2 twice.
    private func graph(_ scopes: [Scope], selected: Bool = true) throws -> Graph {
        let start = FairVisit(snapshot: 0)
        return try Graph(initialMachines: [start], maximumStates: 2,
            checking: .init(properties: selected ? [.reachesOne] : [], checkDeadlock: false),
            behavior: .specification, fairness: scopes) { checking, safety, reachability, fairness, retain, observe in
            try CheckerRun.validate(initialMachines: [start], maximumStates: 2, checking: checking,
                stopOnViolation: safety, stopOnReachability: reachability, fairness: fairness,
                retaining: retain, identity: { row, _ in row.snapshot == 3 ? 0 : row.snapshot }, observe: observe)
        }
    }

    @Test("Refinement consumes one producer row per demanded projection, including off-graph enabledness")
    func abstractRows() throws {
        var graph = try Graph(initialMachines: [FairVisit(snapshot: 0)], maximumStates: 3,
                              checking: .init(properties: [], checkDeadlock: false))
        let raw = Locked<[Int]>([])
        let initial = FairVisit(snapshot: 0, produced: raw, promisesOutside: true)
        let stuttering = try graph.refinementFailure(initialMachines: [initial], abstractBehavior: .initialAndNext) { _ in initial }
        #expect(stuttering == nil)
        #expect(raw.withLock { $0 }.isEmpty)
        let fair = try graph.refinementFailure(initialMachines: [initial]) { _ in initial }
        guard case .fairness(let name, _) = fair else {
            Issue.record("The enabled abstract exit was lost")
            return
        }
        #expect(name == "outside")
        #expect(raw.withLock { $0 } == [4, 9, 2, 2, 1])
        raw.withLock { $0.removeAll() }
        let ordered = try graph.refinementFailure(initialMachines: [initial], abstractBehavior: .initialAndNext) { state in
            state == 0 ? initial : FairVisit(snapshot: 1, produced: raw)
        }
        #expect(ordered == nil)
        #expect(raw.withLock { $0 } == [4, 9, 2, 2, 1])
    }

    @Test("An enabled raw prefix survives a refusal gap, a redirect and two equal concrete slots")
    func prefix() throws {
        let matches = Locked<[Int]>([])
        let changes = Locked<[Int]>([])
        let scope: Scope = ("poll", false, { action in
            matches.withLock { $0.append(action) }
            return true
        }, { _, target in
            changes.withLock { $0.append(target) }
            if target == 0 { throw VisitFault.representative }
            return target == 1
        })
        let report = try graph([scope])
        let actions = try #require(report.transitions[0]).map(\.action)
        #expect(actions == [9, 2, 2, 1])
        #expect(matches.withLock { $0 } == [4, 9, 2, 2, 1])
        #expect(changes.withLock { $0 } == [2, 3, 1, 1, 1])
    }

    @Test("A fully disabled scope has no retained takes or duplicate probes")
    func refusal() throws {
        let read = Locked<[Int]>([])
        let condition: Scope = ("refused", true, { action in
            read.withLock { $0.append(action) }
            return action != 2
        }, { _, target in
            if target == 0 { throw VisitFault.representative }
            return false
        })
        let rows = try graph([condition])
        let report = try #require(rows.temporalResults[.reachesOne])
        #expect(report.enabledActions["refused"] == [0: false, 1: false])
        #expect(read.withLock { $0 } == [4, 9, 2, 2, 1])
    }

    @Test("An omitted witness can enable fairness but cannot satisfy it")
    func omittedWitness() throws {
        for witness in [2, 3] {
            let passed = Locked<[Int]>([])
            let scope: Scope = ("poll", false, { _ in true }, { _, target in
                passed.withLock { $0.append(target) }
                if target == 0 { throw VisitFault.representative }
                return target == witness
            })
            let retained = try graph([scope])
            let report = try #require(retained.temporalResults[.reachesOne])
            #expect(report.enabledActions["poll"] == [0: true, 1: false])
            let expected = witness == 2 ? [2, 1, 1, 1] : [2, 3, 1, 1, 1]
            #expect(passed.withLock { $0 } == expected)
        }
    }

    @Test("A raw predicate error wins before any retained occurrence is consulted")
    func rawFailure() throws {
        let seen = Locked<[Int]>([])
        let first: Scope = ("first", false, { _ in true }, { _, target in
            seen.withLock { $0.append(target) }
            throw VisitFault.first
        })
        let later: Scope = ("later", true, { _ in true }, { _, _ in throw VisitFault.later })
        for retaining in [true, false] {
            for stopping in [true, false] {
                let attempts = Locked<[Int]>([])
                let start = FairVisit(snapshot: 0, produced: attempts)
                var arrived: [Int] = []
                #expect(throws: VisitFault.first) {
                    _ = try CheckerRun.validate(initialMachines: [start], maximumStates: 2,
                        checking: .init(properties: [], checkDeadlock: false), stopOnViolation: stopping,
                        stopOnReachability: false, fairness: [first, later], retaining: retaining) { observation in
                        if case .state(_, let state, _, _, _) = observation.event { arrived.append(state) }
                    }
                }
                #expect(arrived == [0])
                #expect(attempts.withLock { $0 } == [4])
                #expect(seen.withLock { $0 } == [2])
                seen.withLock { $0.removeAll() }
            }
        }
    }

    @Test("Only retained suffixes are demanded, in declaration and original visit order")
    func firstRequiredFailure() throws {
        let seen = Locked<[Int]>([])
        let first: Scope = ("first", false, { action in
            seen.withLock { $0.append(action) }
            return true
        }, { _, target in
            guard target != 0 else { throw VisitFault.representative }
            guard target != 1 || seen.withLock({ $0.count }) < 4 else { throw VisitFault.first }
            return true
        })
        let later: Scope = ("later", false, { action in
            seen.withLock { $0.append(10 + action) }
            return true
        }, { _, target in
            guard target == 2 else { throw VisitFault.later }
            return true
        })
        var rows = try graph([first, later], selected: false)
        #expect(seen.withLock { $0 } == [4, 14])
        #expect(throws: VisitFault.first) { _ = try rows.temporalChecker() }
        #expect(seen.withLock { $0 } == [4, 14, 2, 2])
    }

    private struct Draws: RandomNumberGenerator {
        var count = 0
        mutating func next() -> UInt64 {
            defer { count += 1 }
            // Initial, first shuffle and draw, second shuffle and draw.
            // 5/8 picks the second distinct target but the repeated first
            // target if sampled with multiplicity.
            let tape: [UInt64] = [.max, .max, 0, 0, 0xa000_0000_0000_0000]
            guard tape.indices.contains(count) else {
                Issue.record("Extra draw")
                return .max
            }
            return tape[count]
        }
    }

    @Test("Shuffles and adjacent draws keep raw action and binding positions through revisits")
    func selectedVisit() throws {
        let producers = Locked<[Int]>([])
        let labels = Locked<[Int]>([])
        let changes = Locked<[Int]>([])
        let condition: Scope = ("poll", false, { action in
            labels.withLock { $0.append(action) }
            return action == 1
        }, { _, target in
            changes.withLock { $0.append(target) }
            return target == 1
        })
        var generator = Draws()
        let outcome = try Sampling.run(initialMachines: [FairVisit(snapshot: 0, produced: producers)],
            maximumDepth: 2, checking: .init(properties: [.reachesOne], checkDeadlock: false),
            behavior: .specification, fairness: [condition], using: &generator)
        guard case .inconclusive(let trace, .maximumDepth) = outcome else {
            Issue.record("A finite path to one cannot refute reachesOne")
            return
        }
        #expect(trace.map { $0.state } == [0, 0, 1])
        // The first raw binding is excluded and the repeated zero uses a single draw.
        #expect(trace.map(\.slot) == [nil, 2, 2])
        #expect(trace.map(\.ordinal) == [1, 2, 4])
        #expect(generator.count == 5)
        #expect(producers.withLock { $0 } == [1, 4, 1])
        #expect(labels.withLock { $0 } == [4, 1, 4, 1, 4, 1])
        #expect(changes.withLock { $0 } == [2, 0, 0, 1, 2, 0, 0, 1])
    }

    @Test("Independent promises consume the same unsampled slot once and reuse the sampled slot")
    func sharedSampledDemand() throws {
        let producers = Locked<[Int]>([])
        let observed = Locked<[Int]>([])
        let omitted: Scope = ("excluded", false, { $0 == 4 }, { _, target in
            observed.withLock { $0.append(10 + target) }
            return true
        })
        let other: Scope = ("also excluded", true, { $0 == 4 }, { _, target in
            observed.withLock { $0.append(20 + target) }
            return true
        })
        let labels = Locked<[Int]>([])
        let suffix: Scope = ("same binding", true, { action in
            labels.withLock { $0.append(action) }
            return action == 1
        }, { _, target in target == 1 })
        let chosen: Scope = ("chosen", false, { $0 == 1 }, { _, target in
            observed.withLock { $0.append(30 + target) }
            return target == 1
        })
        var generator = Draws()
        let outcome = try Sampling.run(initialMachines: [FairVisit(snapshot: 0, produced: producers)],
            maximumDepth: 1, checking: .init(properties: [.reachesOne], checkDeadlock: false),
            behavior: .specification, fairness: [omitted, other, chosen, suffix], using: &generator)
        guard case .inconclusive(let trace, .maximumDepth) = outcome else {
            Issue.record("The missing actions rule out a fair cycle")
            return
        }
        #expect(trace.map(\.state) == [0, 0])
        #expect(producers.withLock { $0 } == [1, 4, 4, 1])
        #expect(labels.withLock { $0 } == [4, 1, 4, 1])
        #expect(observed.withLock { $0 } == [12, 22, 32, 30, 30, 31, 12, 22, 32, 30, 30, 31])
        #expect(generator.count == 3)
    }

    @Test("Raw prefix errors precede the selected suffix, in declaration order")
    func sampledFaults() throws {
        for raw in [true, false] {
            let producers = Locked<[Int]>([])
            let labels = Locked<[Int]>([])
            let changes = Locked<[Int]>([])
            let condition: Scope = ("poll", false, { action in
                labels.withLock { $0.append(action) }
                return true
            }, { _, target in
                changes.withLock { $0.append(target) }
                if raw { throw VisitFault.first }
                guard target == 2 else { throw VisitFault.later }
                return true
            })
            var generator = Draws()
            #expect(throws: raw ? VisitFault.first : VisitFault.later) {
                _ = try Sampling.run(initialMachines: [FairVisit(snapshot: 0, produced: producers)],
                    maximumDepth: 1, checking: .init(properties: [.reachesOne], checkDeadlock: false),
                    behavior: .specification, fairness: [condition], using: &generator)
            }
            #expect(generator.count == 3)
            #expect(producers.withLock { $0 } == (raw ? [1, 4] : [1, 4, 4]))
            #expect(labels.withLock { $0 } == (raw ? [4] : [4, 4, 1]))
            #expect(changes.withLock { $0 } == (raw ? [2] : [2, 2, 0]))
        }
    }
}
