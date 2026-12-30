@_spi(Checking) @testable import SwiftTLA
import Testing

struct ComposedTurnTests {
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
