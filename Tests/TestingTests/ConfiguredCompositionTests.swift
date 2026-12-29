@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// Settings of a model with a process, beside each kind of member it can hold.
struct ConfiguredCompositionTests {
    /// Every reachable machine, each rebuilt from its snapshot before it moves again.
    private static func explore<Spec: SystemSpecification>(
        _ starts: [SystemMachine<Spec>], limit: Int = 200, visit: (SystemMachine<Spec>) throws -> Void
    ) throws -> (states: Int, edges: Int) {
        typealias Machine = SystemMachine<Spec>
        try #require(starts.count == 1)
        var pending = starts
        var seen = Set(starts.map(\.snapshot))
        var edges = 0
        while let machine = pending.popLast() {
            try visit(machine)
            let stored = try machine._systemStored(machine._systemModel())
            #expect(stored.snapshot == machine.snapshot)
            let restored = Machine(snapshot: machine.snapshot)
            let moves = try machine.successors().map(\.machine)
            let again = try restored.successors().map(\.machine.snapshot)
            #expect(again == moves.map(\.snapshot))
            edges += moves.count
            for next in moves where seen.insert(next.snapshot).inserted {
                try #require(seen.count <= limit)
                pending.append(next)
            }
        }
        return (seen.count, edges)
    }

    private func journal<Spec: SystemSpecification>(_ machine: SystemMachine<Spec>, _ role: String) throws
        -> BenchmarkProtocolJournal {
        let index = try #require(Spec.members.firstIndex { $0.role == role })
        return try machine.snapshot.members[index].machine(as: BenchmarkProtocolJournal.self)
    }

    @Test("Two constructed services keep their own settings through every restore")
    func twoServices() async throws {
        let settings = ConfiguredTwinWriter.Configuration(shallow: 1, deep: 2)
        let size = try Self.explore(ConfiguredTwinWriter.Interleaving.initialMachines(configuration: settings)) { machine in
            let model = try machine._systemModel()
            #expect(model.shallow == 1 && model.deep == 2 && model.receiptsMatch)
            let near = try journal(machine, "near"), far = try journal(machine, "far")
            #expect(near.configuration.depth == 1 && far.configuration.depth == 2)
            #expect(near.length <= far.length)
        }
        // Send, serve and return for each call. The second send is in the turn that
        // stores the first receipt, and one more turn stores the second.
        #expect(size == (8, 7))
        let report = try await #check(ConfiguredTwinWriter.self, configuration: .init(shallow: 1, deep: 2))
        #expect(report.claims["receiptsMatch"] == .held)
        #expect(report.claims["completed"] == .reached)
    }

    @Test("Nested configured processes interleave without sharing settings or services")
    func nested() async throws {
        let settings = ConfiguredNestedWriters.Configuration(depth: 2)
        let size = try Self.explore(ConfiguredNestedWriters.Interleaving.initialMachines(configuration: settings)) { machine in
            let model = try machine._systemModel()
            #expect(model.settingsStayApart)
            #expect([0, 2].contains(model.left.first) && [0, 3].contains(model.right.first))
        }
        // Each writer alone is a chain of eight states and seven steps.
        #expect(size == (8 * 8, 2 * 7 * 8))
        let report = try await #check(ConfiguredNestedWriters.self, configuration: .init(depth: 2))
        #expect(report.claims["settingsStayApart"] == .held)
        #expect(report.claims["bothFinished"] == .reached)
    }

