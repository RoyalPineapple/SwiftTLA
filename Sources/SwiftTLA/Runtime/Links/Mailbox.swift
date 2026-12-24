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

/// The only queue in a running system: the messages on one link, oldest first.
///
/// A sender reserves slots before its step runs, so a step runs only when all it may send has room, and fills or
/// gives back the slots when the step ends. A sender that finds no room is remembered and woken when room frees.
///
/// Most mailboxes have one receiver, the actor that owns them. A mailbox made with an `addressee` carries messages for
/// several receivers, as the checker's composer lets a mailbox do: a member's outbox carries its outputs to its holder
/// and its answers to awaited requests back to whichever caller asked. Each message names its receiver (the wiring's
/// route, written into the message, as `LinkedMessage.receiver` is in the composer), and only the receiver the front
/// message names can take it, so the front stays put until that receiver's step takes it. Whenever a message reaches
/// the front, its receiver is woken.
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
        /// The one receiver, for a mailbox without an addressee.
        @usableFromInline var receiver: LinkWaker?
        /// For a mailbox with an addressee, each receiver by the number its messages name.
        @usableFromInline var receivers: [LinkWaker?] = []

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

        /// The receiver the front message names, for a mailbox with an addressee.
        @inlinable func frontReceiver(_ addressee: @Sendable (Message) -> Int) -> LinkWaker? {
            guard count > 0, let front = ring[head] else { return nil }
            let number = addressee(front)
            return number < receivers.count ? receivers[number] : nil
        }

        /// Removes the front message, and wakes every sender waiting for room.
        @inlinable mutating func removeFront(into woken: inout LinkWoken) {
            ring[head] = nil
            head = (head + 1) & (ring.count - 1)
            count -= 1
            wakeBlocked(into: &woken)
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
    /// The number of the receiver a message is for; nil for a mailbox with one receiver.
    @usableFromInline let addressee: (@Sendable (Message) -> Int)?

    /// A mailbox one actor takes every message from.
    public init(capacity: Int) {
        precondition(capacity >= 1, "A link holds at least one message.")
        self.capacity = capacity
        state = LinkLock(State(capacity: capacity))
        addressee = nil
    }

    /// A mailbox several actors take from: `addressee` reads the number of the receiver a message names, as the
    /// wiring wrote it. Each receiver connects with `LinkInbox(_:as:_:)` under its number.
    public init(capacity: Int, addressee: @escaping @Sendable (Message) -> Int) {
        precondition(capacity >= 1, "A link holds at least one message.")
        self.capacity = capacity
        state = LinkLock(State(capacity: capacity))
        self.addressee = addressee
    }

    /// The mailbox, as an observer names it (`LinkObservedStep`).
    public var id: ObjectIdentifier { ObjectIdentifier(self) }

    @usableFromInline func setReceiver(_ receiver: LinkWaker) {
        precondition(addressee == nil, "A mailbox with an addressee takes each receiver by its number.")
        state.withLock { $0.receiver = receiver }
    }

    @usableFromInline func setReceiver(_ receiver: LinkWaker, as number: Int) {
        precondition(addressee != nil, "A mailbox with one receiver takes no numbers.")
        state.withLock { state in
            while state.receivers.count <= number { state.receivers.append(nil) }
            state.receivers[number] = receiver
        }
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

    /// `commit` on a mailbox with an addressee: wakes the receiver the front message names.
    @inlinable func commitShared(_ message: Message, into woken: inout LinkWoken) {
        guard let addressee else { preconditionFailure("A mailbox with one receiver takes no numbers.") }
        let receiver = state.withLock { state -> LinkWaker? in
            state.reserved -= 1
            state.append(message)
            return state.frontReceiver(addressee)
        }
        if let receiver { woken.add(receiver) }
    }

    /// The oldest message, left in place.
    @inlinable func front() -> Message? {
        state.withLock { $0.count > 0 ? $0.ring[$0.head] : nil }
    }

    /// The oldest message if it names receiver `number` (a mailbox with an addressee), left in place.
    @inlinable func front(for number: Int) -> Message? {
        guard let addressee else { preconditionFailure("A mailbox with one receiver takes no numbers.") }
        return state.withLock { state in
            guard state.count > 0, let front = state.ring[state.head], addressee(front) == number else { return nil }
            return front
        }
    }

    /// Removes the oldest message, and wakes every sender waiting for room.
    @inlinable func pop(into woken: inout LinkWoken) {
        state.withLock { $0.removeFront(into: &woken) }
    }

    /// `pop` on a mailbox with an addressee: also wakes the receiver of the message now at the front.
    @inlinable func popShared(into woken: inout LinkWoken) {
        _ = popShared(into: &woken, numbering: nil)
    }

    /// `pop` or `popShared`, for an observed step that sends nothing: takes the system's next step number (from
    /// `numbering`) in the same hold of the mailbox's lock as the removal, so the number orders the removal against
    /// every other step's use of this mailbox. Returns the number.
    @inlinable func popNumbered(into woken: inout LinkWoken, by numbering: LinkCounter) -> Int {
        if addressee != nil { return popShared(into: &woken, numbering: numbering) }
        return state.withLock { state in
            state.removeFront(into: &woken)
            return numbering.add(1) &+ 1
        }
    }

    @inlinable func popShared(into woken: inout LinkWoken, numbering: LinkCounter?) -> Int {
        guard let addressee else { preconditionFailure("A mailbox with one receiver takes no numbers.") }
        let (next, number) = state.withLock { state -> (LinkWaker?, Int) in
            state.removeFront(into: &woken)
            return (state.frontReceiver(addressee), numbering.map { $0.add(1) &+ 1 } ?? 0)
        }
        if let next { woken.add(next) }
        return number
    }

    /// The messages now, oldest first.
    public var messages: [Message] {
        state.withLock { state in
            (0..<state.count).compactMap { state.ring[(state.head + $0) & (state.ring.count - 1)] }
        }
    }
}

/// What a delivery takes from: the front message for the model, and its removal. A mailbox the model alone takes from
/// is one; a mailbox several models take from is one through `LinkInbox.Shared`. A delivery is written once, generic
/// over this, so a model's own mailbox is called directly, as if nothing else existed.
@usableFromInline protocol LinkTaken<Input> {
    associatedtype Input: Sendable
    /// The front message, if it is for this model.
    func front() -> Input?
    func pop(into woken: inout LinkWoken)
    /// `pop`, numbered for an observer (`Mailbox.popNumbered`).
    func popNumbered(into woken: inout LinkWoken, by numbering: LinkCounter) -> Int
    /// The mailbox, to tell a send into the mailbox that the step's delivery takes from.
    var id: ObjectIdentifier { get }
}

extension Mailbox: LinkTaken {}

/// One way into a model: a mailbox it takes from, and, for a mailbox several models take from, the model's number
/// there and the conversion of a message for it into its input, which the macro writes from the wiring.
public struct LinkInbox<Input: Sendable>: Sendable {
    /// A mailbox several models take from, as this model takes it.
    @usableFromInline final class Shared: LinkTaken, Sendable {
        @usableFromInline let takeFront: @Sendable () -> Input?
        @usableFromInline let takePop: @Sendable (inout LinkWoken) -> Void
        @usableFromInline let takePopNumbered: @Sendable (inout LinkWoken, LinkCounter) -> Int
        @usableFromInline let attach: @Sendable (LinkWaker) -> Void
        @usableFromInline let id: ObjectIdentifier

        @usableFromInline init<Message>(_ mailbox: Mailbox<Message>, as number: Int,
                                        _ take: @escaping @Sendable (Message) -> Input) {
            takeFront = { mailbox.front(for: number).map(take) }
            takePop = { mailbox.popShared(into: &$0) }
            takePopNumbered = { mailbox.popNumbered(into: &$0, by: $1) }
            attach = { mailbox.setReceiver($0, as: number) }
            id = ObjectIdentifier(mailbox)
        }

        @inlinable func front() -> Input? { takeFront() }
        @inlinable func pop(into woken: inout LinkWoken) { takePop(&woken) }
        @inlinable func popNumbered(into woken: inout LinkWoken, by numbering: LinkCounter) -> Int {
            takePopNumbered(&woken, numbering)
        }
    }

    /// The mailbox, when the model alone takes from it. Exactly one of `own` and `shared` is set.
    @usableFromInline let own: Mailbox<Input>?
    @usableFromInline let shared: Shared?

    /// A mailbox the model alone takes from.
    public init(_ mailbox: Mailbox<Input>) {
        precondition(mailbox.addressee == nil, "A mailbox with an addressee is taken from under a number.")
        own = mailbox
        shared = nil
    }

    /// A mailbox several models take from (made with an addressee): the model takes the messages that name
    /// `number`, each as `take` converts it.
    public init<Message>(_ mailbox: Mailbox<Message>, as number: Int, _ take: @escaping @Sendable (Message) -> Input) {
        precondition(mailbox.addressee != nil, "A mailbox with one receiver is taken from whole.")
        own = nil
        shared = Shared(mailbox, as: number, take)
    }
}

/// One way out of a model: a link to another model's mailbox, with the conversion of what a step emitted into the
/// receiver's input, which the macro writes from the wiring. The mailbox's message type is closed over here, so a send
/// is a call of specialized code.
public struct LinkPort<Send: Sendable>: Sendable {
    @usableFromInline let reserve: @Sendable (Int, LinkWaker, Bool) -> Int
    @usableFromInline let release: @Sendable (Int, Int, inout LinkWoken) -> Void
    @usableFromInline let commit: @Sendable (Send, inout LinkWoken) -> Void
    /// `commit`, handing back the message put, for an observer.
    @usableFromInline let commitObserved: @Sendable (Send, inout LinkWoken) -> any Sendable
    /// The mailbox, to tell a send into the mailbox that the step's delivery takes from.
    @usableFromInline let mailbox: ObjectIdentifier

    @inlinable public init<Message>(_ mailbox: Mailbox<Message>, _ convert: @escaping @Sendable (Send) -> Message) {
        reserve = { mailbox.reserve($0, by: $1, popping: $2) }
        release = { mailbox.release($0, since: $1, into: &$2) }
        // Whether the mailbox has one receiver or several is wiring, so it is settled here, not at each send.
        if mailbox.addressee == nil {
            commit = { mailbox.commit(convert($0), into: &$1) }
            commitObserved = { send, woken in
                let message = convert(send)
                mailbox.commit(message, into: &woken)
                return message
            }
        } else {
            commit = { mailbox.commitShared(convert($0), into: &$1) }
            commitObserved = { send, woken in
                let message = convert(send)
                mailbox.commitShared(message, into: &woken)
                return message
            }
        }
        self.mailbox = ObjectIdentifier(mailbox)
    }
}
