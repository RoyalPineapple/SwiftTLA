// Copies in the composer: a holder's `@Linked var ms: [MemberID<M>: M]`. Each copy is a linked member of its own, with
// its own inbox and outbox, from the step in which the holder inserts it into the dictionary. From then on the copy's
// value lives in its own place in the state, not in the holder's dictionary. Copies are numbered after the members the
// wiring declares, in the order the search first meets them; a state holds only the copies its holder holds, so two
// states with the same copies are laid out the same.

/// Which copy a message is for: the holder's copies link and the copy's id.
struct LinkedCopyAddress: Hashable {
    let family: Int
    let id: AnyHashable
}

/// One holder's copies link.
struct LinkedCopyFamily {
    let role: String
    let holder: Int
    /// The holder's owned members, outermost first, down to the one that declares the link.
    let within: [String]
    let capacity: Int
    /// The holder's `@Outputs(of:)` method, which takes from each copy's outbox.
    let outputsHandler: String
    /// The copies a value of the holder holds, each id with the copy's value as inserted.
    let held: (AnyHashable) -> [(id: AnyHashable, value: AnyHashable)]
    /// Copy `id`, numbered `number`, as the composer drives it, from one of its values: the copy, then the members it
    /// links, numbered after it, in the order its own wiring declares them.
    let member: (_ number: Int, _ id: AnyHashable, _ value: AnyHashable) -> [LinkedMember]
    /// A copy's id as the export writes it: the key of the functions `role`, `role_inbox` and `role_outbox`.
    let formalID: (AnyHashable) -> TLAValue
    /// Whether the family is the members of a dictionary of owned copies (`LinkedComposition.ownedCopies`): each is
    /// one copy's member, its id a `LinkedOwnedCopyLink`, written in the copy's record, and it leaves with the copy.
    var owned = false
}

/// One owned copy's member: the copy's id and the role of the copy's link to it.
struct LinkedOwnedCopyLink: Hashable {
    let copy: AnyHashable
    let role: String
}

/// What an owned copy's member said to the copy: the copy's input, for the copy `copy` inside its holder.
struct LinkedOwnedCopyDelivery: Hashable {
    let copy: AnyHashable
    let input: AnyHashable
}

/// A linked member that declares no links or owned members of its own and awaits nothing, apart from its holder: its
/// start, and the member as the composer drives it as one owned copy's (`LinkedComposition.ownedCopies`).
struct LinkedAlone {
    let start: AnyHashable
    /// The member, numbered `number`, held by `holder` inside `within`: `wrap` makes each output, as its holder's input,
    /// the composer's message to `holder`.
    let member: (_ number: Int, _ holder: Int, _ within: [String], _ wrap: @escaping (AnyHashable) -> AnyHashable) -> LinkedMember

    /// Nil for a member with links or owned members of its own, or that awaits. `delivers` makes an output of it its
    /// holder's input, keyed.
    init?<Member: _LinkedComposable>(_ member: Member, role: String, capacity: Int, handler: String,
                                     delivers: @escaping (Member._Output) -> AnyHashable) {
        var wiring = _LinkWiring<Member>()
        member._compose(&wiring)
        guard wiring.links.isEmpty, wiring.owned.isEmpty, wiring.unread.isEmpty, Member._linkedAwaitSites.isEmpty else { return nil }
        start = AnyHashable(LinkedKeyed(member, key: member._linkedKey))
        self.member = { number, holder, within, wrap in
            LinkedMember(composable: member, role: role, holder: holder, within: within, capacity: capacity,
                         outputsHandler: handler, ports: [.to(.outbox(of: number)) { said in
                             guard let output = Member._linkedOutput(said) else {
                                 preconditionFailure("A member's outbox carries only its outputs.")
                             }
                             return LinkedMessage(to: holder, wrap(delivers(output)))
                         }], owned: [])
        }
    }
}

/// The members of owned copies met so far, by role: a family's copies are made from them (`LinkedComposition.ownedCopies`).
private final class LinkedAloneMembers {
    var byRole: [String: LinkedAlone] = [:]
}

/// The copies the search has met, by their family and id, each numbered once. A reference, so that a search that does
/// not mutate the composition can still number the copies it meets.
final class LinkedCopyNumbering {
    /// The value of a place in the state that no copy holds.
    static var absent: AnyHashable { AnyHashable(Absent()) }
    private struct Absent: Hashable {}

