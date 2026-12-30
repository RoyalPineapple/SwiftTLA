@testable import SwiftTLA
import Testing

struct MultipleStartTests {
    @Test func singleStartsKeepTheirOrderAndShareAnIdentityTable() throws {
        let machines = try StartingLimit.initialMachines(configuration: .init(end: 2))
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 3)
        #expect(graph.initialStates == Set(machines.map(\.snapshot)))
        #expect(Array(graph.states.prefix(machines.count)) == machines.map(\.snapshot))
        #expect(graph.initialStates.count == 2)
        #expect(graph.stateCount == 3 && graph.edgeCount == 2)
        for machine in machines {
            let selected = try ReachabilityGraph(initialMachines: [machine], maximumStates: 3)
            let values = selected.states.map(\.value)
            #expect(values == Array(machine.value...2))
        }
    }

    @Test func linkedStartsKeepEveryCombinationAndAllTheirDeliveries() throws {
        let machines = try _CheckedSubject<StartingDesk>.initialMachines()
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 15)
        #expect(graph.initialStates.count == 6)
        #expect(Array(graph.states.prefix(6)) == machines.map(\.snapshot))
        // Six empty starts, then three possible values of heard at each of
        // press, delivery to the bell and delivery of its reply.
        #expect(graph.stateCount == 15 && graph.edgeCount == 9)
        for machine in machines {
            let top = try machine._systemModel()
            let native = try ReachabilityGraph(initialMachines: [machine], maximumStates: 4)
            #expect(native.initialStates == [machine.snapshot])
            #expect(native.stateCount == (top.sent == 0 ? 4 : 1))
            var labels: [String] = []
            try native.forEachEdge { _, action, _ in
                labels.append(try machine.formalCall(for: action).name)
            }
            #expect(labels == (top.sent == 0 ? ["press", "deliver_self__send_bell", "deliver_bell_outputs"] : []))
        }
    }

    @Test func aQueuedSnapshotIsNotAnEmptyMailboxStart() throws {
        let machines = try _CheckedSubject<StartingDesk>.initialMachines()
        let sent = try #require(try machines.flatMap { try $0.successors() }.first?.machine)
        #expect(machines.allSatisfy { $0.snapshot.queues.allSatisfy(\.pending.isEmpty) })
        #expect(sent.snapshot.queues.map(\.pending.count).reduce(0, +) == 1)
        let graph = try ReachabilityGraph(initialMachines: machines + [sent], maximumStates: 15)
        #expect(graph.initialStates.count == 7)
        #expect(graph.initialStates.contains(sent.snapshot))
        let deliveries = try graph.actions(leaving: sent.snapshot).map { try sent.formalCall(for: $0).name }
        #expect(deliveries == ["deliver_self__send_bell"])
        let reply = try #require(graph.transitions[sent.snapshot]?.first?.target)
        #expect(reply.queues.map(\.pending.count).reduce(0, +) == 1)
        #expect(reply.queues != sent.snapshot.queues)
        let answers = try graph.actions(leaving: reply).map { try sent.formalCall(for: $0).name }
        #expect(answers == ["deliver_bell_outputs"])
        let empty = try #require(graph.transitions[reply]?.first?.target)
        #expect(empty.queues.allSatisfy { $0.pending.isEmpty })
        #expect(graph.actions(leaving: empty).isEmpty)
    }

    @Test func differentConfigurationsCannotShareTheSameStateKey() throws {
        let one = try StartingLimit.initialMachines(configuration: .init(end: 1))
        let two = try StartingLimit.initialMachines(configuration: .init(end: 2))
        #expect(throws: ExplorationError.configurationMismatch) {
            _ = try ReachabilityGraph(initialMachines: one + two, maximumStates: 10)
        }
    }
}
