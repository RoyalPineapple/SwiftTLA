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
