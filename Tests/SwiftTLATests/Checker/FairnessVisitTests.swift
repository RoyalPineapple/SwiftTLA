@_spi(Checking) @testable import SwiftTLA
import Testing

private struct FairVisit: StateMachine {
    typealias Snapshot = Int
    typealias Action = Int
    enum Property: String, CaseIterable, Sendable { case reachesOne }
    let snapshot: Int
    private static let attempts = [(4, 2), (9, 3), (2, 1), (2, 1), (1, 1)]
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
    func satisfiesStateConstraint() throws -> Bool { snapshot != 2 }

    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        checking.contains(.reachesOne) ? [.reachesOne: .eventually { _, after in after == 1 }] : [:]
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>) throws -> [Property] { [] }
    func actionCandidates() throws -> [Action] { [4, 9, 2, 1] }
    func successors() throws -> [(action: Action, machine: Self)] { throw VisitFault.replayed }

    func visitOutcomes(for selected: Action?, _ visit: (MachineOutcome<Self>) throws -> Bool) throws {
        guard snapshot == 0 else { return }
        for (action, target) in Self.attempts where selected == nil || selected == action {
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
        var rows = try graph([first, later], selected: false)
        #expect(throws: VisitFault.first) { _ = try rows.temporalChecker() }
        #expect(seen.withLock { $0 } == [2])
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
}
