/// A connection model written as SwiftTLA models are: one `State`, one `Action` enum, one step body.
/// The checker and TLC explore this; nothing here changes for typestate.
enum Connection {
    enum Phase: Hashable, Sendable { case closed, connecting, open }

    struct State: Hashable, Sendable {
        var phase: Phase = .closed
        var retries = 0
    }

    enum Action: Hashable, Sendable { case connect, accept, refuse, send, close }

    /// The one body for each step. The run loop, `send` and the checker all call it.
    /// Nil means the action is disabled in `state`.
    static func step(_ state: State, _ action: Action) -> State? {
        var next = state
        switch (state.phase, action) {
        case (.closed, .connect) where state.retries < 2: next.phase = .connecting
        case (.connecting, .accept): next.phase = .open
        case (.connecting, .refuse): next.phase = .closed; next.retries += 1
        case (.open, .send): break
        case (.open, .close): next.phase = .closed
        default: return nil
        }
        return next
    }
}
