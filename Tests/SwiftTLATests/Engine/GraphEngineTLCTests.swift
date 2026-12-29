import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

/// Complete configured graph comparisons, including the selected temporal claims, for the graph and liveness engines.
/// Each configuration is small enough to run routinely with the pinned independent TLC toolchain.
struct GraphEngineTLCTests {
    @Test("TLC agrees on augmenting paths and the final Hall certificate", .enabled(if: pinnedTLCIsInstalled))
    func bipartiteMatching() throws {
        typealias Model = SwiftTLAEngineModels.BipartiteMatching
        // The second left vertex displaces the first. The third cannot be matched to the two right vertices.
        let scenario = CheckRequest<Model.Machine>("bipartiteMatching", configuration: .init(
            leftCount: 3, rightCount: 2, offsets: [0, 2, 3, 4], targets: [1, 2, 1, 2]),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "BipartiteMatching", id: "engine-bipartite-matching")
    }

    @Test("A nested member exports the splitter's exact position and no transient output storage")
    func ownedPosition() throws {
        typealias Machine = SwiftTLAEngineModels.FairLoopSearchSelfCheck.Machine
        let config = Machine.Configuration(offsets: [0, 1, 2], targets: [2, 1], strong: [true],
            takes: [false, false], enabled: [true, false])
        let scenario = CheckRequest<Machine>("ownedPosition", configuration: config,
            checking: Set(Machine.Property.allCases), deadlock: nil)
        _ = try checkedScenario(scenario, in: "../../Sources/EngineModels/SelfChecks/FairLoopSearchSelfCheck.swift",
            importing: ["EngineGraphs", "TarjanSplitter", "GroupJudge", "FairLoopSearch"].map { "../../Sources/EngineModels/\($0).swift" })
        let machine = try Machine.makeMachine(configuration: config)
        let fields = try scenario.formalIdentityProjection(of: machine.snapshot, using: machine, atLevel: 0)
        let role = try #require(TLAStateProjection.Token(validating: "loops"))
        guard case .record(let loops)? = fields.value(for: role),
              case .record(let splitter)? = loops.value(named: "splitter") else {
            Issue.record("Missing loops.splitter record")
            return
        }
        #expect(splitter.value(named: "position") == .string("takeRequest"))
        #expect(splitter.value(named: "pc") == nil)
        #expect(splitter.value(named: "requestedEffects") == nil)
        #expect(loops.value(named: "requestedEffects") == nil)
    }

    @Test("TLC agrees on strong component fairness and the first failing condition's reduction", .enabled(if: pinnedTLCIsInstalled))
    func strongFairnessReduction() throws {
        typealias Model = SwiftTLAEngineModels.FairLoopSearchSelfCheck
        // The first strong condition is taken. Only state 1 enables the second, which is never taken.
        let scenario = CheckRequest<Model.Machine>("strongReduction", configuration: .init(
            offsets: [0, 1, 2], targets: [2, 1], strong: [true, true],
            takes: [true, false, false, false], enabled: [true, true, true, false]),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "SelfChecks/FairLoopSearchSelfCheck", id: "engine-strong-reduction",
            importing: ["EngineGraphs", "TarjanSplitter", "GroupJudge", "FairLoopSearch"])
    }

    @Test("TLC agrees on required-state fair-cycle search and equal-length path ties", .enabled(if: pinnedTLCIsInstalled))
    func fairCycleSearch() throws {
        typealias Model = SwiftTLAEngineModels.FairCycleSearchSelfCheck
        // A diamond whose branches converge at required node 4. The edges to node 2 arrive in reverse rank order.
        // Both branches return to root 1, taking the strong fair action on the closing edge.
        let scenario = CheckRequest<Model.Machine>("fairCycleSearch", configuration: .init(
            offsets: [0, 3, 4, 5, 6], targets: [3, 2, 2, 4, 4, 1], ranks: [1, 2, 1, 1, 1, 1],
            strong: [true], takes: [false, false, false, false, false, true],
            enabled: [true, true, true, true], required: [false, false, false, true], root: 1),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "SelfChecks/FairCycleSearchSelfCheck", id: "engine-fair-cycle-search",
            importing: ["EngineGraphs", "FairCycleSearch"])
    }

    @Test("TLC agrees on accepted and rejected abstract observations, including fairness", .enabled(if: pinnedTLCIsInstalled))
    func refinementSearch() throws {
        typealias Model = SwiftTLAEngineModels.ProjectionReview
        // The environment can accept or reject a nonstuttering transition and the abstract fairness checks.
        let scenario = CheckRequest<Model.Machine>("refinementSearch", configuration: .init(
            initialAllowed: [true], offsets: [0, 2, 3], targets: [1, 2, 2], redirects: [], projections: [0, 1],
            fairnessCount: 1, scope: .full, fairnessUnavailable: false),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "ProjectionReview", id: "engine-refinement-search",
            importing: ["TemporalObservations"])
    }

