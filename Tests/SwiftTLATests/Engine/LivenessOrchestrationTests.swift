@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct LivenessOrchestrationTests {
    @Test("The lasso control skips a root only when no prefix reaches it or its shortest prefix is longer than the best")
    func skipsOnlyRootsThatCannotWin() throws {
        typealias Control = SwiftTLA.LassoCandidateControl
        var machine = try Control.Machine.makeMachine(configuration: .init(componentSizes: [3], stateCount: 4,
            initialCount: 1, requiresPrefix: false, requiredPrefixCount: 0))
        try machine.step(.advanceRoot)
        // Before any candidate, only a root no prefix reaches may be skipped.
        #expect(throws: (any Error).self) { try machine.step(.skipRoot(shortest: 3, best: 0)) }
        try machine.step(.skipRoot(shortest: 0, best: 0))
        try machine.step(.advanceRoot)
        try machine.step(.answerCycle(found: true))
        try machine.step(.answerPrefix(found: true))
        try machine.step(.advancePrefix)
        try machine.step(.advanceRoot)
        // With a candidate whose prefix has two states, a tie or a shorter prefix still asks; a longer one skips.
        #expect(throws: (any Error).self) { try machine.step(.skipRoot(shortest: 2, best: 2)) }
        #expect(throws: (any Error).self) { try machine.step(.skipRoot(shortest: 1, best: 2)) }
        try machine.step(.skipRoot(shortest: 3, best: 2))
        try machine.step(.advanceRoot)
        try machine.step(.advanceRoot)
        #expect(machine.state.phase == .done)
        #expect(machine.state.skippedRoots == 2)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("The lasso control asks each permitted root and prefix in nested-loop order")
    func requestsCandidatePaths() throws {
        typealias Control = SwiftTLA.LassoCandidateControl
        let sizes = [2, 0, 1]
        for requiresPrefix in [false, true] {
            var machine = try Control.Machine.makeMachine(configuration: .init(componentSizes: sizes, stateCount: 2, initialCount: 2,
                requiresPrefix: requiresPrefix, requiredPrefixCount: 2))
            var roots: [[Int]] = []
            var candidates: [[Int]] = []
            while machine.state.phase != .done {
                let state = machine.state
                let position = [state.component, state.root, state.initial, state.required]
                switch state.phase {
                case .advanceRoot: try machine.step(.advanceRoot)
                case .cycle:
                    roots.append([state.component, state.root])
                    try machine.step(.answerCycle(found: state.component != 0 || state.root != 0))
                case .directPrefix, .prefixToRequired:
                    try machine.step(.answerPrefix(found: state.initial == 0 || state.required == 1))
                    if machine.state.producedCandidate { candidates.append(position) }
                case .continuation:
                    try machine.step(.answerContinuation(found: state.required == 1 || state.component == 2))
                    if machine.state.producedCandidate { candidates.append(position) }
                case .advancePrefix: try machine.step(.advancePrefix)
                case .done: break
                }
                #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
            }
            var expected: [[Int]] = []
            for component in sizes.indices {
                for root in 0..<sizes[component] where component != 0 || root != 0 {
                    for initial in 0..<2 {
                        for required in 0..<(requiresPrefix ? 2 : 1) where initial == 0 || required == 1 {
                            if !requiresPrefix || required == 1 || component == 2 {
                                expected.append([component, root, initial, required])
                            }
                        }
                    }
                }
            }
            #expect(roots == [[0, 0], [0, 1], [2, 0]])
            #expect(candidates == expected)
            #expect(machine.state.candidateCount == expected.count)
        }
    }

    @Test("Every small candidate observation sequence terminates without missing a root")
    func checksCandidateClaims() throws {
        typealias Control = SwiftTLA.LassoCandidateControl
        for required in [false, true] {
            let report = try CheckRequest<Control.Machine>("candidates", configuration: .init(componentSizes: [1, 1], stateCount: 2,
                initialCount: 1, requiresPrefix: required, requiredPrefixCount: 1),
                checking: Set(Control.Machine.Property.allCases)).checkReport(maximumStates: 10_000)
            guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); continue }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied)
        }
    }

    @Test("TLC agrees on recursive reduction and lasso orchestration", .enabled(if: pinnedTLCIsInstalled))
    func checksSearchControlsWithTLC() throws {
        typealias Search = SwiftTLAEngineModels.FairLoopSearchSelfCheck
        typealias Control = SwiftTLAEngineModels.LassoCandidateControl
        let search = CheckRequest<Search.Machine>("loopRetry", configuration: .init(
            offsets: [0, 1, 2, 2], targets: [2, 1], strong: [true], takes: [false, false],
            enabled: [false, true, false]), checking: Set(Search.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(search, declaration: "SelfChecks/FairLoopSearchSelfCheck", id: "loop-retry",
            importing: ["EngineGraphs", "TarjanSplitter", "GroupJudge", "FairLoopSearch"])
        let candidates = CheckRequest<Control.Machine>("lassoCandidates", configuration: .init(componentSizes: [1], stateCount: 2,
            initialCount: 1, requiresPrefix: true, requiredPrefixCount: 1),
            checking: Set(Control.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(candidates, declaration: "LassoCandidateControl", id: "lasso-candidate-control")
    }
}
