/// What a holder's step said on its copies link: a message for the copy `id`, or the copy's removal
/// (`$ms.removeValue(forKey:)`), in its place among the step's sends.
public enum LinkCopyCarry<ID: Hashable & Sendable, Input: Sendable>: Sendable {
    case send(ID, Input)
    case remove(ID)
}

/// What became of one thing a step said on its copies link.
@usableFromInline enum LinkCopyPut {
    /// Put `message` on the copy's inbox, `mailbox`.
    case put(mailbox: ObjectIdentifier, message: any Sendable)
    case removed
    /// The copy's inbox has no room: the step sent without asking `LinkCopyRoom` first, as only a hand-wired model can.
    case noRoom
}

/// Room in the inboxes of a holder's copies, while one of the holder's steps runs. The check reads room in the inbox of
/// the copy a step sends to, and the step waits, like a `#when`, when there is none. The gate puts a send to a copy the
/// step did not insert before the step's first write, so the runtime reads the same room at the send itself: the send
/// says no and the step has changed nothing.
public struct LinkCopyRoom: Sendable {
    @TaskLocal static var current: LinkCopyRoom?
    let links: [LinkCopiesRoom]
    /// The holder's actor, woken when a copy's inbox it found full frees room.
    let holder: LinkWaker
    /// Set when a send found no room: the step waits, and is not a message the model refused.
    let waited = LinkLock(false)

    init(_ links: [LinkCopiesRoom], holder: LinkWaker) {
        self.links = links
        self.holder = holder
    }

    /// Whether the copy `id` on the holder's copies link `role` has room for a message. Outside a holder's step in the
    /// app (in the check, which reads room after the step) it has.
    public static func admits(_ role: String, copy id: AnyHashable) -> Bool {
        guard let current, let link = current.links.first(where: { $0.role == role }) else { return true }
        if link.admits(id, current.holder) { return true }
        current.waited.withLock { $0 = true }
        return false
    }
}

/// One copies link's room: `admits` reads it for a copy, by its id, and remembers the holder to wake if it is full.
@usableFromInline struct LinkCopiesRoom: Sendable {
    @usableFromInline let role: String
    @usableFromInline let admits: @Sendable (AnyHashable, LinkWaker) -> Bool
}

/// One holder's copies link at run time (`@Linked var ms: [MemberID<M>: M]`): each copy runs on an actor of its own,
/// with an inbox and an outbox, from the step in which the holder inserts it to the step that removes it, as the
/// composer composes it (`LinkedComposition.linkCopies`). The holder takes from every copy's outbox through one
/// delivery (`outboxes`). Only the holder's actor touches it: its steps put and remove holding the system's publishing
/// lock, and its deliveries take.
public final class LinkCopies<Holder: _LinkedModel>: Sendable {
    /// The holder's link the copies are on.
    @usableFromInline let port: Int
    @usableFromInline let outboxes: LinkCopyOutboxes<Holder._Input>
    /// Puts what a step said on the link: a send into its copy's inbox, starting the copy if the step inserted it.
    @usableFromInline let put: @Sendable (Holder._Said, Holder, inout LinkWoken) -> LinkCopyPut
    /// After a step: starts each copy the holder holds that does not run yet.
    @usableFromInline let start: @Sendable (Holder, inout LinkWoken) -> Void
    /// Room in the copies' inboxes, for a send in the holder's step (`LinkCopyRoom`).
    @usableFromInline let room: LinkCopiesRoom
    /// The copies running now, each with its id and its model, for a test that reads the state.
    public let running: @Sendable () async -> [(id: AnyHashable, value: any Sendable)]
    /// Every copy started so far, removed ones too, with its mailboxes, for an observer that names them.
    public let mailboxes: @Sendable () -> [(id: AnyHashable, inbox: ObjectIdentifier, outbox: ObjectIdentifier)]