    @Test("A process, its handler and its owned member read one setting", arguments: [1, 3])
    func ownStateAndHandler(factor: Int) throws {
        let settings = ConfiguredMeterProcess.Configuration(factor: factor)
        var retained: Set<TLAValue> = []
        let size = try Self.explore(ConfiguredMeterProcess.Interleaving.initialMachines(configuration: settings)) { (machine: ConfiguredMeterProcess.Interleaving) in
            let model = try machine._systemModel()
            #expect(model.factor == factor && model.eventComesFirst)
            #expect(machine.configuration == settings)

            let snapshot = try _heldFormal(ConfiguredMeterProcess.self, model)
            let fields = Dictionary(uniqueKeysWithValues: snapshot.entries.map { ($0.token.description, $0.value) })
            #expect(fields["answer"] == .int(model.answer))
            #expect(fields["hits"] == .int(model.hits))
            #expect(fields["factor"] == nil && fields["lamp"] == nil && fields["service"] == nil)
            guard case .record(let record) = try machine.exportedRecord() else {
                Issue.record("A holder projects to a record")
                return
            }
            let exported = Dictionary(uniqueKeysWithValues: record.fields.map { ($0.name, $0.value) })
            guard case .record(let local) = model._linkedFormal else {
                Issue.record("The authored value must expose its owned fields")
                return
            }
            #expect(local.value(named: "lamp") == model.lamp._linkedFormal)
            #expect(local.value(named: "service") == nil && local.value(named: "factor") == nil)
            #expect(local.value(named: "position") == exported["position"])
            #expect(model._finished == (model.answer == 3 * factor))
            let position = try #require(fields["pc"])
            #expect(exported["position"] == position)
            #expect(exported["pc"] == nil && local.value(named: "pc") == nil)
            #expect(exported["lamp"] == model.lamp._linkedFormal)
            #expect(exported["service"] != nil && exported["factor"] == nil)
            #expect(exported["answer"] == fields["answer"] && exported["hits"] == fields["hits"])
            for (name, value) in fields where name.hasPrefix("process_") {
                let key = String(name.dropFirst("process_".count))
                guard case .tuple(let values) = value else { continue }
                let expected = values.first ?? TLAValue.constant("None")
                #expect(exported[key] == expected)
                #expect(local.value(named: key) == expected)
                #expect(exported[name] == nil && local.value(named: name) == nil)
                retained.insert(expected)
            }
        }
        let first = ConfiguredMeterProcess(factor: factor)
        let other = ConfiguredMeterProcess(factor: factor + 1)
        #expect(_ownedIdentity(first) != _ownedIdentity(other))
        #expect(try _heldFormal(ConfiguredMeterProcess.self, first) == _heldFormal(ConfiguredMeterProcess.self, other))
        #expect(retained.contains(.constant("None")))
        #expect(retained.contains(.int(2 * factor)))
        // Send, serve, take the event, take the return, resume.
        #expect(size == (6, 5))
    }

    @Test("The ordinary check completes a configured process with a handler")
    func checkedHandler() async throws {
        let report = try await #check(ConfiguredMeterProcess.self, configuration: .init(factor: 3))
        #expect(report.claims["eventComesFirst"] == .held)
        #expect(report.claims["completed"] == .reached)
        #expect(report.witnesses["completed"]?.steps.count == 6)
    }

    /// The own machine lists its candidate inputs before the whole model is loaded. A trap there ends
    /// the process, so this runs in one of its own.
    @Test("Linked copies interleave with a configured process and follow the limit")
    func copies() async {
        await #expect(processExitsWith: .success) {
            let starts = try ConfiguredLinkedCopies.Interleaving.initialMachines(configuration: .init(limit: 1), copies: ["lamps": 2])
            let size = try ConfiguredCompositionTests.explore(starts) { machine in
                let model = try machine._systemModel()
                #expect(model.limit == 1 && model.withinLimit)
            }
            // The writer is a chain of eight phases. An input waits while the process can run: at the
            // start, after the first return and after the second. In the other five phases either id can
            // be added. After the first send each phase has no lamp or one of two.
            #expect(size == (1 + 7 * 3, 1 + 6 * 3 + 5 * 2))
        }
    }

    @Test("The running machine finishes with its own settings")
    func live() async throws {
        let machine = try ConfiguredTwinWriter.Interleaving.makeMachine(configuration: .init(shallow: 1, deep: 2))
        let actor = try await ConfiguredTwinWriter.Interleaving.Actor(machine: machine, handler: nil)
        try await actor.settle()
        let model = try await actor.model
        #expect(model.shallow == 1 && model.deep == 2)
        #expect(model.farReceipt == 3 && model.nearReceipt == 2)
    }
}
