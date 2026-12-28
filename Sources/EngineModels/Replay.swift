import SwiftTLA
import SwiftTLAMacros

/// Does the author's code really take every step of this path?
///
/// Ask the outer edge to confirm each concrete move, including a named self-loop.
/// Implicit stutters in a fair behavior stay in the trace and need no confirmation.
@TLAModel
struct Replay {
    @Outputs enum Output: Hashable, Sendable {
        case confirm(from: StateID, to: StateID, edge: Int)
        case confirmed(trace: Trace)
        case diverged(at: Int)
    }

    private(set) var trace = Trace(path: [], loop: [], edges: [])
    /// Number of confirmed moves across the prefix and loop.
    private(set) var step: Int = 0
    private(set) var replaying = false

    /// Only the holder asks, so the trace is whatever the holder sends; Replay is checked inside its holder.
    /// Never refuses, for the same reason as `PathSearch.find`. A new trace starts over.
    @Action mutating func replay(trace: Trace) {
        self.trace = trace
        step = 0
        replaying = true
        next()
    }

    /// The owner rejected the requested occurrence before forwarding the question.
    @Action mutating func retire() {
        replaying = false
    }

    @Action mutating func stepped(@In([false, true]) taken: Bool) throws {
        try #when(replaying && step + 1 < trace.path.count + trace.loop.count)
        if taken {
            step += 1
            next()
        } else {
            replaying = false
            outputs.diverged(at: step + 1)
        }
    }

    private mutating func next() {
        if trace.path.isEmpty || trace.edges.count + 1 != trace.path.count + trace.loop.count
            || (!trace.loop.isEmpty && trace.path[trace.path.count - 1] != trace.loop[trace.loop.count - 1]) {
            replaying = false
            outputs.diverged(at: step + 1)
        } else {
            if step < trace.edges.count && trace.edges[step] == 0 {
                let pending = (step..<trace.edges.count).filter { index in
                    trace.edges[index] != 0 || EngineGraphs.state(at: index, in: trace)
                        != EngineGraphs.state(at: index + 1, in: trace)
                        || !EngineGraphs.implicitStep(at: index, pathCount: trace.path.count, loopCount: trace.loop.count)
                }
                step = pending.isEmpty ? trace.edges.count : pending[0]
            }
            if step == trace.edges.count {
                replaying = false
                outputs.confirmed(trace: trace)
            } else if trace.edges[step] <= 0 {
                replaying = false
                outputs.diverged(at: step + 1)
            } else {
                outputs.confirm(from: StateID(number: EngineGraphs.state(at: step, in: trace)),
                                to: StateID(number: EngineGraphs.state(at: step + 1, in: trace)),
                                edge: trace.edges[step])
            }
        }
    }

    /// The edge number distinguishes an explicit self-loop from a stutter.
    @Invariant var asksOnlyMoves: Bool {
        !replaying || (!trace.path.isEmpty && trace.path.count + trace.loop.count == trace.edges.count + 1
            && (trace.loop.isEmpty || trace.loop[trace.loop.count - 1] == trace.path[trace.path.count - 1])
            && step >= 0 && step < trace.edges.count && trace.edges[step] > 0)
    }
}
