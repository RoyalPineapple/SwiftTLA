/// Wakes one actor of a running system. Each `LinkedActor` owns one; mailboxes hold these rather than the actor, so
/// a wake calls code specialized for the actor's model, not a protocol witness.
public final class LinkWaker: Sendable {
    /// What waking the actor runs. The actor writes them once, in its initializer, before anything can wake it.
    @usableFromInline struct Runs: Sendable {
        /// Passes until the actor sleeps.
        @usableFromInline typealias Drain = (nonisolated(nonsending) @Sendable () async -> Void)
        @usableFromInline typealias Once = (nonisolated(nonsending) @Sendable () async -> Bool)
        @usableFromInline let drain: Drain
        /// One pass and its hand-offs. True: the actor then went to sleep.
        @usableFromInline let once: Once

        @usableFromInline init(drain: @escaping Drain, once: @escaping Once) {
            self.drain = drain
            self.once = once
        }
    }

    /// Wakes since the actor's run last read it. The first wake starts a run.
    @usableFromInline let pending = LinkCounter(0)
    @usableFromInline let system: LinkSystem
    @usableFromInline let runs = LinkLock<Runs?>(nil)

    @usableFromInline init(system: LinkSystem) { self.system = system }

    @inlinable var written: Runs {
        guard let runs = runs.withLock({ $0 }) else { preconditionFailure("A linked actor was woken before it was made.") }
        return runs
    }

    /// Wakes the actor on a task of its own: for a start, where no task is running.
    @inlinable public func wake() {
        if pending.add(1) == 0 { start(written) }
    }

    /// Wakes the actor on the caller's task, as `await other.method()` does: the caller hops to the actor, which takes
    /// one pass (with that pass's own hand-offs, each also one pass), and hops back. Nothing happens when the actor is
    /// already awake. If the actor still has work after its pass, the rest runs on a task of its own, so a callee
    /// that never goes quiet can't keep its caller, and every actor behind it, from running.
    @inlinable nonisolated(nonsending) public func handOff() async {
        guard pending.add(1) == 0 else { return }
        let runs = written
        if await runs.once() { return }
        // Still awake, so no other wake starts a run: this task owns the rest.
        start(runs)
    }

    @inlinable func start(_ runs: Runs) {
        let system = system
        system.began()
        Task {
            await runs.drain()
            system.ended()
        }
    }
}

/// The actors a pass gave work to, each once, in the order first woken. One hand-off after the pass covers every
/// send and every removal it made.
@usableFromInline struct LinkWoken: Sendable {
    @usableFromInline var list: [LinkWaker] = []
    @inlinable init() { list.reserveCapacity(4) }
    @inlinable mutating func add(_ waker: LinkWaker) {
        for known in list where known === waker { return }
        list.append(waker)
    }
}

/// The only queue in a running system: the messages on one link, oldest first, owned by the actor that takes them.
///
/// A sender reserves slots before its step runs, so a step runs only when all it may send has room, and fills or
/// gives back the slots when the step ends. A sender that finds no room is remembered and woken when room frees.
public final class Mailbox<Message: Sendable>: Sendable {
    @usableFromInline struct State: Sendable {
        /// A ring: `count` messages from `head`. Grows when full: a step may overfill an empty queue, which the check
        /// reports as `NoQueueOverfill`.
        @usableFromInline var ring: [Message?]
        @usableFromInline var head = 0
        @usableFromInline var count = 0
        /// Slots reserved by steps in progress and not yet filled or given back.
        @usableFromInline var reserved = 0
        /// Reservations refused only because of reserved slots (they would have been taken with none reserved). A
        /// reservation remembers this count; giving it back wakes the waiting senders only if the count moved, so
        /// freeing room nobody was refused wakes nobody.
        @usableFromInline var refusals = 0
        /// Senders refused since the last wake. Only a wake clears it.
        @usableFromInline var blocked: [LinkWaker] = []
        @usableFromInline var receiver: LinkWaker?

        @usableFromInline init(capacity: Int) {
            var size = 1
            while size < max(capacity, 1) { size *= 2 }
            ring = Array(repeating: nil, count: size)
        }

        @inlinable mutating func append(_ message: Message) {
            if count == ring.count {
                var grown = [Message?](repeating: nil, count: ring.count * 2)
                for index in 0..<count { grown[index] = ring[(head + index) & (ring.count - 1)] }
                ring = grown
                head = 0
            }
            ring[(head + count) & (ring.count - 1)] = message
            count += 1
        }

