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
    /// model and the head of its own mailbox. It holds the number of sending steps published.
    @usableFromInline let publishing = LinkLock(0)
    @inlinable static var stepChunk: Int { 1024 }

    public init() {}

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
public final actor LinkedActor<Model: _LinkedRunnable> {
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

    /// Wiring, before the system starts: the mailboxes this actor takes from, and its links, numbered as the model's
    /// `LinkSlots` number them.
    public func connect(inboxes: [Mailbox<Model._LinkInput>], ports: [LinkPort<Model._LinkSend>]) {
        core.inboxes = inboxes
        core.ports = ports
        core.held = Array(repeating: 0, count: ports.count)
        core.used = Array(repeating: 0, count: ports.count)
        core.count = Model._linkTurns.count + inboxes.count
        core.last = core.count
        core.order = Model._linkStrong ? (0..<core.count).map { $0 + 1 } : []
        for inbox in inboxes { inbox.setReceiver(waker) }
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
@usableFromInline struct LinkedCore<Model: _LinkedRunnable> {
    /// The model, which every step takes in place.
    @usableFromInline var model: Model
    @usableFromInline var inboxes: [Mailbox<Model._LinkInput>] = []
    @usableFromInline var ports: [LinkPort<Model._LinkSend>] = []
    /// How many steps the actor has, numbered from 1 as `SystemScheduling` numbers them: the model's turns, then one
    /// delivery for each mailbox.
    @usableFromInline var count: Int
    /// The step that ran last, which is all round robin reads (`SystemScheduling.roundRobinStep`).
    @usableFromInline var last: Int
    /// For `@Fair(.strong)`, every step once, the one that ran longest ago first.
    @usableFromInline var order: [Int]
    @usableFromInline var out: [Model._LinkSend] = []
    /// For each link the step in progress reserved on, what `reserve` answered, for its release.
    @usableFromInline var held: [Int] = []
    /// For each link, what the step being published has sent there so far.
    @usableFromInline var used: [Int] = []
    @usableFromInline let turns = Model._linkTurns
    /// The actors this one's steps gave work to, woken when the pass ends.
    @usableFromInline var woken = LinkWoken()
    @usableFromInline let waker: LinkWaker
    @usableFromInline let system: LinkSystem
    @usableFromInline let name: String
    /// Steps this actor took since the system was last quiet (`quietSeen`) and has not yet added to the system's.
    @usableFromInline var unadded = 0
    @usableFromInline var quietSeen = 0

    @inlinable init(model: Model, name: String, system: LinkSystem, waker: LinkWaker) {
        self.model = model
        self.name = name
        self.system = system
        self.waker = waker
        count = Model._linkTurns.count
        last = count
        order = Model._linkStrong ? (0..<count).map { $0 + 1 } : []
        out.reserveCapacity(4)
    }

    /// Takes steps in `SystemScheduling`'s order until none can run: round robin after the step that ran last, or for
    /// `@Fair(.strong)` the one that ran longest ago first. Never suspends.
    @inlinable mutating func pass() {
        if system.stopped || count == 0 { return }
        // The budget counts the whole system's steps since it was last quiet. The actor adds its own in chunks: when it
        // has a chunk, or when they would use up what is left, so one actor alone stops at exactly the limit.
        let quiet = system.quietTimes.load()
        if quiet != quietSeen { quietSeen = quiet; unadded = 0 }
        var allowance = min(system.stepsLeft(), LinkSystem.stepChunk) - unadded
        var offset = 0
        var trying = Model._linkStrong ? linkTryingOrder(order, oldestFirst: true) : []
        while offset < count {
            let step = Model._linkStrong ? trying[offset] : linkRoundRobinStep(last: last, offset: offset, count: count)
            guard run(step) else { offset += 1; continue }
            if system.stopped { return }
            if Model._linkStrong {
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
    @inlinable mutating func run(_ step: Int) -> Bool {
        if step <= turns.count { return runTurn(turns[step - 1]) }
        return deliver(from: inboxes[step - 1 - turns.count])
    }

    @inlinable mutating func runTurn(_ turn: Model._LinkTurn) -> Bool {
        let most = Model._linkMost(turn)
        out.removeAll(keepingCapacity: true)
        if most.sendsNothing {
            guard model._linkTake(turn, into: &out) else { return false }
            precondition(out.isEmpty, "A step sent more than its send sites allow.")
            return true
        }
        return system.publishing.withLock { published in
            guard reserve(most, popping: nil) else { return false }
            guard model._linkTake(turn, into: &out) else { release(most); return false }
            publish(most, popping: nil)
            published &+= 1
            return true
        }
    }

    @inlinable mutating func deliver(from inbox: Mailbox<Model._LinkInput>) -> Bool {
        // Only this actor takes from its own mailbox, so the front message stays put until this step takes it.
        guard let message = inbox.front() else { return false }
        let most = Model._linkMost(message)
        if most.sendsNothing {
            // The step changes only this model and the head of its own mailbox, which no other actor's step reads but
            // for room, so it needs no publishing lock: it is whole the moment it takes the message.
            out.removeAll(keepingCapacity: true)
            guard model._linkTake(message, into: &out) else {
                system.stop(.unacceptedMessage(model: name))
                return false
            }
            precondition(out.isEmpty, "A step sent more than its send sites allow.")
            inbox.pop(into: &woken)
            return true
        }
        out.removeAll(keepingCapacity: true)
        let taken = system.publishing.withLock { published -> Bool? in
            guard reserve(most, popping: inbox) else { return false }
            guard model._linkTake(message, into: &out) else { release(most); return nil }
            publish(most, popping: inbox)
            published &+= 1
            return true
        }
        guard let taken else {
            system.stop(.unacceptedMessage(model: name))
            return false
        }
        return taken
    }

    /// Ends a step that ran: removes the message it took, fills the reserved slots with what it emitted, and gives back
    /// the slots it did not use.
    @inlinable mutating func publish(_ most: LinkSlots, popping inbox: Mailbox<Model._LinkInput>?) {
        if let inbox { inbox.pop(into: &woken) }
        if most.sendsNothing {
            precondition(out.isEmpty, "A step sent more than its send sites allow.")
            return
        }
        for port in used.indices { used[port] = 0 }
        for send in out {
            let port = Model._linkPort(send)
            used[port] += 1
            precondition(used[port] <= most[port], "A step sent more than its send sites allow.")
            ports[port].commit(send, &woken)
        }
        for port in ports.indices where most[port] > used[port] {
            ports[port].release(most[port] - used[port], held[port], &woken)
        }
    }

    /// Reserves the step's slots on every link. `popping`: the step is a delivery from this mailbox, whose front
    /// message leaves before the step sends (the check counts the queue without it).
    @inlinable mutating func reserve(_ most: LinkSlots, popping inbox: Mailbox<Model._LinkInput>?) -> Bool {
        if most.sendsNothing { return true }
        let popped = inbox.map(ObjectIdentifier.init)
        for port in ports.indices where most[port] > 0 {
            let since = ports[port].reserve(most[port], waker, ports[port].mailbox == popped)
            if since == Mailbox<Model._LinkInput>.refused {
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
