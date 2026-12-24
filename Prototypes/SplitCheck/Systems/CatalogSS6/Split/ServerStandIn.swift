// Written by hand by DESIGN.md's rules from Server in Promise.swift.
//   `held` never leaves in an output, but `job` compares the incoming `n` with it: that comparison is the derived
//   promise D ("the client never sends a number the server holds"), which P2 asks the holder's side to check. To
//   state D the stand-in keeps `held` and records a break at delivery (`promiseBroken`); the branch on `n == held`
//   stays as written. (DESIGN.md does not say how D is stated; R10 is by hand. The TLA+ judges D at the send step;
//   SwiftTLA cannot read the member from the client's step, so it is judged at delivery.)
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ServerStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case ok(n: Int)
        case again(n: Int)
    }

    private(set) var held = 0
    private(set) var promiseBroken = false

    @Action mutating func job(@In(0...1) n: Int) {
        if n == held {
            promiseBroken = true
            outputs.again(n: n)
        } else {
            held = n
            outputs.ok(n: n)
        }
    }

    /// The derived promise D. Its failure is not a finding (R10): it voids the server's side.
    @Invariant var derivedPromise: Bool { !promiseBroken }
}
