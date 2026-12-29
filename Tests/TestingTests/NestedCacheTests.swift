@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct NestedCacheTests {
    private typealias Machine = ThreeLevels.Interleaving
    private typealias Edge = LinkedOwnershipEvidenceTests.Edge

    private func projectedEdges(_ graph: ReachabilityGraph<Machine>, using plan: LinkedSearch) throws -> Set<Edge> {
        var result: Set<Edge> = []
        for (source, edges) in graph.transitions {
            let start = try plan.key(source)
            for edge in edges {
                result.insert(Edge(start: start, call: edge.action, end: try plan.key(edge.target)))
            }
        }
        return result
    }

    @Test("Rebuilding a missing chime with unchanged behavior lets the relay reuse its validated partition")
    func unchangedChildBoundary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let selection = try ClaimSelection<Machine>(model: "ThreeLevels", selection: [])
        let request = CheckRequest<Machine>("ThreeLevels", checking: selection.checked, deadlock: nil)
        let starts = try Machine.initialMachines()
        let root = try #require(starts.first)
        let limit = 1_000_000
        let concrete = try TurnReceipt.recording(for: Machine.self) {
            try request.checkReport(initial: starts, maximumStates: limit)
        }
        guard case .exhausted(let full) = concrete.outcome else {
            Issue.record("The concrete ThreeLevels search must exhaust")
            return
        }
        let reference = try SwiftTLATesting.CheckReport(model: request.name, search: concrete, describedBy: root, claims: selection)
        #expect(full.states.count == 16)
        #expect(reference.outcome == .held)
        #expect(reference.claims["noExtraAnswer"] == .held)
        #expect(reference.claims["relay.chime.withinLimit"] == .held)
        #expect(reference.claims["replied"] == .reached)
        let goal = try #require(selection.checked.first { ClaimSelection<Machine>.name($0) == "replied" })

        let cold = try request.linkedSearch(initial: starts, maximumStates: limit, storage: storage)
        try #require(cold.roles.map(\.name) == ["relay.chime", "relay"])
        #expect(cold.analyses == 2 && cold.discoveryStates == 12)
        let published = cold.roles.compactMap(\.reduction)
        try #require(published.count == 2)
        #expect(published.allSatisfy { $0.built && $0.partitioned && !$0.loaded })
        let handles = published.compactMap(\.handle)
        try #require(Set(handles).count == 2)
        let behaviors = published.compactMap(\.behavior)
        try #require(behaviors.count == 2)
        for (summary, handle) in zip(published, handles) {
            let data = try Data(contentsOf: directory.appendingPathComponent(handle))
            #expect(summary.bytes == data.count && summary.bytes > 0)
        }

        let warm = try request.linkedSearch(initial: starts, maximumStates: limit, storage: storage)
        #expect(warm.analyses == 0 && warm.discoveryStates == 0)
        let cached = warm.roles.compactMap(\.reduction)
        #expect(cached.allSatisfy { $0.loaded && !$0.built && !$0.partitioned })

        // Leave the relay entry in place. Its dependency is the chime's validated behavior.
        let leaf = directory.appendingPathComponent(handles[0])
        try FileManager.default.removeItem(at: leaf)
        let repaired = try request.linkedSearch(initial: starts, maximumStates: limit, storage: storage)
        #expect(repaired.analyses == 1 && repaired.discoveryStates == 5)
        let recovered = repaired.roles.compactMap(\.reduction)
        try #require(recovered.count == 2)
        #expect(recovered[0].built && recovered[0].partitioned && !recovered[0].loaded)
        #expect(recovered[1].loaded && !recovered[1].built && !recovered[1].partitioned)
        #expect(FileManager.default.fileExists(atPath: leaf.path))

        for plan in [cold, warm, repaired] {
            #expect(plan.roles.map(\.name) == ["relay.chime", "relay"])
            #expect(plan.roles.map(\.states) == [5, 7])
            #expect(plan.roles.map(\.classes) == [3, 4])
            #expect(plan.roles.last?.dependencies == ["relay.chime"])
            let summaries = plan.roles.compactMap(\.reduction)
            #expect(summaries.compactMap(\.handle) == handles)
            #expect(summaries.compactMap(\.behavior) == behaviors)
            let search = try TurnReceipt.recording(for: Machine.self) {
                try request.checkReport(initial: starts, maximumStates: limit, plan: plan)
            }
            guard case .exhausted(let graph) = search.outcome else {
                Issue.record("The projected ThreeLevels search must exhaust")
                return
            }
            #expect(graph.states.count == 6)
            let initial = try Set(full.initialStates.map(plan.key))
            let states = try Set(full.states.map(plan.key))
            let edges = try projectedEdges(full, using: plan)
            let actualStarts = try Set(graph.initialStates.map(plan.key))
            let actualStates = try Set(graph.states.map(plan.key))
            let actualEdges = try projectedEdges(graph, using: plan)
            #expect(actualStarts == initial)
            #expect(actualStates == states)
            #expect(actualEdges == edges)

            let report = try SwiftTLATesting.CheckReport(model: request.name, search: search, describedBy: root, claims: selection)
            #expect(report.outcome == .held)
            #expect(report.claims == reference.claims)
            let witness = try #require(report.witnesses["replied"])
            #expect(witness == reference.witnesses["replied"])
            let turns = witness.steps.compactMap(\.turn)
            #expect(turns.count == 6)
            let senders = turns.flatMap(\.events.delivered).map(\.sender)
            #expect(senders == ["self", "relay", "relay.chime", "relay"])
            try request.verifyLinkedWitness(on: root, property: goal, turns: turns)
        }
    }
}