    /// The copies link on the holder's link `port`. `held` reads the copies a value of the holder holds, each as
    /// inserted; `carries` reads a thing the holder said on the link; `delivers` makes a copy's output the holder's
    /// input (its `@Outputs(of:)` method with the copy's id). Each copy's inbox and outbox hold `capacity` messages.
    /// `given` wires the links the holder gives each copy at its insert (`M(svc: \Self.$svc)`): the mailboxes it
    /// also takes from, after its own inbox, and its links after its outbox, numbered as its `LinkSlots` number them.
    public init<ID: Hashable & Sendable, Copy: _LinkedModel>(
        port: Int, role: String, capacity: Int, in system: LinkSystem,
        held: @escaping @Sendable (Holder) -> [ID: Copy],
        carries: @escaping @Sendable (Holder._Said) -> LinkCopyCarry<ID, Copy._Input>,
        delivers: @escaping @Sendable (ID, Copy._Said) -> Holder._Input,
        given: @escaping @Sendable (ID) -> LinkCopyGiven<Copy> = { _ in LinkCopyGiven() }
    ) {
        typealias Live = LinkCopiesLive<ID, Copy>
        let outboxes = LinkCopyOutboxes<Holder._Input>(system: system)
        let live = LinkLock(Live())
        self.port = port
        self.outboxes = outboxes
        let started: @Sendable (ID, Copy, inout LinkWoken) -> Live.Copy = { id, value, woken in
            let inbox = LinkChannel<Copy._Input>(capacity: capacity, in: system)
            let outbox = LinkChannel<Holder._Input>(capacity: capacity, in: system)
            let links = given(id)
            let actor = LinkedActor(value, name: "\(role)[\(id)]", system: system,
                                    inboxes: [LinkInbox(inbox)] + links.inboxes,
                                    ports: [LinkPort(outbox) { delivers(id, $0) }] + links.ports)
            outboxes.add(outbox)
            let copy = Live.Copy(actor: actor, inbox: inbox, outbox: outbox.id)
            live.withLock { live in
                live.copies[id] = copy
                live.started.append((id, inbox.id, outbox.id))
            }
            woken.add(actor.waker)
            return copy
        }
        put = { said, holder, woken in
            switch carries(said) {
            case .remove(let id):
                let removed = live.withLock { live in
                    live.puts[id] = nil
                    return live.copies.removeValue(forKey: id)
                }
                guard let removed else { return .removed }
                removed.actor.retire()
                outboxes.remove(removed.outbox)
                return .removed
            case .send(let id, let input):
                let copy: Live.Copy
                if let running = live.withLock({ $0.copies[id] }) {
                    copy = running
                } else {
                    guard let value = held(holder)[id] else { preconditionFailure("A holder sent to a copy it does not hold.") }
                    copy = started(id, value, &woken)
                }
                // Room as the check reads it: the step's sends to this copy, against its inbox before the step.
                let waiting = copy.inbox.messages.count
                let admits = live.withLock { live in
                    let before = live.puts[id]?.before ?? waiting
                    let sent = (live.puts[id]?.sent ?? 0) + 1
                    live.puts[id] = (before, sent)
                    return AdmissionRules.hasRoom(queued: before, adding: sent, reserved: 0, capacity: capacity)
                }
                guard admits else { return .noRoom }
                copy.inbox.commit(input, into: &woken)
                return .put(mailbox: copy.inbox.id, message: input)
            }
        }
        // A copy the step inserts has no inbox yet: it starts empty, so it has room.
        room = LinkCopiesRoom(role: role) { key, holder in
            guard let id = key.base as? ID, let copy = live.withLock({ $0.copies[id] }) else { return true }
            return copy.inbox.hasRoom(for: 1, after: 0, by: holder)
        }
        start = { holder, woken in
            let running = live.withLock { live in
                live.puts.removeAll(keepingCapacity: true)
                return Set(live.copies.keys)
            }
            for (id, value) in held(holder) where !running.contains(id) { _ = started(id, value, &woken) }
        }
        mailboxes = { live.withLock { $0.started.map { (AnyHashable($0.id), $0.inbox, $0.outbox) } } }
        running = {
            var result: [(id: AnyHashable, value: any Sendable)] = []
            for (id, copy) in live.withLock({ $0.copies }) { result.append((AnyHashable(id), await copy.actor.model)) }
            return result
        }
    }
}

/// The links a holder gives one of its copies: the mailboxes the copy takes from besides its own inbox (a mailbox it
/// shares, for answers it awaits), and its links besides its outbox.
public struct LinkCopyGiven<Copy: _LinkedModel>: Sendable {
    public var inboxes: [LinkInbox<Copy._Input>]
    public var ports: [LinkPort<Copy._Said>]

