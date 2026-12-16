/// A successful step with its prepared requests. The receiver is reachable only after publication.
struct NativePreparedEffectCommit<Machine: Sendable, Effects: TransitionEffects>: ~Copyable {
    private let next: Machine
    private let requests: [@Sendable (Effects.Receiver) -> Void]

    init(next: Machine, requests: [@Sendable (Effects.Receiver) -> Void]) {
        self.next = next
        self.requests = requests
    }

    var requestCount: Int { requests.count }

    consuming func publish<Action: Sendable>(
        on session: TransitionEffectSession<Machine, Action, Effects>
    ) -> NativeCommittedEffectDelivery<Effects.Receiver> {
        // The first callback may reenter the session. Publish before releasing the capability to deliver it.
        // [Counterexample](../../../Documentation/CompilerSafeguards.md#we-can-publish-the-first-participant-while-we-prepare-the-second)
        session.publishEffectMachine(next)
        return .init(requests: requests)
    }
}

struct NativeCommittedEffectDelivery<Receiver>: ~Copyable {
    private let requests: [@Sendable (Receiver) -> Void]

    fileprivate init(requests: [@Sendable (Receiver) -> Void]) {
        self.requests = requests
    }

    consuming func deliver(to receiver: Receiver, beforeEach: () throws -> Void) rethrows {
        for request in requests {
            try beforeEach()
            request(receiver)
        }
    }
}
