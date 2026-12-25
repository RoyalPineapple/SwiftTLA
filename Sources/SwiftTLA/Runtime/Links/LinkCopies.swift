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
    /// The copy's inbox has no room. The check reads room in the inbox of the copy a step sends to, once the step has
    /// run; the runtime can't, with no undo. Until the gate requires a send to a copy the step did not insert to come
    /// before the step's first write, where it waits for room like a `#when`, the run stops here.
    case noRoom
}

/// One holder's copies link at run time (`@Linked var ms: [MemberID<M>: M]`): each copy runs on an actor of its own,
/// with an inbox and an outbox, from the step in which the holder inserts it to the step that removes it, as the
/// composer composes it (`LinkedComposition.linkCopies`). The holder takes from every copy's outbox through one
/// delivery (`outboxes`). Only the holder's actor touches it: its steps put and remove holding the system's publishing
/// lock, and its deliveries take.
public final class LinkCopies<Holder: _LinkedModel>: @unchecked Sendable {
    /// The holder's link the copies are on.
    @usableFromInline let port: Int
    @usableFromInline let outboxes: LinkCopyOutboxes<Holder._Input>
    /// Puts what a step said on the link: a send into its copy's inbox, starting the copy if the step inserted it.
    @usableFromInline let put: (Holder._Said, Holder, inout LinkWoken) -> LinkCopyPut
    /// After a step: starts each copy the holder holds that does not run yet.
    @usableFromInline let start: (Holder, inout LinkWoken) -> Void
    /// The copies running now, each with its id and its model, for a test that reads the state.
    public let running: @Sendable () async -> [(id: AnyHashable, value: any Sendable)]
    /// Every copy started so far, removed ones too, with its mailboxes, for an observer that names them.
    public let mailboxes: @Sendable () -> [(id: AnyHashable, inbox: ObjectIdentifier, outbox: ObjectIdentifier)]

    /// The copies link on the holder's link `port`. `held` reads the copies a value of the holder holds, each as
    /// inserted; `carries` reads a thing the holder said on the link; `delivers` makes a copy's output the holder's
    /// input (its `@Outputs(of:)` method with the copy's id). Each copy's inbox and outbox hold `capacity` messages.
    public init<ID: Hashable & Sendable, Copy: _LinkedModel>(
        port: Int, role: String, capacity: Int, in system: LinkSystem,
        held: @escaping @Sendable (Holder) -> [ID: Copy],
        carries: @escaping @Sendable (Holder._Said) -> LinkCopyCarry<ID, Copy._Input>,
        delivers: @escaping @Sendable (ID, Copy._Said) -> Holder._Input
    ) {
        let outboxes = LinkCopyOutboxes<Holder._Input>(system: system)
        let live = LinkCopiesLive<ID, Copy, Holder._Input>()
        self.port = port
        self.outboxes = outboxes
        func started(_ id: ID, _ value: Copy, _ woken: inout LinkWoken) -> LinkCopiesLive<ID, Copy, Holder._Input>.Copy {
            let inbox = Mailbox<Copy._Input>(capacity: capacity, in: system)
            let outbox = Mailbox<Holder._Input>(capacity: capacity, in: system)
            let actor = LinkedActor(value, name: "\(role)[\(id)]", system: system, inboxes: [LinkInbox(inbox)],
                                    ports: [LinkPort(outbox) { delivers(id, $0) }])
            outboxes.add(outbox, for: AnyHashable(id))
            let copy = LinkCopiesLive<ID, Copy, Holder._Input>.Copy(actor: actor, inbox: inbox)
            live.copies[id] = copy
            live.started.append((AnyHashable(id), ObjectIdentifier(inbox), ObjectIdentifier(outbox)))
            woken.add(actor.waker)
            return copy
        }
        put = { said, holder, woken in
            switch carries(said) {
            case .remove(let id):
                guard let copy = live.copies.removeValue(forKey: id) else { return .removed }
                copy.actor.retire()
                outboxes.remove(AnyHashable(id))
                live.puts[id] = nil
                return .removed
            case .send(let id, let input):
                let copy: LinkCopiesLive<ID, Copy, Holder._Input>.Copy
                if let running = live.copies[id] {
                    copy = running
                } else {
                    guard let value = held(holder)[id] else { preconditionFailure("A holder sent to a copy it does not hold.") }
                    copy = started(id, value, &woken)
                }
                // Room as the check reads it: the step's sends to this copy, against its inbox before the step.
                let before = live.puts[id]?.before ?? copy.inbox.messages.count
                let sent = (live.puts[id]?.sent ?? 0) + 1
                live.puts[id] = (before, sent)
                guard linkAdmits(before: before, after: before + sent, capacity: capacity) else { return .noRoom }
                copy.inbox.commit(input, into: &woken)
                return .put(mailbox: copy.inbox.id, message: input)
            }
        }
        start = { holder, woken in
            live.puts.removeAll(keepingCapacity: true)
            for (id, value) in held(holder) where live.copies[id] == nil { _ = started(id, value, &woken) }
        }
        mailboxes = { live.started }
        running = {
            var result: [(id: AnyHashable, value: any Sendable)] = []
            for (id, copy) in live.copies { result.append((AnyHashable(id), await copy.actor.model)) }
            return result
        }
    }
}

