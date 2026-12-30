@_spi(Checking) @testable import SwiftTLA
import Testing

struct ComposedTurnTests {
    @Test func outputHandlerContinuesItsSendersScript() throws {
        let start = try ProductHolder.Interleaving.makeMachine()
        var steps: [MachineStep<ProductHolder.Interleaving>] = []
        var tapes: [RecordedChoice] = []
        try start.visitOutcomes(for: nil) { outcome in
            guard case .step(let step) = outcome else { return true }
            steps.append(step)
            tapes.append(try #require(recordedChoice(inside: step.inside)))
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
            try start.replayOccurrence(step.action, choice: script, recording: false) { replay in
                delivered += 1
                #expect(replay.successor.snapshot == step.successor.snapshot)
                #expect(recordedChoice(inside: replay.inside) == script)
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
                try start.replayOccurrence(first.action, choice: script, recording: false) { _ in
                    Issue.record("Invalid composed script delivered a turn")
                    return true
                }
            }
        }
    }
}
