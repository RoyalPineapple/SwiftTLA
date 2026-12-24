import SwiftTLA
import SwiftTLAMacros

/// Does the author's code really take every step of this path?
///
/// Out loud: ask the outer edge, one move at a time, whether the author's model goes from each state of the path to
/// the next, then around the loop and back to the loop's first state. A move from a state to itself is the behavior
/// stopping there, which every behavior may do, so it is not asked. The trace is confirmed when every move is; the
/// first move the model doesn't take is where it diverged.
@TLAModel
struct Replay {
    @Outputs enum Output: Hashable, Sendable {
        case confirm(from: StateID, to: StateID)
        case confirmed(trace: Trace)
        case diverged(at: Int)
    }

    private(set) var trace = Trace(path: [], loop: [])
    /// The states in run order: the path, then the loop and back to its first state, each stop in place left out.
    private(set) var path: [Int] = []
    /// Moves confirmed so far; the next question is about `path[step]` to `path[step + 1]`.
    private(set) var step: Int = 0
    private(set) var replaying = false

    /// Only the holder asks, so the trace is whatever the holder sends; Replay is checked inside its holder.
    /// Never refuses, for the same reason as `PathSearch.find`. A new trace starts over.
    @Action mutating func replay(trace: Trace) {
        self.trace = trace
        let run = trace.path + trace.loop + (trace.loop.isEmpty ? [] : [trace.loop[0]])
        path = (0..<run.count).filter { place in place == 0 || run[place] != run[place - 1] }.map { place in run[place] }
        step = 0
        replaying = true
        next()
    }

    @Action mutating func stepped(@In([false, true]) taken: Bool) throws {
        try #when(replaying && step + 1 < path.count)
        if taken {
            step += 1
            next()
        } else {
            replaying = false
            outputs.diverged(at: step + 1)
        }
    }

    private mutating func next() {
        if step + 1 < path.count {
            outputs.confirm(from: StateID(number: path[step]), to: StateID(number: path[step + 1]))
        } else {
            replaying = false
            outputs.confirmed(trace: trace)
        }
    }

    /// No move asked about is a stop in place.
    @Invariant var asksOnlyMoves: Bool {
        (1..<path.count + 1).allSatisfy { place in place == 1 || path[place - 1] != path[place - 2] }
    }
}
