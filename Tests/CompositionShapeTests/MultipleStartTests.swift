@testable import SwiftTLA
import Testing

struct MultipleStartTests {
    @Test func singleStartsKeepTheirOrderAndShareAnIdentityTable() throws {
        let machines = try StartingLimit.Machine.initialMachines(configuration: .init(end: 2))
        let side = try #require(try LinkedGraphObservation.single(machines))
        let values = try side.starts.map { start in
            let top = try #require(start.values.first?.base as? LinkedKeyed<StartingLimit>)
            return top.value.value
        }
        #expect(values == machines.map(\.state.value))
        let run = try ComposedCheck(side, budget: 10)
        #expect(run.stored.count == 3)
        #expect(run.edges == 2)
        #expect(run.parents.filter { $0 == 0 }.count == 2)
    }

    @Test func linkedStartsKeepEveryCombinationAndAllTheirDeliveries() throws {
        let machines = try StartingDesk.Machine.initialMachines()
        let side = try #require(try StartingDesk.Machine._linkedObservation(machines))
        let starts = side.starts.map { ShapeGraph.observe(composed: side.composition.formal($0)) }
        let expected = try machines.map { ShapeGraph.observe(swift: try $0.formalProjection(of: $0.snapshot)) }
        #expect(starts == expected)
        #expect(Set(side.starts).count == 6)
        let run = try ComposedCheck(side, budget: 100)
        let native = try CompiledShape(StartingDesk.Machine.self, "StartingDesk").graph(nil)
        let graph = ShapeGraph(states: run.stored.map { ShapeGraph.observe(composed: side.composition.formal($0)) },
            starts: Set(run.exploredGraph.initial.map { $0 - 1 }), edges: run.stored.indices.flatMap { source in
                (run.exploredGraph.offsets[source]..<run.exploredGraph.offsets[source + 1]).map {
                    (source, run.exploredGraph.targets[$0] - 1)
                }
            })
        #expect(graph.isIsomorphic(to: native))
    }

    @Test func aQueuedSnapshotIsNotAnEmptyMailboxStart() throws {
        let machines = try StartingDesk.Machine.initialMachines()
        let sent = try #require(try machines.flatMap { try $0.successors() }.first?.machine)
        #expect(throws: ComposedRefusal.self) {
            _ = try StartingDesk.Machine._linkedObservation(machines + [sent])
        }
    }

    @Test func differentConfigurationsCannotShareTheSameStateKey() throws {
        let one = try StartingLimit.Machine.initialMachines(configuration: .init(end: 1))
        let two = try StartingLimit.Machine.initialMachines(configuration: .init(end: 2))
        #expect(throws: ExplorationError.configurationMismatch) {
            _ = try LinkedGraphObservation.single(one + two)
        }
    }
}
