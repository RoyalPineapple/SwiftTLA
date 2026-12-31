import SwiftTLA
import SwiftTLAMacros

/// Ask for each physical occurrence once. The owner looks up its stored
/// operation or graph slot by position. Only a fair trace can contain stutters.
@TLAModel
struct Replay {
    @Outputs enum Output: Hashable, Sendable {
        case confirm(at: Int)
        case confirmed
        case diverged(at: Int)
    }

    private(set) var trace: Trace
    private(set) var count = 0
    private(set) var step = 0
    private(set) var replaying = false

    init() { trace = Trace(path: [], loop: [], edges: []) }

    /// A finite recording after the authenticated start consists solely of
    /// physical occurrences. No graph, IDs or synthetic slots are needed.
    @Action mutating func recorded(@In([0, 1, 3]) occurrences: Int) {
        trace = Trace(path: [], loop: [], edges: [])
        count = occurrences
        begin()
    }

    @Action mutating func replay(@In([
        Trace(path: [], loop: [], edges: []),
        Trace(path: [1, 1], loop: [], edges: [0]),
        Trace(path: [1, 1, 2], loop: [2], edges: [0, 1, 0]),
        Trace(path: [1, 1, 2], loop: [2], edges: [2, 1, 3])
    ]) trace: Trace) {
        self.trace = trace
        if trace.path.isEmpty || trace.edges.count + 1 != trace.path.count + trace.loop.count
            || (!trace.loop.isEmpty && trace.path[trace.path.count - 1] != trace.loop[trace.loop.count - 1]) {
            count = -1
        } else {
            count = trace.edges.count
        }
        begin()
    }

    private mutating func begin() {
        step = 0
        next()
    }

    @Action mutating func retire() {
        replaying = false
    }

    @Action mutating func stepped(@In([false, true]) taken: Bool) throws {
        try #when(replaying)
        if taken {
            step += 1
            next()
        } else {
            replaying = false
            outputs.diverged(at: step + 1)
        }
    }

    private mutating func next() {
        if count > 0 && step < trace.edges.count && trace.edges[step] == 0 {
            let pending = (step..<trace.edges.count).filter { index in
                trace.edges[index] != 0 || EngineGraphs.state(at: index, in: trace)
                    != EngineGraphs.state(at: index + 1, in: trace)
                    || !EngineGraphs.implicitStep(at: index, pathCount: trace.path.count, loopCount: trace.loop.count)
            }
            step = pending.isEmpty ? trace.edges.count : pending[0]
        }
        if step == count {
            replaying = false
            outputs.confirmed()
        } else if step > count || (!trace.edges.isEmpty && trace.edges[step] <= 0) {
            replaying = false
            outputs.diverged(at: step + 1)
        } else {
            replaying = true
            outputs.confirm(at: step + 1)
        }
    }

    @Invariant var asksOnlyMoves: Bool {
        !replaying || (step >= 0 && step < count && (trace.path.isEmpty
            || (trace.edges.count == count && trace.path.count + trace.loop.count == count + 1
                && (trace.loop.isEmpty || trace.loop[trace.loop.count - 1] == trace.path[trace.path.count - 1])
                && trace.edges[step] > 0)))
    }
}
