import SwiftTLATesting
import Testing

/// `#check` runs the model in a child process: a model that holds passes, a violated invariant fails with the
/// checker's report, and a trap in the author's code fails with the action, its arguments, the state and the trace.
@Suite("A model check in a child process reports violations and traps")
struct ChildProcessCheckTests {
    @Test("a model whose invariant holds passes")
    func holds() async {
        await #check(CyclingCounter.self)
    }

    @Test("a violated invariant fails with the checker's report")
    func invariantViolation() async {
        await withKnownIssue {
            await #check(OvershootingCounter.self)
        } matching: { issue in
            issue.comments.contains { comment in
                comment.rawValue.contains("OvershootingCounter failed its check.") && comment.rawValue.contains("VIOLATED")
            }
        }
    }

    @Test("an overflow in an action names the action and the state it started from")
    func overflow() async {
        await withKnownIssue {
            await #check(OverflowingCounter.self)
        } matching: { issue in
            issue.comments.contains { comment in
                comment.rawValue.contains("OverflowingCounter trapped in action increment from state")
                    && comment.rawValue.contains("The trace to this state:")
            }
        }
    }

    @Test("a missing dictionary key names the action's arguments")
    func missingKey() async {
        await withKnownIssue {
            await #check(TicketOffice.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("TicketOffice trapped in action sell(seat: 3) from state") }
        }
    }
}
