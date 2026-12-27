@_spi(Checking) @testable import SwiftTLA
import Testing

/// Independent Witness.tla cases. Only a fair behavior may contain a
/// stuttering prefix. Every explicit edge, including a self-loop, is asked.
struct ReplayOccurrenceTests {
    private func replay(_ trace: Trace, asking ordinals: [Int]) throws {
        var replay = Replay()
        replay.replay(trace: trace)
        let path = trace.path + trace.loop
        for ordinal in ordinals {
            let position = replay.step
            try #require(position < trace.edges.count)
            #expect(trace.edges[position] == ordinal)
            let from = StateID(number: path[position])
            let to = StateID(number: path[position + 1])
            try #require(replay._swiftTLAOutputs._said == [.confirm(from: from, to: to, edge: ordinal)])
            replay._swiftTLAOutputs._said = []
            try replay.stepped(taken: true)
        }
        #expect(!replay.replaying)
        #expect(replay._swiftTLAOutputs._said == [.confirmed(trace: trace)])
    }

    @Test func stuttersArePreservedWithoutAnAction() throws {
        try replay(.init(path: [1, 1], loop: [1], edges: [0, 0]), asking: [])
        try replay(.init(path: [1, 1, 2], loop: [2], edges: [0, 1, 0]), asking: [1])
        try replay(.init(path: [1, 1, 1, 2], loop: [2], edges: [0, 0, 1, 0]), asking: [1])
        try replay(.init(path: [1, 1, 2], loop: [2], edges: [2, 1, 0]), asking: [2, 1])
        try replay(.init(path: [1, 1, 2], loop: [2], edges: [0, 1, 3]), asking: [1, 3])
    }

    @Test func zeroCannotMoveChangeSafetyOrReplaceAnExplicitLoop() {
        for invalid in [
            Trace(path: [1, 1], loop: [], edges: [0]),
            Trace(path: [1, 2], loop: [2], edges: [0, 0]),
            Trace(path: [1], loop: [1, 1], edges: [0, 0]),
            Trace(path: [1], loop: [1], edges: [-1])
        ] {
            var replay = Replay()
            replay.replay(trace: invalid)
            #expect(replay._swiftTLAOutputs._said == [.diverged(at: 1)])
        }
    }
}