    private(set) var numbers: [LinkedCopyAddress: Int] = [:]
    private(set) var addresses: [LinkedCopyAddress] = []
    private(set) var members: [LinkedMember] = []
    /// How many places each copy takes, by its number: itself and the members it links.
    private(set) var spans: [Int: Int] = [:]

    func number(_ address: LinkedCopyAddress) -> Int? { numbers[address] }

    /// Whether `number` is a copy itself, not a member a copy links.
    func isCopy(_ number: Int) -> Bool { spans[number] != nil }

    /// The copy's number, from `first` (the number after the declared members), numbering it if it is new.
    func number(_ address: LinkedCopyAddress, first: Int, family: LinkedCopyFamily, value: AnyHashable) -> Int {
        if let known = numbers[address] { return known }
        let number = first + members.count
        numbers[address] = number
        addresses.append(address)
        let added = family.member(number, address.id, value)
        spans[number] = added.count
        members.append(contentsOf: added)
        return number
    }

    /// The copies of `family` that `state` holds, by id, each with its number.
    func held(of family: Int, in state: LinkedState) -> [(id: AnyHashable, copy: Int)] {
        addresses.compactMap { address in
            guard address.family == family, let copy = numbers[address], copy < state.values.count,
                  state.values[copy] != Self.absent else { return nil }
            return (address.id, copy)
        }
    }
}

extension LinkedComposition {
    /// Declares the holder's copies link `role`, family number `families.count`: the holder's port for it is
    /// `LinkedPort.toCopies`, naming each copy by `LinkedMessage(toCopy:of:_:)`. `held` reads the copies a value of
    /// the holder holds, `outbox` routes what a copy's outbox carries to the holder, and `formalID` writes an id.
    @discardableResult
    mutating func linkCopies<Holder: Hashable, ID: Hashable, Model: _LinkedModel & Hashable & TLAValueConvertible>(
        role: String, heldBy holder: Int, within: [String] = [], capacity: Int = 1, outputsHandler: String,
        held: @escaping (Holder) -> [ID: Model], outbox: @escaping (ID, Model._Said) -> LinkedMessage,
        formalID: @escaping (ID) -> TLAValue
    ) -> Int where Model._Input: Hashable & TLAValueConvertible {
        func id(_ stored: AnyHashable) -> ID {
            guard let id = stored.base as? ID else { preconditionFailure("A copy's id is of its link's type.") }
            return id
        }
        return linkCopies(LinkedCopyFamily(
            role: role, holder: holder, within: within, capacity: capacity, outputsHandler: outputsHandler,
            held: { value in
                guard let holder = value.base as? Holder else { preconditionFailure("A holder's value is of its own type.") }
                return held(holder).map { (AnyHashable($0.key), AnyHashable($0.value)) }
            },
            member: { number, stored, value in
                let copy = id(stored)
                guard let model = value.base as? Model else { preconditionFailure("A copy's value is of its link's type.") }
                // A copy's only link is its outbox, to its holder.
                return [LinkedMember(model, role: role, holder: holder, within: within, capacity: capacity,
                                     outputsHandler: outputsHandler,
                                     ports: [.to(.outbox(of: number)) { outbox(copy, $0) }])]
            },
            formalID: { formalID(id($0)) }))
    }

