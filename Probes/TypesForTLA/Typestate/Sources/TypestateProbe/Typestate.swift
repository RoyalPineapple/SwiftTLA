/// A typed facade the emitter could generate from the guards above, because each action's guard starts
/// with `phase == ...`. It proves at compile time that an application never sends an action whose phase
/// guard is false. It does NOT change the model, the checker or the TLA+: every method calls `step`.

protocol PhaseMarker { static var phase: Connection.Phase { get } }
enum Closed: PhaseMarker { static var phase: Connection.Phase { .closed } }
enum Connecting: PhaseMarker { static var phase: Connection.Phase { .connecting } }
enum Open: PhaseMarker { static var phase: Connection.Phase { .open } }

/// A handle that is known to be in phase `P`. It is `~Copyable` and its transitions are `consuming`:
/// after `connect()` the old `Session<Closed>` no longer exists, so it cannot be used to send a second,
/// stale action. Without `~Copyable` a typestate API only checks the first call.
struct Session<P: PhaseMarker>: ~Copyable {
    fileprivate let state: Connection.State

    fileprivate init(_ state: Connection.State) {
        precondition(state.phase == P.phase)
        self.state = state
    }

    var retries: Int { state.retries }
}

/// The step may leave the phase undecided until it runs: an action whose successor phase depends on the
/// state returns an enum, and the caller must `switch` over every phase it can reach.
enum AfterConnect: ~Copyable {
    case connecting(Session<Connecting>)
    case exhausted(Session<Closed>)
}

extension Session where P == Closed {
    static func start() -> Session<Closed> { Session(Connection.State()) }

    /// `connect` is enabled in `.closed` only while retries remain; the remaining guard (`retries < 2`) is
    /// a value, not a phase, so the result is an enum rather than a `Session<Connecting>`.
    consuming func connect() -> AfterConnect {
        if let next = Connection.step(state, .connect) { return .connecting(Session<Connecting>(next)) }
        return .exhausted(Session<Closed>(state))
    }
}

extension Session where P == Connecting {
    consuming func accept() -> Session<Open> { Session<Open>(Connection.step(state, .accept)!) }
    consuming func refuse() -> Session<Closed> { Session<Closed>(Connection.step(state, .refuse)!) }
}

extension Session where P == Open {
    consuming func send() -> Session<Open> { Session<Open>(Connection.step(state, .send)!) }
    consuming func close() -> Session<Closed> { Session<Closed>(Connection.step(state, .close)!) }
}
