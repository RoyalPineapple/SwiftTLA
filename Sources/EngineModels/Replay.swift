import SwiftTLA
import SwiftTLAMacros

/// Does the author's code really take every step of this path?
///
/// Out loud: ask the outer edge, one move at a time, whether the author's model goes from each state of the path to
/// the next. The path is confirmed when every move is; the first move it doesn't take is where it diverged.
@TLAModel
struct Replay {
    @Outputs enum Output: Hashable, Sendable {
        case confirm(from: Int, to: Int)
        case confirmed(path: [Int])
        case diverged(at: Int)
    }

    private(set) var path: [Int] = []
    /// Moves confirmed so far; the next question is about `path[step]` to `path[step + 1]`.
    private(set) var step: Int = 0
    private(set) var replaying = false

    /// Only the holder asks, so the path is whatever the holder sends; Replay is checked inside its holder.
    @Action mutating func replay(path: [Int]) throws {
        try #when(!replaying)
        self.path = path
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
            outputs.confirm(from: path[step], to: path[step + 1])
        } else {
            replaying = false
            outputs.confirmed(path: path)
        }
    }
}
