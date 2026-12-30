@testable import CheckFixtures
@testable import SwiftTLA
import Testing

struct LinkedRestorationContractTests {
    @Test func generatedLeafAndCompositeHaveCompiledSwiftIdentities() throws {
        let leaf = try #require(FiniteChime._compiledSwiftDigest)
        let composite = try #require(_CheckedSubject<CountRelay>._compiledSwiftDigest)
        for digest in [leaf, composite] {
            #expect(digest.utf8.count == 64)
            #expect(digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) })
        }
        #expect(leaf != composite)
    }

    @Test func restoringAReachedChimePreservesBothBranchesWithoutReplayingItsOutput() throws {
        let start = try FiniteChime(configuredWith: .init())
        let steps = try start.inputBindings(for: .ring)
        try #require(steps.count == 2)
        #expect(Set(steps.map(\.member.debug)) == [0, 1])

        let roots = try _CheckedSubject<FiniteDoorbell>.initialMachines()
        let root = try #require(roots.first)
        let nodes = try root.topology(roots.map(\.snapshot), selection: [], prefix: "")
        let node = try #require(nodes.first)
        let children = try LinkedSearch()
        var keys: [SystemMemberState] = []
        let graph = try discoverMember(start, node: node, children: children, limit: 5, keys: &keys)
        try #require(keys.count == 5)
        let projections = try keys.map(children.archiveKey)
        let relation = try graph.partition(budget: 100)
        let archive = try LinkedArchive(keys: projections, graph: graph, relation: relation)
        let scope = try LinkedScope(node: node, machine: start, children: children, limit: 5)
        let data = try scope.encode(archive)
        let table = try scope.restore(data, node: node, children: children)
        #expect(table.ordered == keys)
        var stale = projections
        stale[1] = try TLAStateProjection(validating: [])
        let invalid = try LinkedArchive(keys: stale, graph: graph, relation: relation)
        let bad = try scope.encode(invalid)
        #expect(throws: LinkedPlanError.self) { _ = try scope.restore(bad, node: node, children: children) }

        for step in steps {
            #expect(step.member.count == 1)
            try requireCounted(step.requests, value: 1)
            let cleared = try step.member._systemStep()
            #expect(cleared.requests.isEmpty)
            #expect(cleared.member.snapshot == step.member.snapshot)

            let projection = try step.member.formalProjection(of: step.member.snapshot)
            let index = try #require(projections.firstIndex(of: projection))
            let restored = try table.ordered[index].machine(as: FiniteChime.self)
            #expect(restored.snapshot == step.member.snapshot)
            let restoredProjection = try restored.formalProjection(of: restored.snapshot)
            #expect(restoredProjection == projection)
            let restoredEffects = try restored._systemStep()
            #expect(restoredEffects.requests.isEmpty)

            let next = try restored.inputBindings(for: .ring)
            try #require(next.count == 2)
            #expect(Set(next.map(\.member.debug)) == [0, 1])
            for successor in next {
                #expect(successor.member.count == 2)
                try requireCounted(successor.requests, value: 2)
                let blocked = try successor.member.inputBindings(for: .ring)
                #expect(blocked.isEmpty)
            }
        }
        #expect(start.count == 0)
        #expect(start.debug == 0)
    }

    private func requireCounted(_ requests: [TransitionEffectObservation], value: Int) throws {
        try #require(requests.count == 1)
        let output = try #require(requests.first)
        #expect(output.baseName == "counted")
        let typed = try output.value(as: FiniteChime.Output.self)
        #expect(typed == .counted(value: value))
        let fields = try output.arguments.map { try $0.formalValue }
        #expect(fields == [.int(value)])
    }
}
