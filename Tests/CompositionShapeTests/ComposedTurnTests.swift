@_spi(Checking) @testable import SwiftTLA
import Testing

struct ComposedTurnTests {
    @Test("Delivery to a sparse linked copy keeps its synchronous handler in the trace")
    func linkedCopyHandler() throws {
        typealias Machine = T_LC_PON.Interleaving
        let id = MemberID<M_PON>.pool(2)[1]
        var source = try #require(Machine.initialMachines(copies: ["ms": 2]).first)
        try source.step(.add(id: id))
        let wire = try #require(source.wires.first { $0.carried != nil && $0.copyNumber == id.number })
        var steps: [MachineStep<Machine>] = []
        try source.visitOutcomes(for: wire.delivery) { event in
            if case .step(let step) = event { steps.append(step) }
            return true
        }
        try #require(steps.count == 1)
        let step = steps[0]
        let receipt = try #require(step.receipt)
        let turn = try #require(try source._recordedTurn(step.action, from: source.snapshot,
                                                        to: step.successor.snapshot, receipt: receipt))
        let path = "ms[\(id)]"
        #expect(turn.events.delivered.map(\.receiver) == [path])
        #expect(turn.events.moves.map(\.kind) == [.delivery, .handler])
        #expect(turn.events.moves.map(\.action) == ["ring", "innerSaid"])
        #expect(turn.events.moves.map(\.path) == [path, path])
        let output = try #require(turn.events.moves.last?.output)
        #expect(output.sender == path + ".inner")
        #expect(output.receiver == path)
        #expect(output.effect == "rang")
    }

    @Test("The internal turn and return from a sparse linked copy keep the same sender")
    func linkedCopyTurnAndReturn() throws {
        typealias Machine = T_LC_PON.Interleaving
        let id = MemberID<M_PON>.pool(2)[1]
        let path = "ms[\(id)]"
        var source = try #require(Machine.initialMachines(copies: ["ms": 2]).first)
        try source.step(.add(id: id))
        let request = try #require(source.wires.first { $0.carried != nil && $0.copyNumber == id.number })
        try source.step(request.delivery)

        func inside(_ machine: Machine) throws -> (Machine, RecordedTurn) {
            var steps: [MachineStep<Machine>] = []
            try machine.visitOutcomes(for: nil) { event in
                if case .step(let step) = event, step.inside != nil { steps.append(step) }
                return true
            }
            #expect(steps.count == 1)
            let step = try #require(steps.first)
            let receipt = try #require(step.receipt)
            let turn = try #require(try machine._recordedTurn(step.action, from: machine.snapshot,
                                                             to: step.successor.snapshot, receipt: receipt))
            return (step.successor, turn)
        }
        let (finished, sent) = try inside(source)
        #expect(sent.events.moves.map(\.action) == ["finish"])
        #expect(sent.events.moves.map(\.path) == [path])
        #expect(sent.events.queued.map(\.sender) == [path])
        let (_, returned) = try inside(finished)
        #expect(returned.events.moves.map(\.action) == ["memberSaid"])
        #expect(returned.events.moves.map(\.path) == ["self"])
        #expect(returned.events.delivered == sent.events.queued)
        #expect(returned.events.moves.first?.output == returned.events.delivered.first)
    }

    @Test("An unrelated copy keeps its pending inner message without repeating its turn")
    func linkedCopyPending() throws {
        typealias Machine = T_LC_PLN.Interleaving
        let ids = MemberID<M_PLN>.pool(2)
        var machine = try #require(Machine.initialMachines(copies: ["ms": 2]).first)
        try machine.step(.add(id: ids[0]))

        func record(_ action: Machine.Action) throws -> RecordedTurn.Events {
            var steps: [MachineStep<Machine>] = []
            try machine.visitOutcomes(for: action) { event in
                if case .step(let step) = event { steps.append(step) }
                return true
            }
            #expect(steps.count == 1)
            let step = try #require(steps.first)
            let receipt = try #require(step.receipt)
            let turn = try #require(try machine._recordedTurn(action, from: machine.snapshot,
                                                              to: step.successor.snapshot, receipt: receipt))
            machine = step.successor
            return turn.events
        }
        let paths = ids.map { "ms[\($0)]" }
        let first = try #require(machine.wires.first { $0.carried != nil && $0.copyNumber == ids[0].number })
        let sent = try record(first.delivery)
        #expect(sent.queued.map(\.receiver) == [paths[0] + ".inner"])
        #expect(sent.pending == sent.queued)

        let added = try record(.add(id: ids[1]))
        #expect(added.moves.map(\.path) == ["self"])
        #expect(added.delivered.isEmpty)
        #expect(added.queued.map(\.receiver) == [paths[1]])
        #expect(added.pending == sent.queued + added.queued)

        let second = try #require(machine.wires.first { $0.carried != nil && $0.copyNumber == ids[1].number })
        let next = try record(second.delivery)
        #expect(next.moves.map(\.path) == [paths[1]])
        #expect(next.delivered == added.queued)
        #expect(next.queued.map(\.receiver) == [paths[1] + ".inner"])
        #expect(next.pending == sent.queued + next.queued)
    }

    @Test func inputProbeKeepsTheHandlersOfTheSuspendedTurn() throws {
        typealias Machine = ProductInspector.Interleaving
        let start = try Machine.makeMachine()
        var steps: [MachineStep<Machine>] = []
        try PendingSource(start).visit { outcome in
            if case .step(let step) = outcome { steps.append(step) }
            return true
        }
        try #require(steps.count == 3)
        let input = steps[0]
        #expect(input.action == .inspect)
        #expect(try input.successor._systemModelForStep().inspected)
        let inputReceipt = try #require(input.receipt)
        #expect(inputReceipt.taken.isEmpty)
        // The guard found arm 1 after arm 0 refused. Only arm 2 runs on resume.
        for value in 1...2 {
            let turn = steps[value]
            let model = try turn.successor._systemModelForStep()
            #expect(!model.inspected && model.signal.value == value && model.result == value)
            let receipt = try #require(turn.receipt)
            #expect(receipt.choice?.taken == [value])
            #expect(receipt.taken.map(\.method) == ["read"])
            #expect(try receipt.taken.map { try $0.output.value(as: ProductSignal.Output.self) }
                == [.measured(value: value)])
            let reported = try #require(try start._recordedTurn(turn.action, from: start.snapshot,
                                                                to: turn.successor.snapshot, receipt: receipt))
            #expect(reported.events.moves.map(\.action) == ["pick", "read"])
        }
    }

    @Test func bothHandlersShareTheTurnAndKeepTheirSends() throws {
        let start = try ProductPairHolder.Interleaving.makeMachine()
        var steps: [MachineStep<ProductPairHolder.Interleaving>] = []
        try start.visitOutcomes(for: nil) { outcome in
            if case .step(let step) = outcome { steps.append(step) }
            return true
        }
        // The second handler sees the first write and both sends stay on the same turn.
        #expect(try steps.map { try $0.successor._systemModelForStep().result } == [13, 14, 23, 24])
        #expect(steps.compactMap { $0.receipt?.choice?.taken } == [[0, 0], [0, 1], [1, 0], [1, 1]])
        #expect(start.snapshot.queues.map(\.pending.count) == [0])
        for step in steps {
            let receipt = try #require(step.receipt)
            let script = try #require(receipt.choice)
            #expect(try step.successor._systemModelForStep().signal.sent)
            #expect(step.successor.snapshot.queues.map(\.pending.count) == [2])
            #expect(receipt.posts.count == 2)
            #expect(receipt.taken.map(\.method) == ["read", "read"])
            #expect(try receipt.taken.map { try $0.output.value(as: ProductPair.Output.self) }
                == [.measured(value: 1), .measured(value: 3)])
            let turn = try #require(try start._recordedTurn(step.action, from: start.snapshot,
                                                            to: step.successor.snapshot, receipt: receipt))
            #expect(turn.choice == script)
            #expect(turn.events.moves.map(\.action) == ["publish", "read", "read"])
            #expect(turn.events.moves.map(\.path) == ["signal", "self", "self"])
            #expect(turn.events.moves.compactMap { $0.output?.arguments } == [[.int(1)], [.int(3)]])
            #expect(turn.events.queued.map(\.receiver) == ["sink", "sink"])
            #expect(turn.events.queued.map(\.effect) == ["ping", "ping"])
            #expect(turn.events.pending == turn.events.queued)
            #expect(turn.events.delivered.isEmpty)
            var delivered = 0
            try start.replayOccurrence(step.action, choice: script) { replay in
                delivered += 1
                #expect(replay.successor.snapshot == step.successor.snapshot)
                #expect(replay.receipt == receipt)
                return true
            }
            #expect(delivered == 1)
        }
    }

    @Test func outputHandlerContinuesItsSendersScript() throws {
        let start = try ProductHolder.Interleaving.makeMachine()
        var steps: [MachineStep<ProductHolder.Interleaving>] = []
        var tapes: [RecordedChoice] = []
        try start.visitOutcomes(for: nil, resuming: nil) { outcome in
            guard case .step(let step) = outcome else { return true }
            steps.append(step)
            tapes.append(try #require(step.recordedBinding().choice))
            return true
        }
        let first = try #require(steps.first)
        let site = try #require(first.inside)
        func tape(_ child: Int, _ handler: Int) -> RecordedChoice {
            .init(taken: [child, handler], sizes: [3, 3], values: [.int(child), .int(handler + 3)], inside: site)
        }
        // Child arm 0 refuses before emitting. Only its two successful siblings run the handler.
        #expect(tapes == [tape(1, 0), tape(1, 1), tape(1, 2), tape(2, 0), tape(2, 1), tape(2, 2)])
        #expect(try steps.map { try $0.successor._systemModelForStep().result } == [13, 14, 15, 23, 24, 25])
        for (step, script) in zip(steps, tapes) {
            var delivered = 0
            try start.replayOccurrence(step.action, choice: script) { replay in
                delivered += 1
                #expect(replay.successor.snapshot == step.successor.snapshot)
                #expect(replay.recordedBinding().choice == script)
                return true
            }
            #expect(delivered == 1)
        }

        let invalid: [RecordedChoice] = [
            tape(0, 0),
            .init(taken: [1], sizes: [3], values: [.int(1)], inside: site),
            .init(taken: [1, 0], sizes: [3, 2], values: [.int(1), .int(3)], inside: site),
            .init(taken: [1, 0], sizes: [3, 3], values: [.int(1), .int(4)], inside: site),
            .init(taken: [1, 0, 0], sizes: [3, 3, 1], values: [.int(1), .int(3), .int(5)], inside: site)
        ]
        for script in invalid {
            #expect(throws: RecordedChoiceError.mismatch) {
                try start.replayOccurrence(first.action, choice: script) { _ in
                    Issue.record("Invalid composed script delivered a turn")
                    return true
                }
            }
        }
    }
}
