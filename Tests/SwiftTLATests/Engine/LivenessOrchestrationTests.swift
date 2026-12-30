@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct LivenessOrchestrationTests {
    @Test("The first leg to the trigger cannot stand in for the required response-free continuation")
    func requiresSecondLeg() throws {
        for allowDetour in [false, true] {
            let alternative: [GraphEdge<Int, Int>] = allowDetour ? [GraphEdge(source: 1, action: 2, target: 3)] : []
            let judge = TemporalGraphAdapter<Int, Int, Int>(states: [0, 1, 2, 3], transitions: [
                0: [.init(source: 0, action: 1, target: 1)],
                1: [.init(source: 1, action: 1, target: 2)] + alternative,
                2: [.init(source: 2, action: 1, target: 3)]
            ], fairness: [(1, false)], matches: { $0 == $1 },
                actionOrder: { $0 < $1 }, stateOrder: { $0 < $1 })
            let answer = try judge.analyze(.leadsTo({ $0 == 1 && $1 == 1 }, { $0 == 2 && $1 == 2 }),
                initialStates: [0], renderScope: { String($0) })
            if allowDetour {
                let trace = try #require(answer.witness)
                #expect(answer.status == .violated)
                #expect(trace.prefix == [0, 1, 3])
                #expect(trace.prefixActions == [1, 2])
                #expect(trace.cycle == [3, 3])
                #expect(trace.cycleActions == [nil])
            } else {
                #expect(answer.status == .satisfied)
                #expect(answer.witness == nil)
            }
        }
    }

    @Test("TLC agrees on recursive reduction and selection between two roots of the same fair cycle", .enabled(if: pinnedTLCIsInstalled))
    func checksSearchControlsWithTLC() throws {
        typealias Search = SwiftTLAEngineModels.FairLoopSearchSelfCheck
        let search = CheckRequest<_CheckedSubject<Search>>("loopRetry", configuration: .init(
            offsets: [0, 1, 2, 2], targets: [2, 1], strong: [true], takes: [false, false],
            enabled: [false, true, false]), checking: Set(_CheckedSubject<Search>.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(search, declaration: "SelfChecks/FairLoopSearchSelfCheck", id: "loop-retry",
            importing: ["EngineGraphs", "TarjanSplitter", "GroupJudge", "FairLoopSearch"])
        // Stuttering loses the promise at either root. Only root 1 has a zero-move prefix.
        try compareTemporalJudgeWithTLC(id: "lasso-candidate-control", configuration: .init(
            offsets: [0, 1, 2], targets: [2, 1], labels: [1, 2], strong: [false], takes: [true, true],
            enabled: [true, true], target: 3, expected: 2, expectedLoop: [2, 1], expectedEdges: [1, 2]))
    }
}

/// The composed judge now supplies all three verdict, search and tie-breaking probes.
func compareTemporalJudgeWithTLC(
    id: String, configuration: _CheckedSubject<SwiftTLAEngineModels.TemporalJudgeSelfCheck>.Configuration
) throws {
    typealias Search = _CheckedSubject<SwiftTLAEngineModels.TemporalJudgeSelfCheck>
    let scenario = CheckRequest<Search>("temporalJudge", configuration: configuration,
        checking: Set(Search.claimSwiftNames.keys), deadlock: nil)
    try compareEngineWithTLC(scenario, declaration: "SelfChecks/TemporalJudgeSelfCheck", id: id,
        maximumStates: 5_000, importing: ["EngineGraphs", "TemporalClaims", "PathSearch", "TarjanSplitter",
            "GroupJudge", "FairLoopSearch", "FairCycleSearch", "LassoSearch", "TemporalJudge"], captureFailures: false)
}