/// The copies of one link that run now, by id, and what the step in progress has sent each.
final class LinkCopiesLive<ID: Hashable & Sendable, Model: _LinkedModel, HolderInput: Sendable>: @unchecked Sendable {
    struct Copy {
        let actor: LinkedActor<Model>
        let inbox: Mailbox<Model._Input>
    }
    var copies: [ID: Copy] = [:]
    var puts: [ID: (before: Int, sent: Int)] = [:]
    var started: [(id: AnyHashable, inbox: ObjectIdentifier, outbox: ObjectIdentifier)] = []
}

/// The outboxes of one holder's copies, taken as one delivery: the front of the first outbox with a message, from the
/// one after the outbox taken from last, so every copy's output is taken in turn.
@usableFromInline final class LinkCopyOutboxes<Input: Sendable>: LinkTaken, @unchecked Sendable {
    @usableFromInline var boxes: [(key: AnyHashable, box: Mailbox<Input>)] = []
    @usableFromInline var next = 0
    /// The outbox `front` read from.
    @usableFromInline var chosen = 0
    @usableFromInline var receiver: LinkWaker?
    @usableFromInline let system: LinkSystem
    /// The outbox `front` read from, as a delivery names the mailbox it takes from.
    @usableFromInline var id: ObjectIdentifier {
        chosen < boxes.count ? boxes[chosen].box.id : ObjectIdentifier(self)
    }

    init(system: LinkSystem) { self.system = system }

    func attach(_ waker: LinkWaker) {
        receiver = waker
        for (_, box) in boxes { box.setReceiver(waker) }
    }

    func add(_ box: Mailbox<Input>, for key: AnyHashable) {
        if let receiver { box.setReceiver(receiver) }
        boxes.append((key, box))
    }

    func remove(_ key: AnyHashable) {
        guard let index = boxes.firstIndex(where: { $0.key == key }) else { return }
        boxes.remove(at: index)
        if next > index { next -= 1 }
        if next >= boxes.count { next = 0 }
    }

    @inlinable func front() -> Input? {
        var offset = 0
        while offset < boxes.count {
            let index = (next + offset) % boxes.count
            if let message = boxes[index].box.front() {
                chosen = index
                return message
            }
            offset += 1
        }
        return nil
    }

    @inlinable func pop(into woken: inout LinkWoken) {
        boxes[chosen].box.pop(into: &woken)
        next = (chosen + 1) % boxes.count
    }

    @inlinable func popNumbered(into woken: inout LinkWoken, by numbering: LinkCounter) -> Int {
        let number = boxes[chosen].box.popNumbered(into: &woken, by: numbering)
        next = (chosen + 1) % boxes.count
        return number
    }
}

extension LinkPort {
    /// A holder's copies link (`LinkCopies`): its room is read on the copy each send names, as the step publishes.
    public static func copies(in system: LinkSystem) -> LinkPort { LinkPort(copiesIn: system) }

    @usableFromInline init(copiesIn system: LinkSystem) {
        hasRoom = { _, _, _, _ in true }
        commit = { _, _ in preconditionFailure("A send to a copy is put through its LinkCopies.") }
        commitObserved = { _, _ in preconditionFailure("A send to a copy is put through its LinkCopies.") }
        mailbox = ObjectIdentifier(LinkCopiesMark.self)
        self.system = system
    }
}

private enum LinkCopiesMark {}
