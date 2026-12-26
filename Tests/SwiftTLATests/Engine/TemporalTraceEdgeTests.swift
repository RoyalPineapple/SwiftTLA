@testable import SwiftTLAEngineModels
import Testing

struct TemporalTraceEdgeTests {
    /// Both moves are explicit self-loops, so the state sequence alone is ambiguous.
    private func witness(_ fairness: Fairness) throws -> Trace {
        var judge = TemporalCheck(projected: false)
        judge.check(graph: StateGraph(count: 1, offsets: [0, 2], targets: [1, 1], initial: [1]), claims: 1)
        try judge.promised(fairness: fairness)
        let never = StateSet(members: [false])
        let part = TemporalPart(kind: .eventually, holds: never, trigger: never, steps: [], parts: [])
        while judge.phase != .reporting {
            let turns = judge._turnList
            if turns.contains(where: { judge._take($0) }) { continue }
            if judge.phase == .claim {
                try judge.answered(claim: TemporalClaim(parts: [part], settled: .none))
            } else {
                try judge.search()
            }
        }
        let output = try #require(judge._said.last)
        guard case .verdict(_, .violated, let trace) = output else {
            Issue.record("Expected a temporal violation, got \(output)")
            return Trace(path: [], loop: [], edges: [])
        }
        return trace
    }

    @Test("The loop and replay both name the parallel edge that takes the promise")
    func parallelFairMove() throws {
        let trace = try witness(Fairness(strong: [false], takes: [false, true], enabled: [true]))
        #expect(trace.path == [1])
        #expect(trace.loop == [1])
        #expect(trace.edges == [2])
        var replay = Replay()
        replay.replay(trace: trace)
        let state = StateID(number: 1)
        #expect(replay._said == [.confirm(from: state, to: state, edge: 2)])
        replay._said = []
        try replay.stepped(taken: true)
        #expect(replay._said == [.confirmed(trace: trace)])
    }

    @Test("A synthetic stutter needs no action even when explicit self-loops exist")
    func implicitStutter() throws {
        let trace = try witness(Fairness(strong: [], takes: [], enabled: []))
        #expect(trace == Trace(path: [1], loop: [1], edges: [0]))
        var replay = Replay()
        replay.replay(trace: trace)
        #expect(replay._said == [.confirmed(trace: trace)])
    }
}
