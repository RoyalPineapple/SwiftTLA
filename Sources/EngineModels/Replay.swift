import SwiftTLA
import SwiftTLAMacros

/// Does the author's code really take every step of this path?
///
/// Ask the outer edge to confirm each selected move, including a move back to the same state. Only the
/// implicit stutter at the end of a behavior needs no move in the author's model.
@TLAModel
struct Replay {
    @Outputs enum Output: Hashable, Sendable {
        case confirm(from: StateID, to: StateID, edge: Int)
        case confirmed(trace: Trace)
        case diverged(at: Int)
    }

    private(set) var trace = Trace(path: [], loop: [], edges: [])
    /// The path followed by the loop, which already includes its return to the last state of the path.
    private(set) var path: [Int] = []
    /// Moves confirmed so far; the next question is about `path[step]` to `path[step + 1]`.
    private(set) var step: Int = 0
    private(set) var replaying = false

    /// Only the holder asks, so the trace is whatever the holder sends; Replay is checked inside its holder.
    /// Never refuses, for the same reason as `PathSearch.find`. A new trace starts over.
    @Action mutating func replay(trace: Trace) {
        self.trace = trace
        path = trace.path + trace.loop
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
        if trace.edges.count + 1 != path.count {
            replaying = false
            outputs.diverged(at: step + 1)
        } else if step < trace.edges.count && trace.edges[step] != 0 {
            outputs.confirm(from: StateID(number: path[step]), to: StateID(number: path[step + 1]),
                            edge: trace.edges[step])
        } else if step < trace.edges.count && (trace.loop.count != 1 || step + 2 != path.count
                                                   || path[step] != path[step + 1]) {
            replaying = false
            outputs.diverged(at: step + 1)
        } else {
            replaying = false
            outputs.confirmed(trace: trace)
        }
    }

    /// The edge number distinguishes an explicit self-loop from a stutter.
    @Invariant var asksOnlyMoves: Bool {
        !replaying || (step < trace.edges.count && trace.edges[step] > 0)
    }
}
