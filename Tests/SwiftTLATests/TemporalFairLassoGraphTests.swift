import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TemporalFairLassoGraphTests {
    private enum ReplayError: Error, Equatable {
        case missingEdge(source: Int, action: FairnessGraphAction, target: Int)
    }

    @Test("two labeled actions on all two-vertex directed edge sets", arguments: 0..<4)
    func twoVertexFairness(predicateMask: Int) throws {
        // All eight labeled edge slots can be present or absent. Vertex zero is the sole root.
        // Four truth sets, two fairness strengths and three claim forms give 6,144 analyses.
        let hits = Set((0..<2).filter { predicateMask & (1 << $0) != 0 })
        for edgeMask in 0..<256 {
            let graph = FairnessTestGraph.twoVertices(edgeMask: edgeMask)
            let start = try graph.initialMachine(at: 0)
            for strong in [false, true] {
                for claim in FairnessGraphClaim.allCases {
                    _ = try compare(graph, claim: claim, hits: hits, start: start,
                        fairness: [(.progress, strong)], "edges \(edgeMask), predicate \(predicateMask), \(claim), strong=\(strong)")
                }
            }
        }
    }

    @Test("an intermittent progress obligation distinguishes weak and strong fairness", arguments: [false, true])
    func intermittentEnabledness(explicitStutters: Bool) throws {
        let graph = FairnessTestGraph.intermittentProgress(explicitStutters: explicitStutters)
        let start = try graph.initialMachine(at: 0)
        let weak = try compare(graph, claim: .eventually, hits: [2], start: start,
            fairness: [(.motion, false), (.progress, false)], "weak with explicit stutters=\(explicitStutters)")
        let strong = try compare(graph, claim: .eventually, hits: [2], start: start,
            fairness: [(.motion, false), (.progress, true)], "strong with explicit stutters=\(explicitStutters)")
        #expect(weak.status == .violated)
        #expect(weak.witness?.cycle == [0, 1, 0])
        #expect(strong.status == .satisfied)

        let withoutMotion = try compare(graph, claim: .eventually, hits: [2], start: start,
            fairness: [(.progress, true)], "the disabled vertex survives strong pruning")
        #expect(withoutMotion.witness?.cycle == [1, 1])
        #expect(withoutMotion.witness?.cycleActions == [explicitStutters ? .progress : nil])
    }

    @Test("strong fairness prunes an escape hub and retains the inner cycle")
    func fairInnerCycleAvoidsEscapeHub() throws {
        let graph = FairnessTestGraph(rows: [
            [.init(action: .progress, target: 3), .init(action: .motion, target: 1)],
            [.init(action: .motion, target: 0), .init(action: .motion, target: 2)],
            [.init(action: .motion, target: 1)],
            []
        ])
        let start = try graph.initialMachine(at: 0)
        let result = try compare(graph, claim: .eventually, hits: [3], start: start,
            fairness: [(.progress, true), (.motion, false)], "the escape is enabled only at the pruned hub")
        let witness = try #require(result.witness)
        #expect(witness.prefix == [0, 1])
        #expect(witness.prefixActions == [.motion])
        #expect(witness.cycle == [1, 2, 1])
        #expect(witness.cycleActions == [.motion, .motion])

        let corrupt = FairLassoWitness(prefix: witness.prefix, cycle: witness.cycle,
            prefixActions: witness.prefixActions, cycleActions: [.motion, .progress])
        #expect(throws: ReplayError.missingEdge(source: 2, action: .progress, target: 1)) {
            try replay(corrupt, in: graph, from: start, "the closing endpoint pair does not establish its label")
        }
    }

    @Test("one fair closed walk can use two cycles that meet at a shared vertex")
    func fairWalkCanRevisitItsRoot() throws {
        // Each two-edge cycle takes only one of the actions enabled at vertex zero. Strong
        // fairness for both actions requires a repeated walk through both cycles.
        let graph = FairnessTestGraph(rows: [
            [.init(action: .progress, target: 1), .init(action: .motion, target: 2)],
            [.init(action: .progress, target: 0)],
            [.init(action: .motion, target: 0)]
        ])
        let result = try compare(graph, claim: .eventually, hits: [], start: graph.initialMachine(at: 0),
            fairness: [(.progress, true), (.motion, true)], "both scopes are enabled at each return to zero")
        let witness = try #require(result.witness)
        #expect(Set(witness.cycle) == [0, 1, 2])
        #expect(witness.cycle.dropLast().filter { $0 == 0 }.count >= 2)
    }

    @Test("explicit and implicit stutter can close a fair lasso without taking the fair action", arguments: [false, true])
    func stutterClosesCycle(explicit: Bool) throws {
        let graph = FairnessTestGraph(rows: [explicit ? [.init(action: .progress, target: 0)] : []])
        let start = try graph.initialMachine(at: 0)
        let result = try compare(graph, claim: .eventually, hits: [], start: start,
            fairness: [(.progress, true)], "single vertex with explicit stutter=\(explicit)")
        #expect(result.witness?.cycleActions == [explicit ? .progress : nil])

        let externallyEnabled = try compare(graph, claim: .eventually, hits: [], start: start,
            fairness: [(.progress, true)], admittedEnabledness: [.progress: [0]], "enabled before edge filtering")
        #expect(externallyEnabled.status == .vacuous)
    }

    private func compare(
        _ graph: FairnessTestGraph, claim: FairnessGraphClaim, hits: Set<Int>, start: EdgeListWalk.Machine,
        fairness: [FairnessGraphRule], admittedEnabledness: [FairnessGraphAction: Set<Int>]? = nil, _ comment: Comment
    ) throws -> TemporalAnalysis<Int, FairnessGraphAction?> {
        let initial = start.state.node - 1
        let expected = graph.admitsViolation(of: claim, hits: hits, start: initial, fairness: fairness,
            admittedEnabledness: admittedEnabledness)
        let production = try graph.checker(fairness: fairness, admittedEnabledness: admittedEnabledness)
            .analyze(claim.condition(hits: hits), initialStates: [initial], renderScope: { $0.rawValue })
        let inhabited = graph.admitsViolation(of: .eventually, hits: [], start: initial, fairness: fairness,
            admittedEnabledness: admittedEnabledness)
        #expect(production.status == (expected ? .violated : inhabited ? .satisfied : .vacuous), comment)
        #expect((production.witness != nil) == expected, comment)
        for rule in fairness {
            for state in graph.rows.indices {
                let enabled = admittedEnabledness?[rule.scope]?.contains(state) ?? graph.isEnabled(rule.scope, at: state)
                #expect(production.enabledActions[rule.scope.rawValue]?[state] == enabled, comment)
            }
        }
        if let witness = production.witness {
            try replay(witness, in: graph, from: start, comment)
            let recurrent = witness.cycle.dropLast()
            switch claim {
            case .eventually:
                #expect(!witness.prefix.contains(where: hits.contains) && !recurrent.contains(where: hits.contains), comment)
            case .alwaysEventually:
                #expect(!recurrent.contains(where: hits.contains), comment)
            case .eventuallyAlways:
                #expect(recurrent.contains { !hits.contains($0) }, comment)
            }

            let steps = zip(zip(witness.cycle, witness.cycle.dropFirst()), witness.cycleActions)
            for rule in fairness {
                let taken = steps.contains { pair, action in action == rule.scope && pair.0 != pair.1 }
                let sawEnabled = recurrent.contains {
                    admittedEnabledness?[rule.scope]?.contains($0) ?? graph.isEnabled(rule.scope, at: $0)
                }
                let sawDisabled = recurrent.contains {
                    !(admittedEnabledness?[rule.scope]?.contains($0) ?? graph.isEnabled(rule.scope, at: $0))
                }
                #expect(taken || (rule.isStrong ? !sawEnabled : sawDisabled), comment)
            }
        }
        return production
    }

    private func replay(
        _ witness: FairLassoWitness<Int, FairnessGraphAction?>, in graph: FairnessTestGraph,
        from start: EdgeListWalk.Machine, _ comment: Comment
    ) throws {
        let slots: [EdgeListWalk.Action] = [.followEdge1, .followEdge2, .followEdge3, .followEdge4]
        var machine = start
        func walk(_ states: [Int], actions: [FairnessGraphAction?]) throws {
            try #require(states.first == machine.state.node - 1, comment)
            try #require(states.count == actions.count + 1, comment)
            for (destination, action) in zip(states.dropFirst(), actions) {
                let source = machine.state.node - 1
                try #require(graph.rows.indices.contains(source), comment)
                if let action {
                    guard let slot = graph.rows[source].firstIndex(where: { $0.action == action && $0.target == destination }) else {
                        throw ReplayError.missingEdge(source: source, action: action, target: destination)
                    }
                    try #require(slots.indices.contains(slot), comment)
                    try machine.send(slots[slot])
                } else {
                    #expect(destination == source, comment)
                }
                try #require(machine.state.node == destination + 1, comment)
            }
        }

        try #require(!witness.cycleActions.isEmpty, comment)
        try walk(witness.prefix, actions: witness.prefixActions)
        let entrance = machine.snapshot
        try walk(witness.cycle, actions: witness.cycleActions)
        #expect(machine.snapshot == entrance, comment)
    }
}