    private func retainedClaims() -> CheckRequest<SwiftTLAEngineModels.RetainedClaims.Machine> {
        typealias Model = SwiftTLAEngineModels.RetainedClaims
        return CheckRequest<Model.Machine>("projection", configuration: .init(
            initialAllowed: [true], offsets: [0, 3, 3], targets: [2, 1, 2], redirects: [0], projections: [0, 1],
            fairnessCount: 1, scope: .view, fairnessUnavailable: false),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
    }

    @Test("A constant position adds no stored field and a transient output cannot stand in for it")
    func retainedClaimIdentity() throws {
        let scenario = retainedClaims()
        _ = try checkedScenario(scenario, in: "../../Sources/EngineModels/RetainedClaims.swift",
            importing: ["TemporalObservations", "ProjectionReview"].map { "../../Sources/EngineModels/\($0).swift" })
        let machine = try #require(scenario.initialMachines().first)
        let fields = try scenario.formalIdentityProjection(of: machine.snapshot, using: machine, atLevel: 0)
        #expect(fields.entries.map(\.token.description).sorted() == ["published", "review"])
    }

    @Test("Physical slots survive redirection and the owned projection answers", .enabled(if: pinnedTLCIsInstalled))
    func ownedClaims() throws {
        try compareEngineWithTLC(retainedClaims(), declaration: "RetainedClaims", id: "retained-claims",
            importing: ["TemporalObservations", "ProjectionReview"])
    }

    @Test("TLC agrees on the shortest trace with repeated initial states and ordered parallel edges", .enabled(if: pinnedTLCIsInstalled))
    func shortestTraceSearch() throws {
        typealias Model = SwiftTLAEngineModels.ShortestTraceSearch
        // Two initial states can reach node 3 at the same depth. Root 2 wins by input order, then its first edge wins.
        let scenario = CheckRequest<Model.Machine>("shortestTraceSearch", configuration: .init(
            stateCount: 4, offsets: [0, 1, 3, 4, 4], targets: [3, 3, 3, 4], initial: [2, 1, 2], goal: 4),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "ShortestTraceSearch", id: "engine-shortest-trace-search")
    }

    @Test("TLC agrees on SCC completion order, including a disconnected singleton", .enabled(if: pinnedTLCIsInstalled))
    func stronglyConnectedComponents() throws {
        typealias Model = SwiftTLAEngineModels.StronglyConnectedComponents
        // SCC {1, 2} reaches {3, 4}; node 5 is disconnected. All three are needed to distinguish finish order.
        let scenario = CheckRequest<Model.Machine>("stronglyConnectedComponents", configuration: .init(
            count: 5, offsets: [0, 1, 3, 4, 5, 5], targets: [2, 1, 3, 4, 3]),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "StronglyConnectedComponents", id: "engine-strongly-connected-components")
    }

    @Test("TLC agrees on a capacity-two wire's FIFO delivery and replies", .enabled(if: pinnedTLCIsInstalled))
    func systemScheduling() throws {
        typealias Model = SwiftTLAEngineModels.SystemScheduling
        // One self-wire permits a delivered message's reply to be appended behind another waiting message.
        // An input sends at most two messages, so capacity two never permits the intentional overfill finding.
        let scenario = CheckRequest<Model.Machine>("systemSchedulingFIFO", configuration: .init(
            boxes: 1, senders: [1], receivers: [1], processes: 0, capacities: [2], oldestFirst: true), checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "SystemScheduling", id: "engine-system-scheduling-fifo", importing: ["AdmissionRules"])
    }

    @Test("TLC distinguishes a refused continuation from a matching first interaction", .enabled(if: pinnedTLCIsInstalled))
    func linkedPartition() throws {
        typealias Model = SwiftTLAEngineModels.LinkedPartition
        let scenario = CheckRequest<Model.Machine>("delayedRefusal", configuration: .init(
            observations: [0, 0, 0, 0, 0], offsets: [0, 1, 2, 3, 3, 4], labels: [0, 0, 0, 0], targets: [2, 3, 3, 2]),
            checking: Set(Model.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(scenario, declaration: "LinkedPartition", id: "engine-linked-partition")
    }

    @Test("TLC agrees on the first minimum witness across parallel named loops", .enabled(if: pinnedTLCIsInstalled))
    func witnessSelection() throws {
        // With stutter excluded, the second edge outranks the first and ties the third.
        try compareTemporalJudgeWithTLC(id: "engine-witness-selection", configuration: .init(
            offsets: [0, 3], targets: [1, 1, 1], labels: [2, 1, 1], strong: [false], takes: [true, true, true],
            enabled: [true], target: 2, expected: 2, expectedLoop: [1], expectedEdges: [2]))
    }
}
