@testable import SwiftTLA
@testable import SwiftTLAEngineModels
import Testing

struct LivenessOrchestrationTests {
    @Test("The pruning controller visits reduced components before the remaining siblings")
    func visitsReducedComponentsDepthFirst() throws {
        typealias Pruning = SwiftTLA.ComponentPruning
        var machine = try Pruning.Machine.makeMachine(configuration: .init(nodeCount: 3))
        try machine.step(.partitioned(count: 2))
        try machine.step(.advance)
        #expect(machine.state.position == [0])
        try machine.step(.classify(size: 2, verdict: .reducible, remaining: 1))
        #expect(machine.state.phase == .partition)
        #expect(machine.state.requested == 1)
        #expect(!machine.state.accepted)
        try machine.step(.partitioned(count: 1))
        try machine.step(.advance)
        #expect(machine.state.position == [1, 0])
        try machine.step(.classify(size: 1, verdict: .fair, remaining: 0))
        #expect(machine.state.accepted)
        try machine.step(.advance)
        try machine.step(.advance)
        #expect(machine.state.position == [1])
        try machine.step(.classify(size: 1, verdict: .unfair, remaining: 0))
        try machine.step(.advance)
        try machine.step(.advance)
        #expect(machine.state.phase == .done)
        #expect(machine.state.fairCount == 1)
        #expect(machine.state.rejectedCount == 2)
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
    }

    @Test("Every small abstract partition and strict reduction terminates within its node budget")
    func checksPruningClaims() throws {
        typealias Pruning = SwiftTLA.ComponentPruning
        let config = Pruning.Configuration(nodeCount: 3)
        let report = try Pruning.Machine.ValidationScenario.run("pruning", configuration: config,
            checking: Set(Pruning.Machine.Property.allCases)).checkReport(maximumStates: 20_000)
        guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); return }
        #expect(reached.temporalResults[.terminates]?.status == .satisfied)
    }

    @Test("The lasso control asks each permitted root and prefix in nested-loop order")
    func requestsCandidatePaths() throws {
        typealias Control = SwiftTLA.LassoCandidateControl
        let sizes = [2, 0, 1]
        for requiresPrefix in [false, true] {
            var machine = try Control.Machine.makeMachine(configuration: .init(componentSizes: sizes, initialCount: 2,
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
            let report = try Control.Machine.ValidationScenario.run("candidates", configuration: .init(componentSizes: [1, 1],
                initialCount: 1, requiresPrefix: required, requiredPrefixCount: 1),
                checking: Set(Control.Machine.Property.allCases)).checkReport(maximumStates: 10_000)
            guard case .exhausted(let reached) = report.outcome else { Issue.record("\(report)"); continue }
            #expect(reached.temporalResults[.terminates]?.status == .satisfied)
        }
    }

    @Test("TLC agrees on the SCC and lasso orchestration graphs", .enabled(if: pinnedTLCIsInstalled))
    func checksSearchControlsWithTLC() throws {
        typealias Pruning = SwiftTLAEngineModels.ComponentPruning
        typealias Control = SwiftTLAEngineModels.LassoCandidateControl
        let pruning = Pruning.Machine.ValidationScenario.run("componentPruning", configuration: .init(nodeCount: 2),
            checking: Set(Pruning.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(pruning, declaration: "ComponentPruning", id: "component-pruning")
        let candidates = Control.Machine.ValidationScenario.run("lassoCandidates", configuration: .init(componentSizes: [1],
            initialCount: 1, requiresPrefix: true, requiredPrefixCount: 1),
            checking: Set(Control.Machine.Property.allCases), deadlock: nil)
        try compareEngineWithTLC(candidates, declaration: "LassoCandidateControl", id: "lasso-candidate-control")
    }
}
