@testable import CheckFixtures
import Foundation
@testable import SwiftTLA
import Testing

/// The concrete Swift graph and the independent TLC graph must match the same
/// finite FIFO partial order, including when both callers use the same operation.
struct StoreNativeGraphTests {
    private struct Observation {
        let answered: [Bool]
        let accepted: [Bool]

        init(_ answered: [Bool], _ accepted: [Bool]) {
            self.answered = answered
            self.accepted = accepted
        }
    }

    private struct Phase: Equatable {
        let callers: [String]
        var winner: Int?
        var progress = [0, 0]

        var identical: Bool { callers == ["first", "second"] }
        var operations: [String] { identical ? ["reserve", "reserve"] : ["reserve", "remove"] }

        var state: String {
            if identical {
                return "winner=\(winner.map { callers[$0] } ?? "none"),first=\(progress[0]),second=\(progress[1])"
            }
            return "first=\(winner.map { operations[$0] } ?? "none"),reserve=\(progress[0]),remove=\(progress[1])"
        }

        func index(_ address: LinkedReturnAddress) throws -> Int {
            let client = try #require(callers.firstIndex(of: address.caller))
            #expect(address.path == [callers[client]])
            #expect(address.operation == operations[client])
            #expect(address.process == (operations[client] == "reserve" ? "buy" : "reportDamage"))
            #expect(address.site == 0 && !address.retired)
            return client
        }

        mutating func record(_ event: String, client: Int) throws -> String {
            let index = try #require(["enqueue", "serve", "return", "resume"].firstIndex(of: event))
            try #require(progress[client] == index)
            if winner == nil { winner = client }
            progress[client] += 1
            return event + "." + operations[client] + (identical ? "." + callers[client] : "")
        }

        func check(_ snapshot: SystemSnapshot, _ observation: Observation) throws {
            let inventory = try #require(snapshot.members.compactMap { $0.base as? Inventory.Machine }.first)
            #expect(inventory.state.available == progress.allSatisfy { $0 < 2 })
            #expect(observation.answered == progress.map { $0 == 4 })
            #expect(observation.accepted == callers.indices.map { progress[$0] == 4 && winner == $0 })
            let messages = snapshot.queues.flatMap { $0 }
            #expect(messages.count == progress.filter { $0 == 1 || $0 == 2 }.count)
            for message in messages {
                let client = try index(#require(message.address))
                if message.baseName.hasPrefix("_return_") {
                    #expect(progress[client] == 2)
                    #expect(try message.value(as: Bool.self) == (winner == client))
                } else {
                    #expect(progress[client] == 1)
                }
            }
        }

        mutating func label(_ events: RecordedTurn.Events, from before: Observation, to after: Observation) throws -> String {
            if let message = events.delivered.first {
                let address = try #require(message.address)
                let client = try index(address)
                #expect(events.delivered.count == 1)
                if message.sender == "inventory" {
                    #expect(message.receiver == callers[client])
                    #expect(message.arguments == [.bool(winner == client)])
                    return try record("return", client: client)
                }
                #expect(message.receiver == "inventory")
                #expect(message.effect == address.operation)
                #expect(events.queued.first?.address == address)
                return try record("serve", client: client)
            }
            if let message = events.queued.first {
                #expect(message.receiver == "inventory")
                #expect(events.queued.count == 1)
                let client = try index(#require(message.address))
                return try record("enqueue", client: client)
            }
            let resumed = callers.indices.filter { !before.answered[$0] && after.answered[$0] }
            try #require(resumed.count == 1)
            return try record("resume", client: resumed[0])
        }
    }

    @Test func bothCallersMatchEveryLabeledTransition() throws {
        try compare(Store.Machine.self, callers: ["checkout", "warehouse"]) {
            Observation([$0.checkout.answered, $0.warehouse.answered], [$0.checkout.reserved, $0.warehouse.removed])
        }
        try compare(MixedStore.Machine.self, callers: ["checkout", "warehouse"]) {
            Observation([$0.checkout.answered, $0.warehouse.answered], [$0.checkout.reserved, $0.warehouse.removed])
        }
        try compare(TwoCounters.Machine.self, callers: ["first", "second"]) {
            Observation([$0.first.answered, $0.second.answered], [$0.first.reserved, $0.second.reserved])
        }
    }

    private func compare<Spec: SystemSpecification>(
        _ machine: SystemMachine<Spec>.Type, callers: [String], observe: (Spec.Model) -> Observation
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        let start = try machine.makeMachine()
        let root = Phase(callers: callers)
        var pending = [start]
        var phases = [start.snapshot: root]
        var lines: Set<String> = [root.state]
        while let source = pending.popLast() {
            let phase = try #require(phases[source.snapshot])
            let before = try observe(source._systemModel())
            try phase.check(source.snapshot, before)
            var checking = CheckingContext(registers: SystemMachine<Spec>.CheckingRegisters())
            for step in try source.steps(checking: &checking) {
                var replay = source
                try replay.step(step.action)
                try #require(replay.snapshot == step.machine.snapshot)
                let recorded = try replay._recordedTurn(step.action, from: source.snapshot, to: replay.snapshot)
                let turn = try #require(recorded)
                var target = phase
                let event = try target.label(turn.events, from: before, to: observe(replay._systemModel()))
                let line = "\(phase.state) -\(event)-> \(target.state)"
                #expect(lines.insert(line).inserted, "Duplicated transition \(line)")
                if let prior = phases[replay.snapshot] {
                    #expect(prior == target)
                } else {
                    try #require(phases.count < 31)
                    phases[replay.snapshot] = target
                    pending.append(replay)
                }
            }
        }
        let name = root.identical ? "DirectedTwoCounters" : "DirectedStore"
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ComposedGraphs/\(name).graph")
        let expected = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(phases.count == 31)
        #expect(lines == Set(expected))
    }
}
