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
            #expect(EngineGraphs.state(at: position, in: replay.trace) == path[position])
            #expect(EngineGraphs.state(at: position + 1, in: replay.trace) == path[position + 1])
            try #require(replay._swiftTLAOutputs._said == [.confirm(at: position + 1)])
            replay._swiftTLAOutputs._said = []
            try replay.stepped(taken: true)
        }
        #expect(!replay.replaying)
        #expect(replay._swiftTLAOutputs._said == [.confirmed])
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

extension ReplayOccurrenceTests {
    /// A stored report or a crash prefix has a root but no retained graph.
    @Test(arguments: [0, 1, 2, 3])
    func allRecordedPrefixes(count: Int) throws {
        for accepted in 0...count {
            var replay = Replay()
            replay.recorded(occurrences: count)
            for position in 0..<accepted {
                try #require(replay.replaying && replay.step == position)
                try #require(replay._swiftTLAOutputs._said == [.confirm(at: position + 1)])
                replay._swiftTLAOutputs._said = []
                try replay.stepped(taken: true)
            }
            if accepted == count {
                #expect(replay._swiftTLAOutputs._said == [.confirmed])
            } else {
                try #require(replay._swiftTLAOutputs._said == [.confirm(at: accepted + 1)])
                replay._swiftTLAOutputs._said = []
                try replay.stepped(taken: false)
                #expect(replay._swiftTLAOutputs._said == [.diverged(at: accepted + 1)])
            }
            #expect(!replay.replaying && replay.step == accepted)
            replay._swiftTLAOutputs._said = []
            for lateAnswer in [false, true] {
                #expect(throws: Refusal.self) { try replay.stepped(taken: lateAnswer) }
                #expect(replay._swiftTLAOutputs._said.isEmpty && replay.step == accepted)
            }
        }
    }

    @Test func malformedTraceAndRetirementNeverPublish() throws {
        for trace in [
            Trace(path: [], loop: [], edges: []),
            Trace(path: [1], loop: [], edges: [0]),
            Trace(path: [1, 2], loop: [1], edges: [1, 0])
        ] {
            var replay = Replay()
            replay.replay(trace: trace)
            #expect(!replay.replaying && replay._swiftTLAOutputs._said == [.diverged(at: 1)])
        }
        var replay = Replay()
        replay.recorded(occurrences: 2)
        replay._swiftTLAOutputs._said = []
        replay.retire()
        #expect(throws: Refusal.self) { try replay.stepped(taken: true) }
        #expect(!replay.replaying && replay._swiftTLAOutputs._said.isEmpty)
    }
}
