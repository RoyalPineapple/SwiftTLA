@_spi(Checking) import SwiftTLA
import Testing

private struct CandidateStart: StateMachine {
    typealias Snapshot = Int
    enum Action: Hashable, Sendable { case stay }
    enum Property: String, CaseIterable, Sendable { case fairOnly, nested, off, positive, safe }
    let snapshot: Int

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
    func satisfiesStateConstraint(reading query: _AuthoredCursor.Query) throws -> Bool { snapshot == 0 }

    func fairnessConditions() throws -> [MachineFairnessCondition<Snapshot, Action>] { [] }
    func temporalProperties(checking: Set<Property>) throws -> [Property: TemporalCondition<@Sendable (Int, Int) throws -> Bool>] {
        typealias Claim = TemporalCondition<@Sendable (Int, Int) throws -> Bool>
        let noTwo = Claim.always { before, after in before != 2 || after != 2 }
        let all: [Property: Claim] = [
            .fairOnly: .eventually { _, _ in false },
            .nested: .all([.eventually { _, _ in false }, .all([noTwo])]),
            .off: .conditional({ _, _ in true }, then: noTwo, else: noTwo),
            .positive: .always { _, _ in true },
            .safe: noTwo
        ]
        return all.filter { checking.contains($0.key) }
    }
    func _visitRefinements(checking: Set<Property>, _ visitor: some _RefinementVisitor<Self>) throws {}
    func violatedInvariants(checking: Set<Property>, atLevel level: Int, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func matchedReachabilityProperties(checking: Set<Property>, reading query: _AuthoredCursor.Query) throws -> [Property] { [] }
    func actionCandidates() throws -> [Action] { [] }
    func successors() throws -> [(action: Action, machine: Self)] { [] }
    func visitOutcomes(for selected: Action?, resuming cursor: _AuthoredCursor?,
                       _ visit: (MachineOutcome<Self>) throws -> Bool) throws {}
    func formalProjection(of snapshot: Snapshot) throws -> TLAStateProjection { throw ExplorationError.configurationMismatch }
    func formalCall(for action: Action) throws -> FormalActionCall { throw ExplorationError.configurationMismatch }
}

struct ExcludedStartTests {
    private typealias Graph = ReachabilityGraph<CandidateStart>

    @Test("A finite violation names the actual start, even with no admitted root", arguments: [[1, 2], [2, 1], [2]])
    func rawReceipt(order: [Int]) throws {
        let initial = order.map { CandidateStart(snapshot: $0) }
        let selected: Set<CandidateStart.Property> = [.fairOnly, .nested, .positive, .safe]
        let checks = ModelChecks(properties: selected, checkDeadlock: false)
        let result = try Graph.check(initialMachines: initial, maximumStates: 2, checking: checks)
        guard case .counterexample(let violation) = result else {
            Issue.record("No start was admitted, yet the safety prefix was lost")
            return
        }
        #expect(violation.trace.map { $0.state } == [2])
        #expect(violation.trace.count == 1)
        #expect(violation.trace.first?.action == nil)
        #expect(violation.admission == .excludedByStateConstraint)
        #expect(throws: ExplorationError.noInitialStates) {
            _ = try Graph(initialMachines: initial, maximumStates: 2, checking: checks)
        }
    }

    @Test("No candidate and no decisive safety observation means no starts")
    func noEvidence() throws {
        let bad = CandidateStart(snapshot: 2)
        for selected in [Set<CandidateStart.Property>(), [.off], [.positive], [.fairOnly], [.off, .fairOnly]] {
            #expect(throws: ExplorationError.noInitialStates) {
                _ = try bad.checkReport(properties: selected, checkDeadlock: false, maximumStates: 2)
            }
        }
        #expect(throws: ExplorationError.noInitialStates) {
            _ = try Graph.check(initialMachines: [], maximumStates: 2,
                checking: .init(properties: [.safe], checkDeadlock: false))
        }
    }

    @Test("Only top-level finite leaves decide a report. A raw vertex contributes no move or cycle.")
    func reports() throws {
        let machine = CandidateStart(snapshot: 2)
        let report = try machine.checkReport(properties: [.safe, .nested, .fairOnly, .positive],
                                             checkDeadlock: false, maximumStates: 2)
        #expect(report.selectionSummary == .failed)
        #expect(report.coverage.stopReason == .counterexample)
        #expect(report.coverage.context.traversal?.distinctStates == 0)
        #expect(report.coverage.context.traversal?.initialIdentities == 0)
        #expect(report.coverage.context.traversal?.retainedTransitions == 0)
        for property in [CandidateStart.Property.safe, .nested] {
            #expect(report.coverage.propertyResults[property]?.observed == .violated)
            #expect(report.coverage.propertyResults[property]?.temporalReason == .violatingSafetyPrefix)
        }
        #expect(report.coverage.propertyResults[.fairOnly]?.observed == nil)
        #expect(report.coverage.propertyResults[.positive]?.observed == nil)
    }

    @Test("A mixed search starts at the admitted candidate but keeps a failing arrival outside it",
          arguments: [[0, 2], [2, 0]])
    func mixed(order: [Int]) throws {
        let graph = try Graph(initialMachines: order.map { CandidateStart(snapshot: $0) }, maximumStates: 2,
                              checking: .init(properties: [.safe], checkDeadlock: false))
        #expect(graph.initialStates == [0])
        let report = try #require(graph.temporalResults[.safe])
        #expect(report.status == .violated)
        #expect(report.reason == .violatingSafetyPrefix)
        #expect(report.witness == nil)
        #expect(report.safetyPrefix?.states == [2])
        #expect(report.safetyPrefix?.actions.isEmpty == true)
        #expect(report.safetyPrefix?.isOutsideRetainedGraph == true)
    }
}
