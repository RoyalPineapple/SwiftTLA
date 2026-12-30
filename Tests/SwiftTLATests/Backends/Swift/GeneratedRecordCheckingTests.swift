import Testing
import SwiftTLA

struct GeneratedRecordCheckingTests {
    @Test("record-state checking preserves distinct choices and reached failures")
    func replaysCompleteGraph() throws {
        let machines = try GeneratedSwiftRecord.initialMachines()
        let initial = try #require(machines.first)
        #expect(machines.count == 1)
        let successors = try initial.successors().map(\.machine)
        #expect(successors.map { $0.packet.count }.sorted() == [1, 1, 2, 2])
        #expect(Set(successors.map { [$0.packet.count, $0.localPacket[0]!.count] }).count == 4)
        #expect(Set(successors.map(\.snapshot)).count == 4)
        for count in [1, 2] {
            let sameCount = successors.filter { $0.packet.count == count }
            #expect(Set(sameCount.map { $0.localPacket[0]!.count }) == [1, 2])
        }
        let changedHistory = GeneratedSwiftRecord(packet: initial.packet,
            previousCount: initial.previousCount,
            history: [GeneratedSwiftRecord.Packet(count: 9, ready: false)], archive: initial.archive, lookup: initial.lookup,
            localPacket: initial.localPacket)
        let changedArchive = GeneratedSwiftRecord(packet: initial.packet,
            previousCount: initial.previousCount, history: initial.history,
            archive: [GeneratedSwiftRecord.Packet(count: 9, ready: false), .init(count: 1, ready: false)], lookup: initial.lookup,
            localPacket: initial.localPacket)
        let sameState = GeneratedSwiftRecord(packet: initial.packet,
            previousCount: initial.previousCount, history: initial.history,
            archive: [.init(count: 1, ready: false), .init(count: 0, ready: false)], lookup: initial.lookup,
            localPacket: initial.localPacket)
        let reordered = try GeneratedSwiftRecord(validating: sameState)
        #expect(initial == reordered)
        for changed in [changedHistory, changedArchive] {
            #expect(sameState != changed)
            #expect(Set([initial, reordered, changed, changed]).count == 2)
        }
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 5)
        #expect(graph.initialStates == [initial.snapshot])
        #expect(graph.transitions.count == 5)
        #expect(graph.transitions.keys.map { $0.packet.count }.sorted() == [0, 1, 1, 2, 2])
        #expect(Set(graph.safetyViolations.keys.map { $0.packet.count }) == [2])
        #expect(graph.deadlockedStates.isEmpty)

        for (source, edges) in graph.transitions {
            var machine = initial
            for step in try graph.trace(to: source).dropFirst() {
                let options = try machine.successors(for: #require(step.action))
                let expected = try initial.formalProjection(of: step.state)
                machine = try #require(try options.first { try initial.formalProjection(of: $0.snapshot) == expected })
            }
            #expect(try machine.formalProjection(of: machine.snapshot) == initial.formalProjection(of: source))
            #expect(try Set(machine.enabledActions()) == Set(edges.map(\.action)))
            for edge in edges {
                let expected = try initial.formalProjection(of: edge.target)
                #expect(try machine.successors(for: edge.action).contains {
                    try initial.formalProjection(of: $0.snapshot) == expected
                })
            }
        }

        var streamedCounts: [Int] = []
        let summary = try CheckerRun.run(initialMachines: machines, maximumStates: 5,
            checking: .init(properties: [.Bounded], checkDeadlock: false), stopOnViolation: false) { event in
            if case .state(_, let snapshot, _, _, _) = event {
                streamedCounts.append(snapshot.packet.count)
            }
        }
        #expect(summary.states == 5)
        #expect(streamedCounts.sorted() == [0, 1, 1, 2, 2])
        #expect(summary.violatedInvariants == [.Bounded])

        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: machines, maximumStates: 1)
        }
    }
}