        @inlinable mutating func wakeBlocked(into woken: inout LinkWoken) {
            if blocked.isEmpty { return }
            for waker in blocked { woken.add(waker) }
            blocked.removeAll(keepingCapacity: true)
        }

        /// `AdmissionRules.admitsBatch`, the rule the check and the export use for a send, with the slots other steps
        /// hold counted as queued, so two senders never both take the last slot.
        @inlinable func admits(_ adding: Int, queued: Int, reserved: Int, capacity: Int) -> Bool {
            let before = queued + reserved
            return linkAdmits(before: before, after: before + adding, capacity: capacity)
        }
    }

    public let capacity: Int
    @usableFromInline let state: LinkLock<State>

    public init(capacity: Int) {
        precondition(capacity >= 1, "A link holds at least one message.")
        self.capacity = capacity
        state = LinkLock(State(capacity: capacity))
    }

    @usableFromInline func setReceiver(_ receiver: LinkWaker) {
        state.withLock { $0.receiver = receiver }
    }

    /// The answer of a refused `reserve`.
    @inlinable static var refused: Int { Int.min }

    /// Reserves `adding` slots for `sender`, or remembers `sender` to wake when room frees. `popping`: the step is the
    /// receiver's delivery of this mailbox's front message, which leaves before the step sends, so it is not counted
    /// (as the check counts it). Returns the refusal count to hand back to `release`, or `refused`.
    @inlinable func reserve(_ adding: Int, by sender: LinkWaker, popping: Bool) -> Int {
        state.withLock { state in
            let queued = popping ? state.count - 1 : state.count
            if state.admits(adding, queued: queued, reserved: state.reserved, capacity: capacity) {
                state.reserved += adding
                return state.refusals
            }
            if state.admits(adding, queued: queued, reserved: 0, capacity: capacity) { state.refusals &+= 1 }
            if !state.blocked.contains(where: { $0 === sender }) { state.blocked.append(sender) }
            return Self.refused
        }
    }

    /// Gives back `count` slots of a reservation that `reserve` answered with `since`. The waiting senders are woken
    /// only if a reservation was refused for want of reserved slots while this one was held.
    @inlinable func release(_ count: Int, since: Int, into woken: inout LinkWoken) {
        state.withLock { state in
            state.reserved -= count
            if count > 0 && state.refusals != since { state.wakeBlocked(into: &woken) }
        }
    }

    /// Fills one reserved slot with `message`, and wakes the receiver.
    @inlinable func commit(_ message: Message, into woken: inout LinkWoken) {
        let receiver = state.withLock { state -> LinkWaker? in
            state.reserved -= 1
            state.append(message)
            return state.receiver
        }
        if let receiver { woken.add(receiver) }
    }

    /// The oldest message, left in place.
    @inlinable func front() -> Message? {
        state.withLock { $0.count > 0 ? $0.ring[$0.head] : nil }
    }

    /// Removes the oldest message, and wakes every sender waiting for room.
    @inlinable func pop(into woken: inout LinkWoken) {
        state.withLock { state in
            state.ring[state.head] = nil
            state.head = (state.head + 1) & (state.ring.count - 1)
            state.count -= 1
            state.wakeBlocked(into: &woken)
        }
    }

    /// The messages now, oldest first.
    public var messages: [Message] {
        state.withLock { state in
            (0..<state.count).compactMap { state.ring[(state.head + $0) & (state.ring.count - 1)] }
        }
    }
}

/// One way out of a model: a link to another model's mailbox, with the conversion of what a step emitted into the
/// receiver's input, which the macro writes from the wiring. The mailbox's message type is closed over here, so a send
/// is a call of specialized code.
public struct LinkPort<Send: Sendable>: Sendable {
    @usableFromInline let reserve: @Sendable (Int, LinkWaker, Bool) -> Int
    @usableFromInline let release: @Sendable (Int, Int, inout LinkWoken) -> Void
    @usableFromInline let commit: @Sendable (Send, inout LinkWoken) -> Void
    /// The mailbox, to tell a send into the mailbox that the step's delivery takes from.
    @usableFromInline let mailbox: ObjectIdentifier

    @inlinable public init<Message>(_ mailbox: Mailbox<Message>, _ convert: @escaping @Sendable (Send) -> Message) {
        reserve = { mailbox.reserve($0, by: $1, popping: $2) }
        release = { mailbox.release($0, since: $1, into: &$2) }
        commit = { mailbox.commit(convert($0), into: &$1) }
        self.mailbox = ObjectIdentifier(mailbox)
    }
}