    public init(inboxes: [LinkInbox<Copy._Input>] = [], ports: [LinkPort<Copy._Said>] = []) {
        self.inboxes = inboxes
        self.ports = ports
    }
}

/// The copies of one link that run now, by id, and what the step in progress has sent each.
struct LinkCopiesLive<ID: Hashable & Sendable, Model: _LinkedModel>: Sendable {
    struct Copy: Sendable {
        let actor: LinkedActor<Model>
        let inbox: LinkChannel<Model._Input>
        let outbox: ObjectIdentifier
    }
    var copies: [ID: Copy] = [:]
    var puts: [ID: (before: Int, sent: Int)] = [:]
    var started: [(id: ID, inbox: ObjectIdentifier, outbox: ObjectIdentifier)] = []
}

/// The outboxes of one holder's copies, taken as one delivery: the front of the first outbox with a message, from the
/// one after the outbox taken from last, so every copy's output is taken in turn.
@usableFromInline final class LinkCopyOutboxes<Input: Sendable>: LinkTaken, Sendable {
    @usableFromInline struct Boxes: Sendable {
        @usableFromInline var boxes: [LinkChannel<Input>] = []
        @usableFromInline var next = 0
        /// The outbox `front` read from.
        @usableFromInline var chosen = 0
        @usableFromInline var receiver: LinkWaker?
    }
    @usableFromInline let state = LinkLock(Boxes())
    @usableFromInline let system: LinkSystem
    /// The outbox `front` read from, as a delivery names the mailbox it takes from.
    @usableFromInline var id: ObjectIdentifier {
        state.withLock { $0.chosen < $0.boxes.count ? $0.boxes[$0.chosen].id : ObjectIdentifier(self) }
    }

    init(system: LinkSystem) { self.system = system }

    func attach(_ waker: LinkWaker) {
        let boxes = state.withLock { state in
            state.receiver = waker
            return state.boxes
        }
        for box in boxes { box.setReceiver(waker) }
    }

    func add(_ box: LinkChannel<Input>) {
        let receiver = state.withLock { state in
            state.boxes.append(box)
            return state.receiver
        }
        if let receiver { box.setReceiver(receiver) }
    }

    func remove(_ outbox: ObjectIdentifier) {
        state.withLock { state in
            guard let index = state.boxes.firstIndex(where: { $0.id == outbox }) else { return }
            state.boxes.remove(at: index)
            if state.next > index { state.next -= 1 }
            if state.next >= state.boxes.count { state.next = 0 }
        }
    }

    @inlinable func front() -> Input? {
        state.withLock { state in
            var offset = 0
            while offset < state.boxes.count {
                let index = (state.next + offset) % state.boxes.count
                if let message = state.boxes[index].front() {
                    state.chosen = index
                    return message
                }
                offset += 1
            }
            return nil
        }
    }

    @inlinable func pop(into woken: inout LinkWoken) {
        let box = state.withLock { state in
            defer { state.next = (state.chosen + 1) % state.boxes.count }
            return state.boxes[state.chosen]
        }
        box.pop(into: &woken)
    }

    @inlinable func popNumbered(into woken: inout LinkWoken, by numbering: LinkCounter) -> Int {
        let box = state.withLock { state in
            defer { state.next = (state.chosen + 1) % state.boxes.count }
            return state.boxes[state.chosen]
        }
        return box.popNumbered(into: &woken, by: numbering)
    }
}

extension LinkPort {
    /// A holder's copies link (`LinkCopies`): its room is read on the copy each send names, as the step publishes.
    public static func copies(in system: LinkSystem) -> LinkPort { LinkPort(copiesIn: system) }

    @usableFromInline init(copiesIn system: LinkSystem) {
        hasRoom = { _, _, _ in true }
        commit = { _, _ in preconditionFailure("A send to a copy is put through its LinkCopies.") }
        commitObserved = { _, _ in preconditionFailure("A send to a copy is put through its LinkCopies.") }
        mailbox = ObjectIdentifier(LinkCopiesMark.self)
        self.system = system
    }
}

private enum LinkCopiesMark {}
