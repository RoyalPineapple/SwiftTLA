@_spi(Checking) import SwiftTLA
import Testing

struct PublicDispatchAgreementTests {
    private typealias Choice = DispatchChoiceMatrix

    @Test("A recorded action consumes its exact typed argument list, including arity zero")
    func recordedArity() throws {
        let start = try Choice.Machine.makeMachine(.init(mode: 3))
        for action in [Choice.Action.choose, .chooseExplicitly(branch: 1)] {
            let call = try start.formalCall(for: action)
            let selected = try start._recordedAction(call)
            #expect(selected == action)
            let extra = FormalActionCall(name: call.name, arguments: call.arguments + [.int(2)])
            #expect(try start._recordedAction(extra) == nil)
        }
        let call = try start.formalCall(for: .chooseExplicitly(branch: 1))
        #expect(try start._recordedAction(.init(name: call.name)) == nil)
        #expect(throws: ExplorationError.configurationMismatch) {
            try start._recordedAction(.init(name: call.name, arguments: [.bool(true)]))
        }
    }

    @Test("An authored payload resolves one choice without changing what the unrestricted action can yield",
          arguments: [0, 1, 2, 3])
    func explicitSelection(mode: Int) throws {
        let entry = try Choice.Machine.makeMachine(.init(mode: mode))
        let before = entry.snapshot
        #expect(entry.state == .init(mode: mode, receipt: 0, unchanged: 17))

        // The two branches read the same entry state. Mode 2 makes their complete results equal.
        let first = mode > 0 ? [6] : []
        let second = mode >= 2 ? [mode == 2 ? 6 : 8] : []
        let either = Array(Set(first + second)).sorted()
        let outcomes: [(action: Choice.Action, receipts: [Int])] = [
            (.choose, either), (.chooseExplicitly(branch: 1), first),
            (.chooseExplicitly(branch: 2), second), (.chooseExplicitly(branch: 3), [])
        ]
        let expectedEnabled = Set(outcomes.filter { !$0.receipts.isEmpty }.map(\.action))
        #expect(try Set(entry.enabledActions()) == expectedEnabled)

        var permitted: [Choice.Action: [Choice.Machine.Snapshot]] = [:]
        for (action, receipts) in outcomes {
            var visited: [Choice.Machine] = []
            var yields: [NativeBranchYield] = []
            try entry.visitOutcomes(for: action) { outcome in
                guard case .step(let move) = outcome else { return true }
                yields.append(try #require(move.branch))
                visited.append(move.successor)
                return true
            }
            let found = !visited.isEmpty
            let expected = receipts.map { Choice.State(mode: mode, receipt: $0, unchanged: 17) }
            #expect(found == !expected.isEmpty)
            #expect(try entry.successors(for: action).map(\.state).sorted { $0.receipt < $1.receipt } == expected)
            let snapshots = try entry.successors(for: action).map(\.snapshot)
            permitted[action] = snapshots
            #expect(Set(visited.map(\.snapshot)) == Set(snapshots))
            #expect(try entry.isEnabled(action) == !expected.isEmpty)

            if action == .choose {
                #expect(yields.count == first.count + second.count)
                #expect(visited.map { $0.state.receipt } == first + second)
            }

            var app = entry
            switch snapshots.count {
            case 0:
                #expect { try app.send(action) } throws: { isRefusal($0) }
                #expect(app.snapshot == before)
            case 1:
                try app.send(action)
                #expect(app.snapshot == snapshots[0])
            default:
                // An application's run takes one of the outcomes the check took; a check's own step takes none.
                try app.send(action)
                #expect(snapshots.contains(app.snapshot))
                var stepped = entry
                #expect(throws: GeneratedMachineError.ambiguousAction) { try stepped._step(action) }
                #expect(stepped.snapshot == before)
                try stepped.step(action)
                #expect(snapshots.contains(stepped.snapshot))
            }
        }

        // Matching a checker snapshot alone does not dispatch the unresolved action.
        for snapshot in permitted[.choose, default: []] {
            let alternative = try entry.successor(for: .choose, matching: snapshot)
            #expect(alternative?.snapshot == snapshot)
        }
        let explicit = permitted[.chooseExplicitly(branch: 1), default: []]
            + permitted[.chooseExplicitly(branch: 2), default: []]
        #expect(Set(explicit) == Set(permitted[.choose, default: []]))
        if mode == 3 {
            let secondTarget = try #require(permitted[.chooseExplicitly(branch: 2)]?.first)
            let wrongSelection = try entry.successor(for: .chooseExplicitly(branch: 1), matching: secondTarget)
            #expect(wrongSelection == nil)
        }
        #expect(entry.snapshot == before)

        for branch in [1, 2] {
            let call = try entry.formalCall(for: .chooseExplicitly(branch: branch))
            #expect(call == FormalActionCall(name: "chooseExplicitly", arguments: [.int(branch)]))
        }
    }

    @Test("The checked graph keeps different action labels when they reach an equal complete snapshot")
    func labelsSurviveEqualDestinations() throws {
        struct Edge: Hashable {
            let action: Choice.Action
            let receipt: Int
        }

        let starts = try Choice.Machine.initialMachines()
        let graph = try ReachabilityGraph(initialMachines: starts, maximumStates: 8,
            checking: .init(properties: [], checkDeadlock: false, stateComparison: .exact))
        let expectations: [Set<Edge>] = [
            [],
            [.init(action: .choose, receipt: 6), .init(action: .chooseExplicitly(branch: 1), receipt: 6)],
            [.init(action: .choose, receipt: 6), .init(action: .chooseExplicitly(branch: 1), receipt: 6),
             .init(action: .chooseExplicitly(branch: 2), receipt: 6)],
            [.init(action: .choose, receipt: 6), .init(action: .choose, receipt: 8),
             .init(action: .chooseExplicitly(branch: 1), receipt: 6), .init(action: .chooseExplicitly(branch: 2), receipt: 8)]
        ]
        #expect(starts.map(\.state.mode).sorted() == [0, 1, 2, 3])
        #expect(graph.states.count == 8)
        #expect(graph.edgeCount == 10)
        for start in starts {
            let expected = expectations[start.state.mode]
            let actual = graph.transitions[start.snapshot, default: []]
            // Mode 2 has two distinct choices of choose with the same receipt.
            let choices = actual.filter { $0.action == .choose }
            #expect(choices.count == [0, 1, 2, 2][start.state.mode])
            #expect(actual.count == expected.count + (start.state.mode == 2 ? 1 : 0))
            #expect(Set(actual.map { Edge(action: $0.action, receipt: $0.target.state.receipt) }) == expected)
            #expect(actual.allSatisfy { $0.target.state.mode == start.state.mode && $0.target.state.unchanged == 17 })
        }
    }

    @Test("A global-freeze exclusion leaves the same action available to live send")
    func globalFreezeDoesNotAuthorizeOrDisablePublicDispatch() throws {
        typealias Model = DispatchWithFrozenSearch
        let start = try Model.Machine.makeMachine()
        var live = start
        let goal = try #require(try start.successors(for: .recordGoal).first)
        try live.send(.recordGoal)
        #expect(live.snapshot == goal.snapshot)
        #expect(live.state == .init(stage: 1, bins: ["only": 1], unchanged: 17))
        let checked = try live.successors(for: .changeAfterGoal)
        try #require(checked.count == 1)
        let omitted = checked[0].snapshot

        let freeze = try FreezeOnFirstHit<Model.State>([\.bins], whenContaining: 1)
        let scenario = CheckRequest<Model.Machine>("firstOnly", checking: [], deadlock: nil, freezing: freeze)
        let frozen = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        guard case .exhausted(let graph) = frozen.outcome else {
            Issue.record("Expected to exhaust the two retained states")
            return
        }
        #expect(Set(graph.transitions.keys) == [start.snapshot, goal.snapshot])
        #expect(graph.edgeCount == 1)
        #expect(graph.transitions[goal.snapshot, default: []].isEmpty)
        #expect(frozen.coverage.context.traversal?.exclusions.frozenCandidates == 1)
        guard case .insufficient(let reasons) = frozen.coverage.exactExplorationEvidence(requiring: []) else {
            Issue.record("Global freeze must not establish exact completion of the full machine")
            return
        }
        #expect(reasons.contains { reason in
            if case .excludedCandidates(let excluded) = reason { return excluded.frozenCandidates == 1 }
            return false
        })
        #expect(try live.isEnabled(.changeAfterGoal))
        try live.send(.changeAfterGoal)
        #expect(live.snapshot == omitted)
        #expect(live.state == .init(stage: 2, bins: ["only": 2], unchanged: 17))
        #expect(!graph.contains(live.snapshot))

        let ordinary = CheckRequest<Model.Machine>("ordinary", checking: [], deadlock: nil)
        let graphWithoutFreeze = try ordinary.explore(maximumStates: 3)
        #expect(graphWithoutFreeze.transitions[goal.snapshot, default: []].map(\.target) == [live.snapshot])
    }
}
