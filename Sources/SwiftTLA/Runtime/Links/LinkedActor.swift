/// Why a running system of linked models stopped.
public enum LinkStop: Error, Equatable, Sendable {
    /// A model refused the message at the front of its mailbox. The check reports this as `NoUnacceptedMessage`, so it
    /// happens only in a configuration the check did not run.
    case unacceptedMessage(model: String)
    /// The system took `SystemScheduling.maximumInsideSteps` steps since it was last quiet, and could take another.
    case stillRunning(model: String)
}

/// What every actor of one running system shares: how many runs are in flight (for `settle`), the steps taken since
/// the system was last quiet (the budget), and whether a step stopped the system.
public final class LinkSystem: Sendable {
    struct Flight: Sendable {
        var inFlight = 0
        var waiting: [CheckedContinuation<Void, Never>] = []
        var stop: LinkStop?
    }

    private let flight = LinkLock(Flight())
    @usableFromInline let steps = LinkCounter(0)
    /// How many times the system has gone quiet. Steps an actor took before then and has not added are dropped.
    @usableFromInline let quietTimes = LinkCounter(0)
    @usableFromInline let stoppedFlag = LinkCounter(0)
    /// Held for the whole of a step that sends: it reserves room, runs on the actor's own model, then publishes (takes
    /// its message, puts every send, gives back unused room). So every other actor sees such a step whole or not at
    /// all, as the check does: a step never shows one mailbox's send before another's. One acquisition costs less than
    /// the two a reserve-then-publish split needs. A step that sends nothing needs no lock: it changes only its own
    /// model and the head of a mailbox whose front only it takes. It holds the number of sending steps published.
    @usableFromInline let publishing = LinkLock(0)
    /// Hears every step (`LinkObservedStep`). When nil, a pass pays one branch for it, and a step nothing.
    @usableFromInline let observer: LinkObserver?
    /// With an observer, the number of steps taken: every step's `LinkObservedStep.sequence`. A step that sends takes
    /// its number holding `publishing`, after its reservations and before it publishes; a step that sends nothing
    /// takes it where it takes effect (a delivery, in the hold of its mailbox's lock that removes its message).
    @usableFromInline let numbering = LinkCounter(0)
    @inlinable static var stepChunk: Int { 1024 }

    /// A system; `observer`, if given, hears every step its actors take.
    public init(observer: LinkObserver? = nil) { self.observer = observer }

    @usableFromInline func began() { flight.withLock { $0.inFlight += 1 } }

    @usableFromInline func ended() {
        let resumed = flight.withLock { flight -> [CheckedContinuation<Void, Never>] in
            flight.inFlight -= 1
            guard flight.inFlight == 0 else { return [] }
            // Every run has ended, and each added its steps before it did: the system is quiet.
            steps.store(0)
            _ = quietTimes.add(1)
            defer { flight.waiting = [] }
            return flight.waiting
        }
        for continuation in resumed { continuation.resume() }
    }

    /// The budget left as of the last steps added.
    @inlinable @inline(__always) func stepsLeft() -> Int { linkMaximumSteps() &- steps.load() }

    /// Adds a pass's steps. True: the system may take no more (`SystemScheduling.continuesRun`).
    @inlinable @inline(__always) func count(_ taken: Int) -> Bool {
        !linkContinues(taken: steps.add(taken) &+ taken)
    }

    @usableFromInline func stop(_ reason: LinkStop) {
        flight.withLock { if $0.stop == nil { $0.stop = reason } }
        stoppedFlag.store(1)
    }

    /// Why the system stopped, if a step stopped it.
    public var stopReason: LinkStop? { flight.withLock { $0.stop } }

    @inlinable var stopped: Bool { stoppedFlag.load() != 0 }

    /// Waits until no actor has a step it can take: every message is taken, or waits for room that will not come.
    /// Throws why the system stopped, if a step stopped it.
    public func settle() async throws(LinkStop) {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now = flight.withLock { flight -> Bool in
                if flight.inFlight == 0 { return true }
                flight.waiting.append(continuation)
                return false
            }
            if now { continuation.resume() }
        }
        if let stop = stopReason { throw stop }
    }
}

