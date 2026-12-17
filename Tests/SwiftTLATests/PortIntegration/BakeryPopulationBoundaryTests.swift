import Foundation
import PortTestScope
import SwiftTLA
import Testing
import UpstreamParity
import UpstreamPorts

@Suite(PublishedPortsScope())
struct BakeryPopulationBoundaryTests {
    private typealias Machine = BakeryModel.Machine
    private static let zero = Machine.ValidationScenario.run("ZeroProcess",
        configuration: .init(processCount: 0, maximumNatural: 0), checking: [.MutualExclusion, .TypeOK, .Inv],
        deadlock: nil, behavior: .initialAndNext)
    private static let invariantNames: Set<String> = ["MutualExclusion", "TypeOK", "Inv"]

    @Test("Zero Bakery processes produce one empty snapshot and only the terminal stutter")
    func zeroPopulationNative() throws {
        let scenario = Self.zero
        let starts = try scenario.initialMachines()
        try #require(starts.count == 1)
        var machine = starts[0]
        let before = machine.snapshot
        let projected = try machine.formalProjection(of: before)
        #expect(Set(projected.entries.map(\.token.description)) == ["pc", "num", "flag", "unchecked", "max", "nxt"])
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
        try machine.send(.Terminating)
        #expect(machine.snapshot == before)

        let absentMember = BakeryModel.Action.outside(process: 1)
        #expect(try !machine.isEnabled(absentMember))
        #expect(try machine.successors(for: absentMember).isEmpty)
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(absentMember) }
        #expect(machine.snapshot == before)
    }

    @Test("One Bakery process retains its member, weak fairness and ordered process labels")
    func onePopulationNative() throws {
        let scenario = BakeryChecks.oneProcess
        let starts = try scenario.initialMachines()
        #expect(starts.count == 84)
        let graph = try scenario.explore(maximumStates: 128, stateComparison: .exact)
        #expect(graph.initialStates == Set(starts.map(\.snapshot)))
        #expect(graph.transitions.count == 84)
        let projectionSource = try #require(starts.first)
        var counts: [String: Int] = [:]
        for edges in graph.transitions.values {
            for edge in edges {
                let call = try projectionSource.formalCall(for: edge.action)
                #expect(call.arguments == [.int(1)])
                counts[call.name, default: 0] += 1
            }
        }
        // Inv excludes self-wait. The eight other positions admit 84 starts.
        // Retry and completion add distinct outcomes in e1/e3/e4/exit. e2 either retries or completes.
        #expect(counts == ["ncs": 16, "e1": 32, "e2": 8, "e3": 20, "e4": 16, "w1": 4, "cs": 8, "exit": 48])

        let counter = try #require(TLAStateProjection.Token(validating: "pc"))
        let outsideStarts = try starts.filter {
            try $0.formalProjection(of: $0.snapshot).value(for: counter) == .function([.int(1): .string("ncs")])
        }
        #expect(outsideStarts.count == 16)
        var entry = try #require(outsideStarts.first)
        let fairness = try entry.fairnessConditions()
        let obligation = try #require(fairness.first)
        #expect(fairness.count == 1 && !obligation.isStrong)
        #expect(!obligation.matches(.outside(process: 1)))
        #expect(obligation.matches(.beginChoosing(process: 1)))
        #expect(!obligation.matches(.beginChoosing(process: 2)))

        let before = entry.snapshot
        let outside = BakeryModel.Action.outside(process: 1)
        #expect(try entry.enabledActions() == [outside])
        try entry.send(outside)
        let successors = try #require(graph.transitions[before])
        #expect(successors.map(\.action) == [outside])
        #expect(successors.map(\.target) == [entry.snapshot])
        #expect(try entry.formalProjection(of: entry.snapshot).value(for: counter) == .function([.int(1): .string("e1")]))
    }

    @Test("Bakery's e3 start uses the stored maximum for completion", arguments: [0, 1])
    func midProcessTicketUsesStoredMaximum(maximum: Int) throws {
        func fields(of machine: Machine) throws -> [String: TLAValue] {
            let projection = try machine.formalProjection(of: machine.snapshot)
            return Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
        }

        let entry: [String: TLAValue] = [
            "pc": .function([.int(1): .string("e3")]),
            "num": .function([.int(1): .int(0)]),
            "flag": .function([.int(1): .bool(true)]),
            "unchecked": .function([.int(1): .set([])]),
            "max": .function([.int(1): .int(maximum)]),
            "nxt": .function([.int(1): .int(1)]),
        ]
        let starts = try BakeryChecks.oneProcess.initialMachines().filter { try fields(of: $0) == entry }
        try #require(starts.count == 1)
        let start = starts[0]
        let choose = BakeryModel.Action.chooseTicket(process: 1)
        let finish = BakeryModel.Action.finishChoosing(process: 1)
        #expect(try start.isEnabled(choose))
        #expect(try !start.isEnabled(finish))

        let successors = try start.successors(for: choose)
        var pendingOne = entry
        pendingOne["num"] = .function([.int(1): .int(1)])
        var completed = pendingOne
        completed["pc"] = .function([.int(1): .string("e4")])
        let expected = maximum == 0 ? [entry, pendingOne, completed] : [entry, pendingOne]
        let actual = try successors.map { try fields(of: $0) }
        #expect(actual.count == expected.count)
        #expect(expected.allSatisfy { actual.contains($0) })

        let pendingZero = try #require(successors.first { $0.snapshot == start.snapshot })
        #expect(try pendingZero.isEnabled(choose))
        #expect(try !pendingZero.isEnabled(finish))
        let readyToFinish = try successors.filter { try $0.isEnabled(finish) }
        #expect(readyToFinish.count == (maximum == 0 ? 1 : 0))
    }

    @Test("Pinned TLC matches complete configured Bakery graphs for zero and one process",
          .enabled(if: pinnedTLCIsInstalled), arguments: [0, 1])
    func configuredPopulationMatchesTLC(population: Int) throws {
        let scenario = population == 0 ? Self.zero : BakeryChecks.oneProcess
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
        let expected = population == 0 ? (states: 1, edges: 1) : (states: 84, edges: 152)
        try #require(report.initialStates == expected.states && report.states == expected.states && report.edges == expected.edges)
        try #require(Set(report.properties.keys) == Self.invariantNames && report.properties.values.allSatisfy { $0 == .satisfied })
        print("Semantic probe · \(testID) · TLC=exact · starts=\(report.initialStates) states=\(report.states) edges=\(report.edges)")
    }
}
