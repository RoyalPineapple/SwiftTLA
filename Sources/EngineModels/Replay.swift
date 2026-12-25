import SwiftTLA
import SwiftTLAMacros

/// Does the author's code really take every step of this path?
///
/// Out loud: ask the outer edge, one move at a time, whether the author's model goes from each state of the path to
/// the next. The path is confirmed when every move is; the first move it doesn't take is where it diverged.
@TLAModel
struct Replay {
    @Outputs enum Output: Hashable, Sendable {
        case confirm(from: StateID, to: StateID)
        case confirmed(trace: Trace)
        case diverged(at: Int)
    }

    // swiftlint:disable:next redundant_type_annotation
    private(set) var trace: Trace = Trace(path: [], loop: [])
    /// The states in run order: the path, then the loop and back to its first state.
    private(set) var path: [Int] = []
    /// Moves confirmed so far; the next question is about `path[step]` to `path[step + 1]`.
    private(set) var step: Int = 0
    private(set) var replaying = false

    // [dent] The domain is a stand-in so the model can be checked alone: a holder hands any path (gap 3).
    @Action mutating func replay(@In([Trace(path: [1], loop: []), Trace(path: [1, 2], loop: [])]) trace: Trace) throws {
        try #when(!replaying)
        self.trace = trace
        path = trace.path + trace.loop + (trace.loop.isEmpty ? [] : [trace.loop[0]])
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
}