    /// The links of a holder's dictionary of owned copies of `Member`, `role`, held by the composer's member `holder`:
    /// each copy's links to members of its own are a family of the composer's copies, keyed by the copy's id and the
    /// link's role. `read` gives the holder from a value of the composer's member `holder`, `copies` reads the
    /// dictionary from the holder, and `access` runs a body on one copy inside
    /// the holder, through the dictionary's property. `given` numbers the member each link given to every copy reaches,
    /// by the copy's label for it: a copy's message on it goes to that member, and an answer the copy's process awaits
    /// there comes back to the holder, which hands it to the copy.
    mutating func ownedCopies<Holder, Member: _LinkedComposable>(
        _: Member.Type, role: String, holder: Int, given: [String: Int], read: @escaping (AnyHashable) -> Holder,
        copies: @escaping (Holder) -> [MemberID<Member>: Member],
        access: @escaping (inout Holder, MemberID<Member>, (inout Member) -> Void) -> Void
    ) -> LinkedOwnedLinks<Holder> {
        let within = self.within + [role]
        // Each call site at which a copy's process awaits an answer is one route for every copy, its answer coming back
        // to the holder; the address names the copy.
        var routes: [Int: Int] = [:]
        for site in Member._linkedAwaitSites {
            routes[site] = callers.count
            callers.append(LinkedCaller(member: holder, site: site))
        }
        let sites = Set(routes.values)
        let alone = LinkedAloneMembers()
        func links(of copy: Member) -> [_LinkWiring<Member>.Link] {
            var wiring = _LinkWiring<Member>()
            copy._compose(&wiring)
            precondition(wiring.unread.isEmpty && wiring.owned.isEmpty,
                         "An owned copy whose members hold members of their own is not composed yet.")
            return wiring.links
        }
        func copy(in holder: Holder, _ id: MemberID<Member>) -> Member? { copies(holder)[id] }
        let family = linkCopies(LinkedCopyFamily(
            role: role, holder: holder, within: within, capacity: 1, outputsHandler: role,
            held: { value in
                copies(read(value)).flatMap { id, copy in
                    links(of: copy).compactMap { link -> (id: AnyHashable, value: AnyHashable)? in
                        guard case .member = link.target else { return nil }
                        guard let member = link.alone else {
                            preconditionFailure("An owned copy's member '\(link.role)' has links of its own: not composed yet.")
                        }
                        alone.byRole[link.role] = member
                        return (AnyHashable(LinkedOwnedCopyLink(copy: AnyHashable(id), role: link.role)), member.start)
                    }
                }
            },
            member: { number, stored, _ in
                guard let link = stored.base as? LinkedOwnedCopyLink, let member = alone.byRole[link.role] else {
                    preconditionFailure("A copy's member is one of its own links.")
                }
                return [member.member(number, holder, within) { input in
                    AnyHashable(LinkedOwnedCopyDelivery(copy: link.copy, input: input))
                }]
            },
            formalID: { stored in
                ((stored.base as? LinkedOwnedCopyLink)?.copy.base as? MemberID<Member>)?.tlaValue ?? .string("\(stored)")
            },
            owned: true))
        // A message on the copy's link `link`: to the copy's own member there, or to the member a given link reaches,
        // with where the answer goes when the copy's process awaits one (`address`).
        func route(_ link: _LinkWiring<Member>.Link, _ id: MemberID<Member>, _ message: AnyHashable,
                   address: LinkedReturnAddress? = nil) -> LinkedMessage {
            guard case .given = link.target else {
                return LinkedMessage(toCopy: AnyHashable(LinkedOwnedCopyLink(copy: AnyHashable(id), role: link.role)), of: family,
                                     message)
            }
            guard let linked = given[link.role] else { preconditionFailure("An owned copy's holder gives it '\(link.role)'.") }
            guard let address else { return LinkedMessage(to: linked, message) }
            guard let route = routes[address.site] else { preconditionFailure("A process awaits only at its declared sites.") }
            return LinkedMessage(to: linked, LinkedRequest(input: message, caller: holder, route: route, address: address,
                                                           copy: id.tlaValue))
        }
        // An answer the process of one of these copies awaits.
        func answer(_ message: AnyHashable) -> LinkedAnswer? {
            guard let answer = message.base as? LinkedAnswer, sites.contains(answer.route), answer.copy != nil else { return nil }
            return answer
        }
        func input(_ message: AnyHashable) -> Member._Input {
            if let answer = answer(message) {
                guard let input = Member._linkedAnswered(answer.reply, to: answer.address) else {
                    preconditionFailure("An answer goes only to a model that awaits it.")
                }
                return input
            }
            guard let delivery = message.base as? LinkedOwnedCopyDelivery, let keyed = delivery.input.base as? LinkedKeyed<Member._Input>
            else { preconditionFailure("A message for an owned copy is its own input.") }
            return keyed.value
        }
        // The copy a message is for, in the holder's value.
        func copy(for message: AnyHashable, in holder: Holder) -> MemberID<Member>? {
            if let answer = answer(message) { return copies(holder).keys.first { $0.tlaValue == answer.copy } }
            return (message.base as? LinkedOwnedCopyDelivery)?.copy.base as? MemberID<Member>
        }
        return LinkedOwnedLinks<Holder>(
            takes: { ($0.base as? LinkedOwnedCopyDelivery)?.copy.base is MemberID<Member> || answer($0) != nil },
            deliver: { holder, message in
                guard let id = copy(for: message, in: holder) else { return nil }
                var sent: [LinkedMessage]?
                access(&holder, id) { copy in
                    guard copy._apply(input(message)) else { return }
                    // Its outputs stay for the holder's method, which takes them, with the copy's id, as the access ends.
                    let said = copy._said
                    copy._said = said.filter { Member._port($0) == 0 }
                    let links = links(of: copy)
                    sent = said.filter { Member._port($0) != 0 }.map { said in
                        let link = links[Member._port(said) - 1]
                        // A request the copy's process awaits names where its answer goes.
                        if let (message, address) = link.asks(said) { return route(link, id, message, address: address) }
                        guard let message = link.carries(said) else { preconditionFailure("A message is said on its own link.") }
                        return route(link, id, message)
                    }
                }
                return sent
            },
            door: { request, holder in
                guard let id = request.copy?.id(of: Member.self), let copy = copy(in: holder, id) else { return nil }
                let name = request.output.baseName
                return links(of: copy).first { LinkedDoorSend.effectName($0.role) == name }.map {
                    route($0, id, $0.door(request.output), address: request.output.address)
                }
            },
            // A copy's messages leave through its doors and its deliveries; nothing waits in it after a step.
            drain: { _ in [] },
            formal: { answer($0)?.formal ?? Member._linkedFormal(input($0)) },
            name: { answer($0).map { "_answer_\($0.reply)" } ?? Member._linkedName(input($0)) })
    }

