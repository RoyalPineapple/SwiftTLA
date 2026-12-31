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

        var desks: [StockDriver]

        init(callers: [String], separate: Bool, inbox: Int, outbox: Int) {
            self.callers = callers
            desks = (0..<(separate ? 2 : 1)).map { slot in
                StockDriver(receiver: UnitStock(), inbox: .init(capacity: inbox),
                            outbox: .init(capacity: outbox), offers: [.take],
                            tickets: separate ? [slot + 1] : [1, 2])
            }
        }

        static func == (left: Self, right: Self) -> Bool {
            left.progress == right.progress && left.winner == right.winner &&
                left.desks.map(\.receiver.stock) == right.desks.map(\.receiver.stock) &&
                left.desks.map { $0.inbox.pending.map(\.ticket) } == right.desks.map { $0.inbox.pending.map(\.ticket) } &&
                left.replies == right.replies
        }

        private var replies: [[[Int]]] {
            desks.map { desk in desk.outbox.pending.map { publication in
                if case .reply(let ticket, .take(let units)) = publication { return [ticket, units] }
                return []
            } }
        }

        var separate: Bool { desks.count == 2 }
        func recipient(_ client: Int) -> String { separate ? callers[client] + "Inventory" : "inventory" }
        func won(_ client: Int) -> Bool { separate || winner == client }
        var identical: Bool { separate || callers == ["first", "second"] }
        var operations: [String] { identical ? ["reserve", "reserve"] : ["reserve", "remove"] }

        var state: String {
            if separate { return "checkout=\(progress[0]),warehouse=\(progress[1])" }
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
            if !separate && winner == nil { winner = client }
            progress[client] += 1
            return event + "." + operations[client] + (identical ? "." + callers[client] : "")
        }

        // Delivery and caller resumption are separate physical steps.
        func explicitTurns() throws -> [String: Self] {
            var results: [String: Self] = [:]
            for i in callers.indices {
                var next = self
                let box = separate ? i : 0
                let label: String
                switch progress[i] {
                case 0:
                    guard desks[box].inbox.hasRoom(for: 1) else { continue }
                    try next.desks[box].post(.take, ticket: i + 1)
                    label = "enqueue"
                case 1:
                    guard desks[box].inbox.pending.first?.ticket == i + 1 else { continue }
                    let serve = try #require(desks[box]._turnList.first { StockDriver._linkedName($0) == "deliver" })
                    guard next.desks[box]._take(serve) else { continue }
                    label = "serve"
                case 2:
                    guard case .reply(let ticket, _) = desks[box].outbox.pending.first, ticket == i + 1 else { continue }
                    guard case .reply(_, .take(let granted)) = try next.desks[box].drain() else {
                        Issue.record("The desk must publish an addressed reply")
                        continue
                    }
                    #expect(granted == (won(i) ? 1 : 0))
                    label = "return"
                case 3: label = "resume"
                default: continue
                }
                let key = try next.record(label, client: i)
                results[key] = next
            }
            return results
        }

        func check<Spec>(_ machine: SystemSnapshot<Spec>, _ observation: Observation) throws {
            let snapshot = machine.snapshot
            let members = snapshot.members
            let boxes = members.indices.filter { members[$0].base is Inventory }
            let inventories = boxes.compactMap { members[$0].base as? Inventory }
            try #require(inventories.count == desks.count)
            #expect(inventories.map(\.available) == desks.map { $0.receiver.stock == 1 })
            #expect(inventories.map(\.available) == desks.indices.map { slot in
                separate ? progress[slot] < 2 : progress.allSatisfy { $0 < 2 }
            })
            let wires = machine.wires
            let queues = snapshot.queues
            try #require(wires.count == desks.count * 2 && queues.count == wires.count)
            for (wire, queue) in zip(wires, queues) {
                let box = try #require(boxes.firstIndex(of: wire.linkedMember))
                let desk = desks[box]
                #expect(queue.capacity == (wire.carried == nil ? desk.outbox.capacity : desk.inbox.capacity))
                let ordered = try queue.pending.map { message in
                    let address = try #require(message.address)
                    return try index(address) + 1
                }
                if wire.carried != nil {
                    #expect(ordered == desk.inbox.pending.compactMap(\.ticket))
                } else {
                    #expect(ordered == replies[box].compactMap(\.first))
                }
            }
            #expect(observation.answered == progress.map { $0 == 4 })
            #expect(observation.accepted == callers.indices.map { progress[$0] == 4 && won($0) })
            let messages = queues.flatMap(\.pending)
            #expect(messages.count == progress.filter { $0 == 1 || $0 == 2 }.count)
            for message in messages {
                let client = try index(#require(message.address))
                if message.baseName.hasPrefix("_return_") {
                    #expect(progress[client] == 2)
                    #expect(try message.value(as: Bool.self) == won(client))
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
                if message.sender == recipient(client) {
                    #expect(message.receiver == callers[client])
                    #expect(message.arguments == [.bool(won(client))])
                    return try record("return", client: client)
                }
                #expect(message.receiver == recipient(client))
                #expect(message.effect == address.operation)
                #expect(events.queued.first?.address == address)
                return try record("serve", client: client)
            }
            if let message = events.queued.first {
                let client = try index(#require(message.address))
                #expect(message.receiver == recipient(client))
                #expect(events.queued.count == 1)
                return try record("enqueue", client: client)
            }
            let resumed = callers.indices.filter { !before.answered[$0] && after.answered[$0] }
            try #require(resumed.count == 1)
            return try record("resume", client: resumed[0])
        }
    }

    @Test func bothCallersMatchEveryLabeledTransition() throws {
        try compare(_CheckedSubject<Store>.self, callers: ["checkout", "warehouse"]) {
            Observation([$0.checkout.answered, $0.warehouse.answered], [$0.checkout.reserved, $0.warehouse.removed])
        }
        try compare(_CheckedSubject<MixedStore>.self, callers: ["checkout", "warehouse"]) {
            Observation([$0.checkout.answered, $0.warehouse.answered], [$0.checkout.reserved, $0.warehouse.removed])
        }
        try compare(_CheckedSubject<TwoCounters>.self, callers: ["first", "second"]) {
            Observation([$0.first.answered, $0.second.answered], [$0.first.reserved, $0.second.reserved])
        }
    }

    @Test func backpressureOnDirectedReplies() throws {
        try compare(_CheckedSubject<SingleCounters>.self, callers: ["first", "second"], inbox: 1, outbox: 1) {
            Observation([$0.first.answered, $0.second.answered], [$0.first.reserved, $0.second.reserved])
        }
        try compare(_CheckedSubject<NarrowCounters>.self, callers: ["first", "second"], inbox: 2, outbox: 1) {
            Observation([$0.first.answered, $0.second.answered], [$0.first.reserved, $0.second.reserved])
        }
    }

    @Test func independentDriversAllowEitherReplyFirst() throws {
        try compare(_CheckedSubject<IndependentInventoryStore>.self, callers: ["checkout", "warehouse"], separate: true, inbox: 1, outbox: 1) {
            Observation([$0.checkout.answered, $0.warehouse.answered], [$0.checkout.reserved, $0.warehouse.reserved])
        }
    }

    private func compare<Spec: SystemSpecification>(
        _ machine: SystemSnapshot<Spec>.Type, callers: [String], separate: Bool = false,
        inbox: Int = 2, outbox: Int = 2, observe: (Spec.Model) -> Observation
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        let start = try machine.init(configuredWith: .init())
        let root = Phase(callers: callers, separate: separate, inbox: inbox, outbox: outbox)
        var pending = [start]
        var phases = [start.snapshot: root]
        var lines: Set<String> = [root.state]
        while let source = pending.popLast() {
            let phase = try #require(phases[source.snapshot])
            let before = try observe(source._systemModel())
            try phase.check(source, before)
            var ready = try phase.explicitTurns()
            for step in try source.observedTurns() {
                var replay = source
                try replay.step(step.action)
                try #require(replay.snapshot == step.machine.snapshot)
                let recorded = try replay._recordedTurn(step.action, from: source.snapshot, to: replay.snapshot,
                    receipt: step.receipt)
                let turn = try #require(recorded)
                var target = phase
                let event = try target.label(turn.events, from: before, to: observe(replay._systemModel()))
                let matching = ready.removeValue(forKey: event)
                let owned = try #require(matching)
                #expect(target.progress == owned.progress && target.winner == owned.winner)
                target.desks = owned.desks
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
            #expect(ready.isEmpty, "Missing linked turns \(ready.keys) at \(phase.state)")
        }
        if separate {
            // The product of two independent four-step callers.
            #expect(phases.count == 25)
            #expect(lines.count == 1 + 40)
            return
        }
        if outbox == 1 {
            // A second reply cannot overtake the undelivered first reply.
            // Capacity one on requests also rules out two pending requests.
            #expect(phases.count == (inbox == 1 ? 27 : 29))
            #expect(lines.count == 1 + (inbox == 1 ? 36 : 40))
            #expect(phases.values.contains { $0.progress == [1, 1] } == (inbox == 2))
            #expect(!phases.values.contains { $0.progress == [2, 2] })
            #expect(phases.values.contains { $0.progress == [1, 2] })
            #expect(phases.values.contains { $0.progress == [2, 1] })
            return
        }
        let name = root.identical ? "DirectedTwoCounters" : "DirectedStore"
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ComposedGraphs/\(name).graph")
        let expected = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(phases.count == 31)
        #expect(lines == Set(expected))
    }
}
