@testable import SwiftTLA
import Testing

struct MultipleStartTests {
    @Test func singleStartsKeepTheirOrderAndShareAnIdentityTable() throws {
        let machines = try StartingLimit.Machine.initialMachines(configuration: .init(end: 2))
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 3)
        #expect(graph.initialStates == Set(machines.map(\.snapshot)))
        #expect(Array(graph.states.prefix(machines.count)) == machines.map(\.snapshot))
        #expect(graph.initialStates.count == 2)
        #expect(graph.stateCount == 3 && graph.edgeCount == 2)
        for machine in machines {
            let model = try machine._systemModel()
            let composition = try #require(LinkedComposition(composing: model, inputs: [StartingLimit._linkedInput(.advance)]))
            let explored = try composition.explore(maximumStates: 3)
            let values = try explored.states.map { state in
                let top = try #require(state.values.first?.base as? LinkedKeyed<StartingLimit>)
                return top.value.value
            }
            #expect(values == Array(machine.state.value...2))
        }
    }

    @Test func linkedStartsKeepEveryCombinationAndAllTheirDeliveries() throws {
        let machines = try StartingDesk.Machine.initialMachines()
        let graph = try ReachabilityGraph(initialMachines: machines, maximumStates: 15)
        #expect(graph.initialStates.count == 6)
        #expect(Array(graph.states.prefix(6)) == machines.map(\.snapshot))
        // Six empty starts, then three possible values of heard at each of
        // press, delivery to the bell and delivery of its reply.
        #expect(graph.stateCount == 15 && graph.edgeCount == 9)
        for machine in machines {
            let top = try machine._systemModel()
            let composition = try #require(LinkedComposition(composing: top, inputs: [StartingDesk._linkedInput(.press)]))
            let linked = try composition.explore(maximumStates: 4)
            let start = try #require(linked.starts.first)
            let expected = ShapeGraph.observe(swift: try machine.formalProjection(of: machine.snapshot))
            #expect(ShapeGraph.observe(composed: composition.formal(linked.states[start])) == expected)
            let native = try ReachabilityGraph(initialMachines: [machine], maximumStates: 4)
            let snapshots = native.states
            let states = try snapshots.map { ShapeGraph.observe(swift: try native.formalProjection(of: $0)) }
            var edges: [(Int, Int)] = []
            var labels: [String] = []
            try native.forEachEdge { source, action, target in
                edges.append((try #require(snapshots.firstIndex(of: source)), try #require(snapshots.firstIndex(of: target))))
                labels.append(try machine.formalCall(for: action).name)
            }
            let typed = ShapeGraph(states: states, starts: [0], edges: edges)
            #expect(linked.observed(in: composition).isIsomorphic(to: typed))
            // The export names the receiver and its handler. SystemMachine
            // names each physical wire by its sender and effect.
            let authored = linked.edges.map(\.step)
            #expect(authored == (top.sent == 0 ? ["press", "bell_receive", "bellSaid"] : []))
            #expect(labels == (top.sent == 0 ? ["press", "deliver_self__send_bell", "deliver_bell_outputs"] : []))
        }
    }

    @Test func aQueuedSnapshotIsNotAnEmptyMailboxStart() throws {
        let machines = try StartingDesk.Machine.initialMachines()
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
        let one = try StartingLimit.Machine.initialMachines(configuration: .init(end: 1))
        let two = try StartingLimit.Machine.initialMachines(configuration: .init(end: 2))
        #expect(throws: ExplorationError.configurationMismatch) {
            _ = try ReachabilityGraph(initialMachines: one + two, maximumStates: 10)
        }
    }
}
