import Testing
import SwiftTLA
import Foundation
@testable import UpstreamParity

struct NativeGraphExportTests {
    @Test("canonical lookup resolves snapshot hash collisions by complete state")
    func resolvesSnapshotHashCollisions() throws {
        let first = CollidingExportSnapshot(value: 1)
        let second = CollidingExportSnapshot(value: 2)
        let missing = CollidingExportSnapshot(value: 3)
        let firstKey = CanonicalStateKey(canonicalEncoding: "state:[value=integer:1]")
        let secondKey = CanonicalStateKey(canonicalEncoding: "state:[value=integer:2]")
        let missingKey = CanonicalStateKey(canonicalEncoding: "state:[value=integer:3]")
        var index = NativeCanonicalKeyIndex<CollidingExportSnapshot>()
        index.insert(first, key: firstKey)
        index.insert(second, key: secondKey)
        try index.finalize(sortedKeys: [firstKey, secondKey])
        #expect(try index.idForKnownSnapshot(first, projecting: { firstKey }) == 0)
        #expect(try index.idForKnownSnapshot(second, projecting: { secondKey }) == 1)
        #expect(try index.key(for: first, projecting: { firstKey }) == firstKey)
        #expect(try index.key(for: second, projecting: { secondKey }) == secondKey)
        #expect(throws: CanonicalGraphError.missingNativeSnapshot) {
            try index.key(for: missing, projecting: { missingKey })
        }
    }

    @Test("native projection preserves the complete two-state labeled cycle")
    func preservesCompleteLabeledCycle() throws {
        let native = try ReachabilityGraph(initialMachines: CyclicExportModel.Machine.initialMachines(), maximumStates: 2)
        let zero = CanonicalState(bindings: ["value": .integer(0)])
        let one = CanonicalState(bindings: ["value": .integer(1)])
        let expected = try CanonicalGraph(initialStates: [zero], states: [zero, one], edges: [
            .init(source: zero.key, action: "advance", target: one.key),
            .init(source: one.key, action: "advance", target: zero.key)
        ])
        #expect(try CanonicalGraph(native) == expected)
    }

    @Test("distinct parameterized actions retain their labels when they share a target")
    func retainsParameterizedLabelsForSharedTarget() throws {
        let native = try ReachabilityGraph(
            initialMachines: SharedTargetParameterizedModel.Machine.initialMachines(), maximumStates: 2)
        let zero = CanonicalState(bindings: ["value": .integer(0)])
        let one = CanonicalState(bindings: ["value": .integer(1)])
        let expected = try CanonicalGraph(initialStates: [zero], states: [zero, one], edges: [
            .init(source: zero.key, action: "openDoor(0)", target: one.key),
            .init(source: zero.key, action: "openDoor(1)", target: one.key),
            .init(source: one.key, action: "openDoor(0)", target: one.key),
            .init(source: one.key, action: "openDoor(1)", target: one.key)
        ])
        #expect(try CanonicalGraph(native) == expected)
    }

    @Test("native export retains all reachability targets and a shortest witness without truncation")
    func exportsPositiveOutcomes() throws {
        let graph = try ReachabilityGraph(initialMachines: ReachabilityExportModel.Machine.initialMachines(), maximumStates: 3)
        let native = try NativeModelRun(graph, rendered: checkedFixture(ReachabilityExportModel.Machine.self, in: "NativeGraphExportFixtures.swift"))
        #expect(native.graph.graph.states.count == 3)
        #expect(native.graph.graph.edges.count == 2)
        #expect(native.reachabilityTargets["Positive"]?.count == 2)
        #expect(native.reachabilityTargets["BeyondLimit"] == [])
        #expect(native.checks.properties["BeyondLimit"] == .unreachable)
        guard case .reached(let witness) = native.checks.properties["Positive"] else {
            Issue.record("Missing positive witness")
            return
        }
        #expect(witness.steps.count == 2)
        try native.validateReachabilityWitness(witness, for: "Positive")
        let last = try #require(graph.transitions.keys.first { $0.state.value == 2 })
        let alternate = GraphTrace(id: "alternate", steps: try graph.trace(to: last).map {
            .init(state: try CanonicalState(graph.formalProjection(of: $0.state)).key,
                action: try $0.action.map { try graph.formalCall(for: $0).description })
        })
        try native.validateReachabilityWitness(alternate, for: "Positive")
    }

    @Test("positive reachability requires matching native result coverage")
    func rejectsUnreportedReachability() throws {
        let native = try ReachabilityGraph(initialMachines: CyclicExportModel.Machine.initialMachines(), maximumStates: 2)
        let original = try checkedFixture(CyclicExportModel.Machine.self, in: "NativeGraphExportFixtures.swift")
        let exported = try NativeModelRun(native, rendered: original)
        let file = projectURL("Tests/ParityTests/NativeGraphExportFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let changed = source.replacingOccurrences(of: "struct CyclicExportModel {", with: """
            struct CyclicExportModel {
                @Reachable var ReachGoal: Bool { true }
            """)
        let rendered = try CheckedGraphSpecification(source: changed, file: file.path, declaration: "CyclicExportModel")
        try #require(rendered.checkNames == original.checkNames.union(["ReachGoal"]))
        try #require(rendered.reachabilityNames == ["ReachGoal"])
        #expect(throws: EvidenceFormatError.invalidField(record: rendered.tlaBundle.root.name,
            field: "native check coverage")) {
            try NativeModelRun(rendered: rendered, graph: exported.graph, checks: exported.checks)
        }
    }

    @Test("native lasso export retains named transitions and their rendered names")
    func retainsNamedCycleTransitions() throws {
        let native = try ReachabilityGraph(initialMachines: CyclicExportModel.Machine.initialMachines(), maximumStates: 2)
        let model = try checkedFixture(CyclicExportModel.Machine.self, in: "NativeGraphExportFixtures.swift")
        let namedCase = try fixtureCase(testReferencePin(), renderedActions: [
            RenderedAction(sourceName: "advance", arguments: [], renderedName: "ConcreteAdvance")
        ])
        let exported = try NativeModelRun(native, rendered: model, for: namedCase)
        let trace = try counterexample(exported.checks.properties["ReachesTwo"])
        let start = try #require(trace.cycleStartIndex)
        #expect(trace.steps[start].state == trace.steps.last?.state)
        #expect(trace.steps.dropFirst(start + 1).allSatisfy { $0.action == "ConcreteAdvance" })
        #expect(exported.graph.isComplete)
    }

    @Test("native export retains every property verdict when safety and temporal checks fail together")
    func retainsAllNativeChecks() throws {
        let rendered = try checkedFixture(FailingExportModel.Machine.self, in: "NativeGraphExportFixtures.swift")
        for initial in try FailingExportModel.Machine.initialMachines() {
            let native = try ReachabilityGraph(initialMachines: [initial], maximumStates: 3)
            let exported = try NativeModelRun(native, rendered: rendered, checkingDeadlock: true)
            let defaultChecks = try NativeModelRun(native, rendered: rendered)
            #expect(defaultChecks.checks == exported.checks)
            #expect(defaultChecks.graph == exported.graph)
            #expect(exported.graph.isComplete)
            #expect(try exported.graph.graph == CanonicalGraph(native))
            #expect(Set(exported.checks.properties.keys) == ["BelowTwo", "BelowThree", "ReachesThree"])
            #expect(exported.checks.properties["BelowThree"] == .satisfied)
            #expect(!exported.checks.allSatisfied)
            _ = try counterexample(exported.checks.deadlock)
            let temporal = try counterexample(exported.checks.properties["ReachesThree"])
            #expect(temporal.cycleStartIndex != nil)
            if initial.state.value == 0 {
                #expect(exported.checks.properties["BelowTwo"] == .satisfied)
                #expect(temporal.steps.map(\.action) == [nil, nil])
            } else {
                let trace = try counterexample(exported.checks.properties["BelowTwo"])
                #expect(trace.steps.map(\.action) == [nil, "advance"])
                let values = trace.steps.map { exported.graph.graph.states[$0.state]?.bindings["value"] }
                #expect(values == [.integer(1), .integer(2)])
                let namedCase = try fixtureCase(testReferencePin(), renderedActions: [
                    RenderedAction(sourceName: "advance", arguments: [], renderedName: "ConcreteAdvance")
                ])
                let named = try NativeModelRun(native, rendered: rendered, checkingDeadlock: true, for: namedCase)
                #expect(try counterexample(named.checks.properties["BelowTwo"]).steps.map(\.action) == [nil, "ConcreteAdvance"])
                #expect(Set(named.graph.graph.edges.map(\.action)) == ["ConcreteAdvance"])
            }
        }
    }

    @Test("export requires the native temporal results to cover the resolved declarations")
    func rejectsMismatchedDeclarations() throws {
        let native = try ReachabilityGraph(initialMachines: CyclicExportModel.Machine.initialMachines(), maximumStates: 2)
        let other = try checkedFixture(FailingExportModel.Machine.self, in: "NativeGraphExportFixtures.swift")
        #expect(throws: EvidenceFormatError.self) {
            try NativeModelRun(native, rendered: other)
        }
    }

    private func counterexample(_ result: PropertyResult?) throws -> GraphTrace {
        guard case .violated(let trace) = result else {
            throw EvidenceFormatError.invalidField(record: "test", field: "missing counterexample")
        }
        return trace
    }
}

private struct CollidingExportSnapshot: Hashable, Sendable {
    let value: Int

    func hash(into hasher: inout Hasher) {
        hasher.combine(0)
    }
}