/// One model running on an actor of its own. It takes its process turns and the messages that arrive in its
/// mailboxes, in the order `SystemScheduling` gives, until none can run, then sleeps until a message or freed room
/// wakes it.
///
/// The hot path is `@inlinable`, so it is specialized for the model where the actor is made, and a pass is one
/// mutating call on a struct the actor holds (`LinkedCore.pass`): a step is the author's method on the model in place.
public final actor LinkedActor<Model: _LinkedModel> {
    @usableFromInline var core: LinkedCore<Model>
    /// The model now.
    public var model: Model { core.model }
    /// What mailboxes and other actors wake this one by.
    public nonisolated let waker: LinkWaker

    @inlinable public init(_ model: Model, name: String, system: LinkSystem) {
        let waker = LinkWaker(system: system)
        self.waker = waker
        core = LinkedCore(model: model, name: name, system: system, waker: waker)
        waker.runs.withLock {
            $0 = LinkWaker.Runs(drain: { await self.drain() }, once: { await self.once() })
        }
    }

    /// Wiring, before the system starts: the mailboxes this actor takes from (alone, or with others, each message
    /// naming its receiver), and its links, numbered as the model's `LinkSlots` number them. Its deliveries are its
    /// steps after its turns: those of the mailboxes it alone takes from, then those of the ones it shares, each in the
    /// order given.
    public func connect(inboxes: [LinkInbox<Model._Input>], ports: [LinkPort<Model._Said>]) {
        core.inboxes = inboxes.compactMap(\.own)
        core.shared = inboxes.compactMap(\.shared)
        core.ports = ports
        core.held = Array(repeating: 0, count: ports.count)
        core.used = Array(repeating: 0, count: ports.count)
        core.count = core.turns.count + inboxes.count
        core.last = core.count
        core.order = Model._strong ? (0..<core.count).map { $0 + 1 } : []
        for inbox in core.inboxes { inbox.setReceiver(waker) }
        for inbox in core.shared { inbox.attach(waker) }
    }

    /// Starts the actor: it takes what it can now, on a task of its own.
    public nonisolated func start() { waker.wake() }

    /// Passes until no wake arrived during one, then the actor sleeps. It is `once()` repeated, written out: an async
    /// call per pass cost about 200 ns a message at capacity 1.
    @inlinable func drain() async {
        while true {
            let seen = waker.pending.load()
            core.pass()
            var index = 0
            while index < core.woken.list.count {
                let next = core.woken.list[index]
                index += 1
                if next !== waker { await next.handOff() }
            }
            core.woken.list.removeAll(keepingCapacity: true)
            if waker.pending.exchange(expected: seen, desired: 0) { return }
        }
    }

    /// One pass, then a hand-off to each actor it woke (each one pass). True: no wake arrived meanwhile, and the actor
    /// went to sleep.
    @inlinable func once() async -> Bool {
        let seen = waker.pending.load()
        core.pass()
        // The pass is over, so the actor may suspend: hand off to each actor it woke, in the order first woken.
        var index = 0
        while index < core.woken.list.count {
            let next = core.woken.list[index]
            index += 1
            if next !== waker { await next.handOff() }
        }
        core.woken.list.removeAll(keepingCapacity: true)
        return waker.pending.exchange(expected: seen, desired: 0)
    }
}

/// An actor's state and its steps: everything a pass touches, in one struct the actor owns.
@usableFromInline struct LinkedCore<Model: _LinkedModel> {
    /// The model, which every step takes in place.
    @usableFromInline var model: Model
    /// The mailboxes the actor alone takes from, and those it shares with other actors.
    @usableFromInline var inboxes: [Mailbox<Model._Input>] = []
    @usableFromInline var shared: [LinkInbox<Model._Input>.Shared] = []
    @usableFromInline var ports: [LinkPort<Model._Said>] = []
    /// How many steps the actor has, numbered from 1 as `SystemScheduling` numbers them: the model's turns, then one
    /// delivery for each mailbox.
    @usableFromInline var count: Int
    /// The step that ran last, which is all round robin reads (`SystemScheduling.roundRobinStep`).
    @usableFromInline var last: Int
    /// For `@Fair(.strong)`, every step once, the one that ran longest ago first.
    @usableFromInline var order: [Int]
    @usableFromInline var out: [Model._Said] = []
    /// For each link the step in progress reserved on, what `reserve` answered, for its release.
    @usableFromInline var held: [Int] = []
    /// For each link, what the step being published has sent there so far.
    @usableFromInline var used: [Int] = []
    /// The model's turns, listed once from its first value.
    @usableFromInline let turns: [Model._Turn]
    /// The actors this one's steps gave work to, woken when the pass ends.
    @usableFromInline var woken = LinkWoken()
    @usableFromInline let waker: LinkWaker
    @usableFromInline let system: LinkSystem
    /// Whether the system has an observer.
    @usableFromInline let observed: Bool
    @usableFromInline let name: String
    /// Steps this actor took since the system was last quiet (`quietSeen`) and has not yet added to the system's.
    @usableFromInline var unadded = 0
    @usableFromInline var quietSeen = 0

