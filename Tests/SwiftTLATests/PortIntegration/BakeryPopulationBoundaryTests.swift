import Foundation
import PortRegistry
import PortTestScope
import SwiftTLA
import Testing
import UpstreamParity
import UpstreamPorts

@Suite(PublishedPortsScope())
struct BakeryPopulationBoundaryTests {
    private typealias Machine = BakeryModel
    private static let zero = CheckRequest<Machine>("ZeroProcess",
        configuration: .init(processCount: 0, maximumNatural: 0), checking: [.MutualExclusion, .TypeOK, .Inv],
        deadlock: nil)
    private static let invariantNames: Set<String> = ["MutualExclusion", "TypeOK", "Inv"]

    @Test("Zero Bakery processes produce one empty snapshot and only the terminal stutter")
    func zeroPopulationNative() throws {
        let scenario = Self.zero
        let starts = try scenario.initialMachines()
        try #require(starts.count == 1)
        var machine = starts[0]
        let before = machine.snapshot
        let projected = try machine.formalProjection(of: before)
        #expect(Set(projected.entries.map(\.token.description)) == ["position", "num", "flag", "unchecked", "max", "nxt"])
        #expect(projected.entries.allSatisfy { $0.value == .function([:]) })
        #expect(try machine.fairnessConditions().isEmpty)
        #expect(try machine.actionCandidates() == [.Terminating])
        #expect(try machine.enabledActions() == [.Terminating])
        #expect(try machine.formalCall(for: .Terminating) == FormalActionCall(name: "Terminating", arguments: []))

        let graph = try scenario.explore(maximumStates: 2, stateComparison: .exact)
        #expect(graph.initialStates == [before])
        #expect(Set(graph.transitions.keys) == [before])
        let edges = try #require(graph.transitions[before])
        #expect(edges.map(\.action) == [.Terminating])
        #expect(edges.map(\.target) == [before])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(
            reason: "\(BakeryModel.Action.Terminating) is a step inside the model, not an input")) { try machine.send(.Terminating) }
        #expect(machine.snapshot == before)
        try machine.step(.Terminating)
        #expect(machine.snapshot == before)

        let absentMember = BakeryModel.Action.outside(process: 1)
        #expect(try !machine.isEnabled(absentMember))
        #expect(try machine.successors(for: absentMember).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(
            reason: "\(absentMember) is a step inside the model, not an input")) { try machine.send(absentMember) }
        #expect(machine.snapshot == before)
    }

    @Test("One Bakery process retains its member, weak fairness and ordered process labels")
    func onePopulationNative() throws {
        let scenario = BakeryChecks.oneProcess.request
        let starts = try scenario.initialMachines()
        #expect(starts.count == 1)
        let graph = try scenario.explore(maximumStates: 128, stateComparison: .exact)
        #expect(graph.initialStates == Set(starts.map(\.snapshot)))
        #expect(graph.transitions.count == 12)
        let projectionSource = try #require(starts.first)
        var counts: [String: Int] = [:]
        for edges in graph.transitions.values {
            for edge in edges {
                let call = try projectionSource.formalCall(for: edge.action)
                #expect(call.arguments == [.int(1)])
                counts[call.name, default: 0] += 1
            }
        }
        // From Init, one baker reaches 12 states. Retry and completion add distinct outcomes in e1/e3/e4/exit;
        // e2 has no peer to scan, so it only completes. Hand-derived from Bakery.tla's Next.
        #expect(counts == ["ncs": 1, "e1": 4, "e2": 1, "e3": 6, "e4": 4, "w1": 1, "cs": 1, "exit": 6])

        let counter = try #require(TLAStateProjection.Token(validating: "position"))
        var entry = try #require(starts.first)
        #expect(try entry.formalProjection(of: entry.snapshot).value(for: counter) == .function([.int(1): .string("ncs")]))
        let fairness = try entry.fairnessConditions()
        let obligation = try #require(fairness.first)
        #expect(fairness.count == 1 && !obligation.isStrong)
        #expect(!obligation.matches(.outside(process: 1)))
        #expect(obligation.matches(.beginChoosing(process: 1)))
        #expect(!obligation.matches(.beginChoosing(process: 2)))

        let before = entry.snapshot
        let outside = BakeryModel.Action.outside(process: 1)
        #expect(try entry.enabledActions() == [outside])
        try entry.step(outside)
        let successors = try #require(graph.transitions[before])
        #expect(successors.map(\.action) == [outside])
        #expect(successors.map(\.target) == [entry.snapshot])
        #expect(try entry.formalProjection(of: entry.snapshot).value(for: counter) == .function([.int(1): .string("e1")]))
    }

    @Test("Bakery's e3 turn uses the stored maximum for completion")
    func midProcessTicketUsesStoredMaximum() throws {
        func fields(of machine: Machine) throws -> [String: TLAValue] {
            let projection = try machine.formalProjection(of: machine.snapshot)
            return Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
        }
        func successor(of machine: Machine, after action: BakeryModel.Action, enabling next: BakeryModel.Action) throws -> Machine {
            try #require(try machine.successors(for: action).first { try $0.isEnabled(next) })
        }

        // Walk from Init to e3: ncs, then e1 and e2 complete. With no peer, the stored maximum stays 0.
        var start = try #require(try BakeryChecks.oneProcess.request.initialMachines().first)
        let scan = BakeryModel.Action.findMaximum(process: 1)
        let choose = BakeryModel.Action.chooseTicket(process: 1)
        let finish = BakeryModel.Action.finishChoosing(process: 1)
        try start.step(.outside(process: 1))
        start = try successor(of: start, after: .beginChoosing(process: 1), enabling: scan)
        start = try successor(of: start, after: scan, enabling: choose)

        let entry: [String: TLAValue] = [
            "position": .function([.int(1): .string("e3")]),
            "num": .function([.int(1): .int(0)]),
            "flag": .function([.int(1): .bool(true)]),
            "unchecked": .function([.int(1): .set([])]),
            "max": .function([.int(1): .int(0)]),
            "nxt": .function([.int(1): .int(1)]),
        ]
        #expect(try fields(of: start) == entry)
        #expect(try start.isEnabled(choose))
        #expect(try !start.isEnabled(finish))

        let successors = try start.successors(for: choose)
        var pendingOne = entry
        pendingOne["num"] = .function([.int(1): .int(1)])
        var completed = pendingOne
        completed["position"] = .function([.int(1): .string("e4")])
        let expected = [entry, pendingOne, completed]
        let actual = try successors.map { try fields(of: $0) }
        #expect(actual.count == expected.count)
        #expect(expected.allSatisfy { actual.contains($0) })

        let pendingZero = try #require(successors.first { $0.snapshot == start.snapshot })
        #expect(try pendingZero.isEnabled(choose))
        #expect(try !pendingZero.isEnabled(finish))
        #expect(try successors.filter { try $0.isEnabled(finish) }.count == 1)
    }

    @Test("Pinned TLC matches complete configured Bakery graphs for zero and one process",
          .enabled(if: pinnedTLCIsInstalled), arguments: [0, 1])
    func configuredPopulationMatchesTLC(population: Int) throws {
        let scenario = population == 0 ? Self.zero : BakeryChecks.oneProcess.request
        let rendered = try renderCorpusValidation(scenario, root: packageRoot())
        let configuration = try #require(rendered.tlaBundle.root.cfg)
        #expect(configuration.contains("N = \(population)"))
        #expect(configuration.contains("MaxNat = \(population)"))
        #expect(rendered.checkNames == Self.invariantNames)
        #expect(!rendered.checksDeadlock)
        let testID = "bakery-population-\(population)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: testID,
            rendered: rendered, maximumStates: 128, in: directory)
        let expected = population == 0 ? (states: 1, edges: 1) : (states: 12, edges: 24)
        // Both populations use the single ordinary Init, not every state satisfying Inv.
        try #require(report.initialStates == 1)
        try #require(report.states == expected.states)
        try #require(report.edges == expected.edges)
        try #require(Set(report.properties.keys) == Self.invariantNames && report.properties.values.allSatisfy { $0 == .satisfied })
        print("Semantic probe · \(testID) · TLC=exact · starts=\(report.initialStates) states=\(report.states) edges=\(report.edges)")
    }
}
