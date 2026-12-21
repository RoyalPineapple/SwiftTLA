import Foundation
@testable import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import UpstreamParity
import Testing

struct LinkedBoundaryTests {
    typealias Machine = BoundaryRequester.Machine

    @Test("The receiver returns both batches for each destination before routing")
    func alternatives() throws {
        let child = try BoundaryResponder.Machine.makeMachine()
        let outcomes = try child._systemSteps(for: .ask)
        #expect(outcomes.count == 4)
        for bit in 0...1 {
            let matching = outcomes.filter { $0.member.state.unused == bit }
            let batches = try matching.map { try $0.requests.map { try $0.value(as: BoundaryAnswer.self) } }
            #expect(Set(batches) == [[.answer(number: 1)], [.answer(number: 2)]])
        }
    }

    struct Edge: Hashable {
        let source: SystemSnapshot
        let action: Machine.Action
        let target: SystemSnapshot
    }

    @Test("Every projected start, labelled edge and goal is present in both directions")
    func correspondence() throws {
        let initial = try Machine.initialMachines()
        let request = CheckRequest<Machine>("BoundaryRequester", checking: Set(Machine.Property.allCases), deadlock: nil)
        let plan = try request.linkedSearch(initial: initial, maximumStates: 1_000_000)
        #expect(plan.roles.first?.states == 2)
        #expect(plan.roles.first?.classes == 1)
        #expect(plan.roles.first?.edges == 8)
        let concrete = try request.checkReport(maximumStates: 1_000)
        let reduced = try request.checkReport(initial: initial, maximumStates: 1_000_000, plan: plan)
        guard case .exhausted(let full) = concrete.outcome, case .exhausted(let small) = reduced.outcome else {
            Issue.record("Both searches must finish")
            return
        }
        #expect(full.states.count == 10)
        #expect(small.states.count == 6)
        func project(_ graph: ReachabilityGraph<Machine>) throws -> Set<Edge> {
            var result: Set<Edge> = []
            for (source, edges) in graph.transitions {
                for edge in edges {
                    result.insert(Edge(source: try plan.key(source), action: edge.action, target: try plan.key(edge.target)))
                }
            }
            return result
        }
        #expect(try Set(full.initialStates.map(plan.key)) == Set(small.initialStates.map(plan.key)))
        #expect(try project(full) == project(small))
        #expect(try project(small).count == 5)
        #expect(concrete.propertyResults[.received]?.observed == .satisfied)
        #expect(reduced.propertyResults[.received]?.observed == .satisfied)
    }

    @Test("The comparison writer stores a class and keeps the concrete scheduler and refusal probes")
    func export() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("LinkedBoundaryFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: url, encoding: .utf8), file: url.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "BoundaryRequester" })
        let concrete = try model.exported()
        let reduced = try model.comparisonExport(for: Machine.self)
        #expect(reduced.tla != concrete.tla)
        #expect(reduced.tla.contains("Linked state outside validated relation"))
        #expect(reduced.tla.contains("NoQueueOverfill"))
        #expect(reduced.tla.contains("NoUnacceptedMessage"))
        #expect(reduced.tla.contains("WF_vars(peer_receive)"))
        #expect(reduced.configuration == concrete.configuration)
    }
}