    /// Takes out each copy of an owned-copies family of `holder` that `holder`'s value in `state` no longer holds, with
    /// its mailboxes.
    func dropOwnedCopies(of holder: Int, in state: inout LinkedState) {
        for (number, family) in families.enumerated() where family.owned && family.holder == holder {
            let present = Set(family.held(state.values[holder]).map(\.id))
            for (id, copy) in copies.held(of: number, in: state) where !present.contains(id) {
                state.values[copy] = LinkedCopyNumbering.absent
                let inbox = LinkedBox.inbox(of: copy).index
                state.queues[inbox] = []
                state.queues[inbox + 1] = []
            }
        }
    }

    /// Declares the copies link `family`, numbered `families.count`.
    mutating func linkCopies(_ family: LinkedCopyFamily) -> Int {
        families.append(family)
        return families.count - 1
    }

    /// Gives each copy that `holder`'s value in `state` holds and `state` does not yet, its place, starting from the
    /// value the holder inserted, with empty mailboxes.
    func startCopies(of holder: Int, in state: inout LinkedState) {
        for (number, family) in families.enumerated() where family.holder == holder {
            for (id, value) in family.held(state.values[holder]) {
                let copy = copies.number(LinkedCopyAddress(family: number, id: id), first: members.count, family: family,
                                         value: value)
                if copy < state.values.count, state.values[copy] != LinkedCopyNumbering.absent { continue }
                let span = copies.spans[copy] ?? 1
                if copy + span > state.values.count {
                    state.values += Array(repeating: LinkedCopyNumbering.absent, count: copy + span - state.values.count)
                    state.queues += Array(repeating: [], count: (copy + span - 1) * 2 - state.queues.count)
                }
                state.values[copy] = value
                guard span > 1 else { continue }
                // The members it links start as this value declares them, which may differ from the value the copy was
                // numbered from, with empty mailboxes. Their places and wiring come from the copy's type alone.
                let linked = family.member(copy, id, value)
                precondition(linked.count == span, "A copy links the same members whatever its value.")
                for offset in 1 ..< span {
                    state.values[copy + offset] = linked[offset].initial
                    state.queues[LinkedBox.inbox(of: copy + offset).index] = []
                    state.queues[LinkedBox.outbox(of: copy + offset).index] = []
                }
            }
        }
    }
}

extension LinkedMember {
    /// What a step said that stays in the system, each with the mailbox it goes to (nil: the inbox of the copy it
    /// names), in the order said. `most` bounds what each link carries.
    static func routed<Said>(_ said: [Said], ports: [LinkedPort<Said>], port: (Said) -> Int, most: LinkSlots)
        -> [(box: Int?, message: LinkedMessage)] {
        var used: [Int: Int] = [:]
        return said.compactMap { said in
            let link = port(said)
            if case .copies = ports[link].lead {
                let message = ports[link].route(said)
                // A removal is not a send: it takes no room.
                if message.removes { return (nil, message) }
            }
            used[link, default: 0] += 1
            precondition(used[link, default: 0] <= most[link], "A step sent more than its send sites allow.")
            switch ports[link].lead {
            case .leaves: return nil
            case .box(let box): return (box, ports[link].route(said))
            case .copies: return (nil, ports[link].route(said))
            }
        }
    }
}