    @inlinable init(model: Model, name: String, system: LinkSystem, waker: LinkWaker) {
        self.model = model
        self.name = name
        self.system = system
        observed = system.observer != nil
        self.waker = waker
        turns = model._turnList
        count = turns.count
        last = count
        order = Model._strong ? (0..<count).map { $0 + 1 } : []
        out.reserveCapacity(4)
    }

    /// Takes steps in `SystemScheduling`'s order until none can run: round robin after the step that ran last, or for
    /// `@Fair(.strong)` the one that ran longest ago first. Never suspends.
    @inlinable mutating func pass() {
        // Whether anyone listens is settled once a pass, so the steps of an unobserved system test nothing for it.
        if observed { pass(LinkObserved.self) } else { pass(LinkUnobserved.self) }
    }

    @inlinable mutating func pass<Observing: LinkObserving>(_: Observing.Type) {
        if system.stopped || count == 0 { return }
        // The budget counts the whole system's steps since it was last quiet. The actor adds its own in chunks: when it
        // has a chunk, or when they would use up what is left, so one actor alone stops at exactly the limit.
        let quiet = system.quietTimes.load()
        if quiet != quietSeen { quietSeen = quiet; unadded = 0 }
        var allowance = min(system.stepsLeft(), LinkSystem.stepChunk) - unadded
        var offset = 0
        var trying = Model._strong ? linkTryingOrder(order, oldestFirst: true) : []
        while offset < count {
            let step = Model._strong ? trying[offset] : linkRoundRobinStep(last: last, offset: offset, count: count)
            guard run(step, Observing.self) else { offset += 1; continue }
            if system.stopped { return }
            if Model._strong {
                order = linkAfterRunning(step, in: order)
                trying = linkTryingOrder(order, oldestFirst: true)
            }
            last = step
            offset = 0
            unadded += 1
            allowance -= 1
            if allowance <= 0 {
                let reached = system.count(unadded)
                unadded = 0
                if reached { system.stop(.stillRunning(model: name)); return }
                allowance = min(system.stepsLeft(), LinkSystem.stepChunk)
            }
        }
    }

    /// Runs step `step` (from 1) if it can run. True: it ran.
    @inlinable mutating func run<Observing: LinkObserving>(_ step: Int, _: Observing.Type) -> Bool {
        if step <= turns.count { return runTurn(turns[step - 1], index: step - 1, Observing.self) }
        let delivery = step - 1 - turns.count
        if delivery < inboxes.count { return deliver(from: inboxes[delivery], Observing.self) }
        return deliver(from: shared[delivery - inboxes.count], Observing.self)
    }

    /// Runs `turn`, the model's turn `index` (from 0), if it can run.
    @inlinable mutating func runTurn<Observing: LinkObserving>(
        _ turn: Model._Turn, index: Int, _: Observing.Type
    ) -> Bool {
        let most = Model._sends(turn)
        if most.sendsNothing {
            if Observing.observed, let observer = system.observer { return observedSilentTurn(index, observer) }
            guard model._take(turn) else { return false }
            precondition(model._said.isEmpty, "A step sent more than its send sites allow.")
            return true
        }
        return system.publishing.withLock { published in
            guard reserve(most, popping: nil) else { return false }
            guard model._take(turn) else { release(most); return false }
            published &+= 1
            var puts: Puts = []
            let number = Observing.observed ? system.numbering.add(1) &+ 1 : 0
            publish(most, popping: Mailbox<Model._Input>?.none, Observing.self, puts: &puts)
            if Observing.observed, let observer = system.observer {
                observer(LinkObservedStep(sequence: number, actor: name, step: .turn(index: index, turn: turn),
                                          puts: puts))
            }
            return true
        }
    }

    @inlinable mutating func deliver<Inbox: LinkTaken<Model._Input>, Observing: LinkObserving>(
        from inbox: Inbox, _: Observing.Type
    ) -> Bool {
        // Only this actor takes the front message when it names this actor, so it stays put until this step takes it.
        guard let message = inbox.front() else { return false }
        let most = Model._sends(message)
        if most.sendsNothing {
            if Observing.observed, let observer = system.observer {
                return observedSilentDelivery(message, from: inbox, observer)
            }
            // The step changes only this model and the head of the mailbox, whose front only this actor takes, and
            // which no other actor's step reads but for room (or to see the front is not its own), so it needs no
            // publishing lock: it is whole the moment it takes the message.
            guard model._apply(message) else {
                system.stop(.unacceptedMessage(model: name))
                return false
            }
            precondition(model._said.isEmpty, "A step sent more than its send sites allow.")
            inbox.pop(into: &woken)
            return true
        }
        let taken = system.publishing.withLock { published -> Bool? in
            guard reserve(most, popping: inbox.id) else { return false }
            guard model._apply(message) else { release(most); return nil }
            published &+= 1
            var puts: Puts = []
            let number = Observing.observed ? system.numbering.add(1) &+ 1 : 0
            publish(most, popping: inbox, Observing.self, puts: &puts)
            if Observing.observed, let observer = system.observer {
                observer(LinkObservedStep(sequence: number, actor: name,
                                          step: .delivery(mailbox: inbox.id, message: message), puts: puts))
            }
            return true
        }
        guard let taken else {
            system.stop(.unacceptedMessage(model: name))
            return false
        }
        return taken
    }

