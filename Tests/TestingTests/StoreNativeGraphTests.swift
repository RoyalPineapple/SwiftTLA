import Foundation
@testable import SwiftTLA
import Testing

/// Name the observed turns of the concrete Store. Both the Swift graph and the
/// independent TLC graph must match the same finite FIFO partial order.
struct StoreNativeGraphTests {
    private typealias Machine = Store.Machine

    private struct Phase: Equatable {
        var first = "none"
        var reserve = 0
        var remove = 0
        var state: String { "first=\(first),reserve=\(reserve),remove=\(remove)" }

        mutating func record(_ event: String, operation: String) throws -> String {
            try #require(operation == "reserve" || operation == "remove")
            let key = operation == "reserve" ? \Self.reserve : \Self.remove
            let index = try #require(["enqueue", "serve", "return", "resume"].firstIndex(of: event))
            try #require(self[keyPath: key] == index)
            if first == "none" { first = operation }
            self[keyPath: key] += 1
            return event + "." + operation
        }

        func check(_ machine: Machine) throws {
            let model = try machine._systemModel()
            let inventory = try #require(machine.snapshot.members.compactMap { $0.base as? Inventory.Machine }.first)
            #expect(inventory.state.available == (reserve < 2 && remove < 2))
            #expect(model.checkout.answered == (reserve == 4))
            #expect(model.warehouse.answered == (remove == 4))
            #expect(model.checkout.reserved == (reserve == 4 && first == "reserve"))
            #expect(model.warehouse.removed == (remove == 4 && first == "remove"))
            let messages = machine.snapshot.queues.flatMap { $0 }
            #expect(messages.count == [reserve, remove].filter { $0 == 1 || $0 == 2 }.count)
            for message in messages {
                let address = try #require(message.address)
                let checkout = address.operation == "reserve"
                #expect(address.hops.map(\.role) == [checkout ? "checkout" : "warehouse"])
                #expect(address.process == (checkout ? "buy" : "reportDamage"))
                #expect(address.site == 0 && !address.retired)
                if message.baseName.hasPrefix("_return_") {
                    #expect((checkout ? reserve : remove) == 2)
                    #expect(try message.value(as: Bool.self) == (address.operation == first))
                } else {
                    #expect((checkout ? reserve : remove) == 1)
                }
            }
        }
    }

    private func label(_ events: RecordedTurn.Events, from before: Store, to after: Store, phase: inout Phase) throws -> String {
        if let message = events.delivered.first {
            let address = try #require(message.address)
            #expect(events.delivered.count == 1)
            if message.sender == "inventory" {
                #expect(message.receiver == (address.operation == "reserve" ? "checkout" : "warehouse"))
                #expect(message.arguments == [.bool(phase.first == address.operation)])
                return try phase.record("return", operation: address.operation)
            }
            #expect(message.receiver == "inventory")
            #expect(message.effect == address.operation)
            #expect(events.queued.first?.address == address)
            return try phase.record("serve", operation: address.operation)
        }
        if let message = events.queued.first {
            #expect(message.receiver == "inventory")
            #expect(events.queued.count == 1)
            return try phase.record("enqueue", operation: message.effect)
        }
        let reservation = !before.checkout.answered && after.checkout.answered
        let removal = !before.warehouse.answered && after.warehouse.answered
        try #require(reservation != removal)
        return try phase.record("resume", operation: reservation ? "reserve" : "remove")
    }

    @Test func bothCallersMatchEveryLabeledTransition() throws {
        let start = try Machine.makeMachine()
        var pending = [start]
        var phases = [start.snapshot: Phase()]
        var lines: Set<String> = [Phase().state]
        while let source = pending.popLast() {
            let phase = try #require(phases[source.snapshot])
            try phase.check(source)
            var checking = CheckingContext(registers: Machine.CheckingRegisters())
            for step in try source.steps(checking: &checking) {
                var replay = source
                try replay.step(step.action)
                try #require(replay.snapshot == step.machine.snapshot)
                let turn = try #require(source._recordedTurn(step.action, from: source.snapshot, to: replay.snapshot))
                var target = phase
                let event = try label(turn.events, from: source._systemModel(), to: replay._systemModel(), phase: &target)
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
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ComposedGraphs/DirectedStore.graph")
        let expected = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(phases.count == 31)
        #expect(lines == Set(expected))
    }
}