    /// A turn that sends nothing, with an observer. It changes only its own model, so any number taken while it runs
    /// orders it soundly.
    @inlinable mutating func observedSilentTurn(_ index: Int, _ observer: LinkObserver) -> Bool {
        guard model._take(turns[index]) else { return false }
        precondition(model._said.isEmpty, "A step sent more than its send sites allow.")
        let number = system.numbering.add(1) &+ 1
        observer(LinkObservedStep(sequence: number, actor: name, step: .turn(index: index, turn: turns[index]),
                                  puts: []))
        return true
    }

    /// A delivery that sends nothing, with an observer. It takes its number with the removal of its message, its only
    /// effect another actor can see.
    @inlinable mutating func observedSilentDelivery<Inbox: LinkTaken<Model._Input>>(
        _ message: Model._Input, from inbox: Inbox, _ observer: LinkObserver
    ) -> Bool {
        guard model._apply(message) else {
            system.stop(.unacceptedMessage(model: name))
            return false
        }
        precondition(model._said.isEmpty, "A step sent more than its send sites allow.")
        let number = inbox.popNumbered(into: &woken, by: system.numbering)
        observer(LinkObservedStep(sequence: number, actor: name, step: .delivery(mailbox: inbox.id, message: message),
                                  puts: []))
        return true
    }

    /// What an observed step put, per mailbox, in the order it first put on each.
    @usableFromInline typealias Puts = [(mailbox: ObjectIdentifier, messages: [any Sendable])]

    /// Ends a step that ran: removes the message it took, fills the reserved slots with what it emitted, and gives back
    /// the slots it did not use. Observed, it also adds each message it put to `puts`.
    @inlinable mutating func publish<Inbox: LinkTaken<Model._Input>, Observing: LinkObserving>(
        _ most: LinkSlots, popping inbox: Inbox?, _: Observing.Type, puts: inout Puts
    ) {
        if let inbox { inbox.pop(into: &woken) }
        // Take what the step emitted out of the model's slot; the slot gets back the empty buffer, so no step allocates.
        swap(&out, &model._said)
        defer { out.removeAll(keepingCapacity: true) }
        if most.sendsNothing {
            precondition(out.isEmpty, "A step sent more than its send sites allow.")
            return
        }
        for port in used.indices { used[port] = 0 }
        for send in out {
            let port = Model._port(send)
            used[port] += 1
            precondition(used[port] <= most[port], "A step sent more than its send sites allow.")
            if Observing.observed {
                let message = ports[port].commitObserved(send, &woken)
                if let known = puts.firstIndex(where: { $0.mailbox == ports[port].mailbox }) {
                    puts[known].messages.append(message)
                } else {
                    puts.append((ports[port].mailbox, [message]))
                }
            } else {
                ports[port].commit(send, &woken)
            }
        }
        for port in ports.indices where most[port] > used[port] {
            ports[port].release(most[port] - used[port], held[port], &woken)
        }
    }

    /// Reserves the step's slots on every link. `popping`: the step is a delivery from this mailbox, whose front
    /// message leaves before the step sends (the check counts the queue without it).
    @inlinable mutating func reserve(_ most: LinkSlots, popping popped: ObjectIdentifier?) -> Bool {
        if most.sendsNothing { return true }
        for port in ports.indices where most[port] > 0 {
            let since = ports[port].reserve(most[port], waker, ports[port].mailbox == popped)
            if since == Mailbox<Model._Input>.refused {
                for earlier in 0..<port where most[earlier] > 0 {
                    ports[earlier].release(most[earlier], held[earlier], &woken)
                }
                return false
            }
            held[port] = since
        }
        return true
    }

    @inlinable mutating func release(_ most: LinkSlots) {
        for port in ports.indices where most[port] > 0 { ports[port].release(most[port], held[port], &woken) }
    }
}
