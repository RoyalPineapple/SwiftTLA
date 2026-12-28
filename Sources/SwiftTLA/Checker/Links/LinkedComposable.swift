/// The key the checker tells states and messages apart by. Generated code names it through the library, so a model
/// that declares its own type named `Swift` still compiles.
public typealias _LinkedKey = AnyHashable
/// The output type of a model that has none.
public typealias _NoOutput = Never

/// What the checker reads of a model it composes with linked members, beside the one model protocol: the model's
/// state and messages as values it can tell apart and as the export writes them, its steps' names, and, for a model
/// that declares links, its wiring. The macro writes it on every model that is a `_LinkedModel`. The running actors
/// never read it.
@_documentation(visibility: internal)
public protocol _LinkedComposable: _LinkedModel {
    /// The model's state, for telling states apart: two values with the same key are the same state.
    var _linkedKey: AnyHashable { get }
    /// The model's own state as the export writes it: a record of its fields, without its linked members.
    var _linkedFormal: TLAValue { get }
    /// A message the model takes, for telling messages apart.
    static func _linkedKey(_ input: _Input) -> AnyHashable
    /// A message the model takes, as the export writes it in a mailbox.
    static func _linkedFormal(_ input: _Input) -> TLAValue
    /// The export's name of a step that takes `input` from outside the system.
    static func _linkedName(_ input: _Input) -> String
    /// The export's name of a turn.
    static func _linkedName(_ turn: _Turn) -> String
    /// Each link the model declares, in declaration order: link `k` is the model's port `k + 1`, after port 0, its
    /// outputs.
    func _compose(_ wiring: inout _LinkWiring<Self>)
    /// One of the model's public actions, as its holder sends it.
    associatedtype _Action
    /// One of the model's own `@Outputs`, as its holder's `@Outputs(of:)` method takes it.
    associatedtype _Output
    /// The model's input for an action its holder sends it.
    static func _linkedInput(_ action: _Action) -> _Input
    /// The public action of a process turn, when it belongs to a pure owned tree.
    static func _ownedAction(_ turn: _Turn) -> _Action?
    mutating func _observeOwned(_ enabled: _OwnedReadiness)
    /// The ordered observation that leaves the root on this turn.
    static func _ownedObservation(_ output: _Said) -> TransitionEffectObservation?
    /// The top model's outside inputs, in generated order, with each argument domain read at this value.
    func _visitLinkedInputs(_ visit: (_Input) throws -> Void) throws
    /// Whether every process of the model has finished: a state where nothing can run is stuck only if some process
    /// has not.
    var _finished: Bool { get }
    /// The output, if `said` is one of the model's own outputs, which go to its holder.
    static func _linkedOutput(_ said: _Said) -> _Output?
    /// An output in its holder's mailbox, as the export writes it.
    static func _linkedOutputFormal(_ output: _Output) -> TLAValue
    /// The fairness conditions the author marks on the model, in a fixed order. Nil: the macro can't write them yet.
    static var _linkedFairness: [_LinkedFairness<Self>]? { get }
    /// The input that gives the model's process, waiting at `address`, the answer `reply`. Nil for a model that
    /// awaits nothing.
    static func _linkedAnswered(_ reply: TransitionEffectObservation, to address: LinkedReturnAddress) -> _Input?
    /// The call sites at which the model's process awaits an answer on a link, in order.
    static var _linkedAwaitSites: [Int] { get }
}

extension _LinkedComposable {
    /// A model without a process is always finished. The macro writes it on every model it makes `_LinkedComposable`.
    public var _finished: Bool { true }
}

/// Whether every process of an `@Owned` member has finished.
@_documentation(visibility: internal)
public func _ownedMemberFinished<Member: _LinkedComposable>(_ member: Member) -> Bool { member._finished }

/// A member the composer can't read yet has no process the composer knows of.
@_documentation(visibility: internal)
public func _ownedMemberFinished<Member>(_ member: Member) -> Bool { true }

extension _LinkedComposable {
    public static func _linkedAnswered(_: TransitionEffectObservation, to _: LinkedReturnAddress) -> _Input? { nil }
    public static var _linkedAwaitSites: [Int] { [] }
}

// What reads the same in every model lives here, not in each model's generated conformance: the macro writes a
// member below only where the model's own answer differs.

extension _LinkedComposable where _Input: Hashable {
    /// A message is told apart by its value.
    @_documentation(visibility: internal)
    public static func _linkedKey(_ input: _Input) -> AnyHashable { AnyHashable(input) }
}

extension _LinkedComposable {
    /// A turn's export name is its case, written as Swift writes it.
    @_documentation(visibility: internal)
    public static func _linkedName(_ turn: _Turn) -> String { "\(turn)" }
}

extension _LinkedComposable where Self: SystemMemberModel, _Input == Machine.Action {
    /// A model that takes only its own actions: each is the call the export writes for it.
    @_documentation(visibility: internal)
    public static func _linkedFormal(_ input: _Input) -> TLAValue {
        _LinkedFormal.message(try? Machine._systemFormalCall(for: input), labels: Machine._systemFormalLabels(for: input))
    }

    /// A model that takes only its own actions: each is named as the export names the call.
    @_documentation(visibility: internal)
    public static func _linkedName(_ input: _Input) -> String {
        (try? Machine._systemFormalCall(for: input).name) ?? "\(input)"
    }
}

/// The links one model declares, as the checker composes them. Built by the model's `_compose`.
@_documentation(visibility: internal)
public struct _LinkWiring<Holder: _LinkedComposable> {
    struct Link {
        enum Target {
            /// A member the holder holds: adds it, held by `holder`, with its own links and the links `given` it (its
            /// labels, numbered), and returns its number. `bindings` names, for each link it is given, the holder's
            /// link that it is.
            case member(
                add: (_ composition: inout LinkedComposition, _ holder: Int, _ given: [String: Int], _ unread: inout [String])
                    -> Int,
                bindings: [String: String])
            /// A link the holder's own holder gives it, by its role.
            case given
            /// The holder's copies (`@Linked var ms: [MemberID<M>: M]`): declares the family, each copy given the links
            /// `given` it (its labels, numbered), and returns its number. `bindings` names, for each link a copy is
            /// given, the holder's link that it is. `view` reads the holder's value from the value stored at `holder`:
            /// itself, or, for an owned member's copies, the member inside its owner.
            case copies(
                add: (_ composition: inout LinkedComposition, _ holder: Int, _ given: [String: Int],
                      _ view: @escaping (AnyHashable) -> AnyHashable) -> Int,
                bindings: [String: String])
        }
        let role: String
        let target: Target
        /// What the holder said on this link, as the member's message.
        let carries: (Holder._Said) -> AnyHashable?
        /// What the holder's process asked on this link and awaits: the member's message and where the answer goes.
        let asks: (Holder._Said) -> (message: AnyHashable, address: LinkedReturnAddress)?
        /// What the holder's owned member sent on this link through its door (`$m.send`), as the member's message.
        let door: (TransitionEffectObservation) -> AnyHashable
    }

    /// An owned member that declares links of its own: adds them, held by the holder whose number it is given, and
    /// returns how the holder's value takes what they carry. `links` are the members the holder's links reach, by
    /// role, for the links the holder gives the owned member; `view` reads the holder's value from the value stored at
    /// `holder`. Nil when the composer cannot read them yet.
    struct Owned {
        let add: (_ composition: inout LinkedComposition, _ holder: Int, _ links: [String: Int],
                  _ view: @escaping (AnyHashable) -> AnyHashable, _ unread: inout [String]) -> LinkedOwnedLinks<Holder>?
    }
    var owned: [Owned] = []

    var links: [Link] = []
    /// The roles of links to members the composer cannot read yet: they are not `_LinkedComposable`.
    var unread: [String] = []

    /// Declares the link `role` to `member`, with mailboxes of `capacity`. The holder's `@Outputs(of:)` method `handler`
    /// takes what the member's outbox carries, which `delivers` makes the holder's input; `carries` gives the member's
    /// message for what the holder sends on this link.
    public mutating func link<Member: _LinkedComposable>(
        _ member: Member, role: String, capacity: Int, handler: String, given bindings: [String: String],
        delivers: @escaping (Member._Output) -> Holder._Input, carries: @escaping (Holder._Said) -> Member._Action?,
        asks: @escaping (Holder._Said) -> (Member._Action, LinkedReturnAddress)? = { _ in nil }
    ) {
        links.append(Link(
            role: role,
            target: .member(add: { composition, holder, given, unread in
                composition.compose(member, role: role, heldBy: holder, capacity: capacity, outputsHandler: handler,
                                    given: given, unread: &unread) { said in
                    guard let output = Member._linkedOutput(said) else {
                        preconditionFailure("A member's outbox carries only its outputs.")
                    }
                    let input = delivers(output)
                    return LinkedMessage(to: holder, LinkedKeyed(input, key: Holder._linkedKey(input)))
                }
            }, bindings: bindings),
            carries: { said in
                carries(said).map(Member._linkedInput).map { AnyHashable(LinkedKeyed($0, key: Member._linkedKey($0))) }
            },
            asks: Self.asking(Member.self, asks), door: Self.door(Member.self)))
    }

    /// A message sent through a door to a `Member`, as the member's message.
    private static func door<Member: _LinkedComposable>(_: Member.Type) -> (TransitionEffectObservation) -> AnyHashable {
        { message in
            guard let action = try? LinkedDoorSend.action(message, as: Member._Action.self) else {
                preconditionFailure("A message sent through a door carries an action of its member.")
            }
            let input = Member._linkedInput(action)
            return AnyHashable(LinkedKeyed(input, key: Member._linkedKey(input)))
        }
    }

    /// What the holder awaits on a link to a `Member`, as the member's message.
    private static func asking<Member: _LinkedComposable>(
        _: Member.Type, _ asks: @escaping (Holder._Said) -> (Member._Action, LinkedReturnAddress)?
    ) -> (Holder._Said) -> (message: AnyHashable, address: LinkedReturnAddress)? {
        { said in
            asks(said).map { action, address in
                let input = Member._linkedInput(action)
                return (AnyHashable(LinkedKeyed(input, key: Member._linkedKey(input))), address)
            }
        }
    }

    /// A link to a member the composer cannot read yet. The holder still compiles and runs; the composer names the
    /// link instead of composing it (`LinkedComposition(composing:)`).
    public mutating func link<Member, Output, Action>(
        _ member: Member, role: String, capacity: Int, handler: String, given bindings: [String: String],
        delivers: @escaping (Output) -> Holder._Input, carries: @escaping (Holder._Said) -> Action?,
        asks: @escaping (Holder._Said) -> (Action, LinkedReturnAddress)? = { _ in nil }
    ) {
        unread.append(role)
    }

    /// Declares the link `role` that the holder's own holder gives it, to a `Member`: what it says on the link,
    /// `carries`, goes to that member's inbox.
    public mutating func given<Member: _LinkedComposable>(
        role: String, to _: Member.Type, carries: @escaping (Holder._Said) -> Member._Action?,
        asks: @escaping (Holder._Said) -> (Member._Action, LinkedReturnAddress)? = { _ in nil }
    ) {
        links.append(Link(role: role, target: .given, carries: { said in
            carries(said).map(Member._linkedInput).map { AnyHashable(LinkedKeyed($0, key: Member._linkedKey($0))) }
        }, asks: Self.asking(Member.self, asks), door: Self.door(Member.self)))
    }

    /// An `@Owned` member, `role`: it runs inside the holder's steps, and the composer reads its state through the
    /// holder's (`_LinkedFormal.owned`). `access` runs a body on the member inside the holder, through the member's
    /// property, so what the member says reaches the holder's `@Outputs(of:)` method as in any of the holder's steps.
    ///
    /// A member that declares links of its own sends on them from inside the holder's steps, and takes what they
    /// carry back inside the holder's value: the composer adds the linked members, held by the holder and named
    /// within the owned member (`p_m_receive`), as the export does.
    public mutating func owned<Member: _LinkedComposable>(
        _ member: Member, role: String, given bindings: [String: String] = [:],
        access: @escaping (inout Holder, (inout Member) -> Void) -> Void
    ) {
        var wiring = _LinkWiring<Member>()
        member._compose(&wiring)
        // A member the composer cannot read inside makes its holder one it cannot read, before anything reads its state.
        guard wiring.unread.isEmpty else { return unread.append(role) }
        guard !(wiring.links.isEmpty && wiring.owned.isEmpty) else { return }
        owned.append(Owned { composition, holder, holderLinks, view, unread in
            // Each call site at which the member's process awaits an answer is a route of the system, as for any
            // caller; the caller is the holder, whose value holds the member, and the answer comes back to it.
            var calls: [Int: Int] = [:]
            for site in Member._linkedAwaitSites {
                calls[site] = composition.callers.count
                composition.callers.append(LinkedCaller(member: holder, site: site))
            }
            // The member's value, read from the value stored at the holder's number.
            let inside: (AnyHashable) -> AnyHashable = { stored in
                guard var owner = (view(stored).base as? LinkedKeyed<Holder>)?.value else {
                    preconditionFailure("A holder's value is of its own type.")
                }
                var inside: AnyHashable?
                access(&owner) { inside = AnyHashable(LinkedKeyed($0, key: $0._linkedKey)) }
                guard let inside else { preconditionFailure("An owned member lives inside its holder.") }
                return inside
            }
            var doors: [(role: String, message: (TransitionEffectObservation) -> LinkedMessage)] = []
            var routes: [(Member._Said) -> LinkedMessage?] = []
            let outer = composition.within
            composition.within = outer + [role]
            defer { composition.within = outer }
            // The member each link reaches, by role: the owned member gives a member only links it declared before it,
            // and is given only links its holder declared before it.
            var reached: [String: Int] = [:]
            for link in wiring.links {
                let linked: Int
                switch link.target {
                case .member(let add, let bindings):
                    var given: [String: Int] = [:]
                    for (label, target) in bindings {
                        guard let number = reached[target] else {
                            unread.append(role)
                            return nil
                        }
                        given[label] = number
                    }
                    linked = add(&composition, holder, given, &unread)
                case .given:
                    guard let target = bindings[link.role], let number = holderLinks[target] else {
                        unread.append(role)
                        return nil
                    }
                    linked = number
                case .copies(let add, let bindings):
                    var given: [String: Int] = [:]
                    for (label, target) in bindings {
                        guard let number = reached[target] else {
                            unread.append(role)
                            return nil
                        }
                        given[label] = number
                    }
                    // The copies live in the member inside the holder's value, which the family reads through it.
                    _ = add(&composition, holder, given, inside)
                    doors.append((link.role, { request in
                        guard let message = link.door(request).base as? LinkedMessage else {
                            preconditionFailure("A message to a copy names its copy.")
                        }
                        return message
                    }))
                    routes.append { said in link.carries(said)?.base as? LinkedMessage }
                    continue
                }
                reached[link.role] = linked
                doors.append((link.role, { LinkedMessage(to: linked, link.door($0)) }))
                routes.append { said in
                    if let (message, address) = link.asks(said) {
                        guard let route = calls[address.site] else { preconditionFailure("A process awaits only at its declared sites.") }
                        return LinkedMessage(to: linked, LinkedRequest(input: message, caller: holder, route: route, address: address))
                    }
                    return link.carries(said).map { LinkedMessage(to: linked, $0) }
                }
            }
            var inner: [LinkedOwnedLinks<Member>] = []
            for owned in wiring.owned {
                guard let links = owned.add(&composition, holder, reached, inside, &unread) else { return nil }
                inner.append(links)
            }
            let answers = Set(calls.values)
            /// The member's input for `message`: one of its own, or the answer to what its process awaits.
            func input(_ message: AnyHashable) -> Member._Input? {
                if let answer = message.base as? LinkedAnswer {
                    guard answers.contains(answer.route) else { return nil }
                    guard let input = Member._linkedAnswered(answer.reply, to: answer.address) else {
                        preconditionFailure("An answer goes only to a model that awaits it.")
                    }
                    return input
                }
                return (message.base as? LinkedKeyed<Member._Input>)?.value
            }
            func sent(by member: inout Member) -> [LinkedMessage] {
                let said = member._said
                member._said = said.filter { Member._port($0) == 0 }
                return said.filter { Member._port($0) != 0 }.map { said in
                    guard let message = routes.lazy.compactMap({ $0(said) }).first else {
                        preconditionFailure("A member sends only on its own links.")
                    }
                    return message
                }
            }
            /// What the member and its own owned members sent on their links in the step that just ran, a request it
            /// awaits included; its outputs stay for the holder's method, which takes them as the access ends.
            func drain(_ member: inout Member) -> [LinkedMessage] {
                sent(by: &member) + inner.flatMap { $0.drain(&member) }
            }
            return LinkedOwnedLinks(
                takes: { message in input(message) != nil || inner.contains { $0.takes(message) } },
                deliver: { holder, message in
                    var result: [LinkedMessage]?
                    access(&holder) { member in
                        if let input = input(message) {
                            guard member._apply(input) else { return }
                            result = drain(&member)
                        } else if let links = inner.first(where: { $0.takes(message) }) {
                            guard let deeper = links.deliver(&member, message) else { return }
                            result = deeper + sent(by: &member)
                        }
                    }
                    return result
                },
                door: { request in
                    let name = request.baseName
                    return doors.first { LinkedDoorSend.effectName($0.role) == name }.map { $0.message(request) }
                        ?? inner.lazy.compactMap { $0.door(request) }.first
                },
                drain: { holder in
                    var result: [LinkedMessage] = []
                    access(&holder) { result = drain(&$0) }
                    return result
                },
                formal: { message in
                    if let input = input(message) { return Member._linkedFormal(input) }
                    return inner.first { $0.takes(message) }?.formal(message) ?? .tuple([])
                },
                name: { message in
                    if let input = input(message) { return Member._linkedName(input) }
                    return inner.first { $0.takes(message) }?.name(message) ?? "\(message)"
                })
        })
    }

    /// Owned copies of a model the composer can read: the holder lists each copy's turns itself.
    public mutating func owned<Member: _LinkedComposable>(
        _: [MemberID<Member>: Member], role _: String, given _: [String: String] = [:],
        access _: @escaping (inout Holder, (inout [MemberID<Member>: Member]) -> Void) -> Void
    ) {}

    /// Owned copies of a model that holds links: the composer does not route what a copy sends inside its holder's
    /// step yet, so the holder is not composed.
    public mutating func owned<Member: _LinkedComposable & SystemMemberModel>(
        _: [MemberID<Member>: Member], role: String, given _: [String: String] = [:],
        access _: @escaping (inout Holder, (inout [MemberID<Member>: Member]) -> Void) -> Void
    ) {
        if Member.Machine._takesMemberTurns { unread.append(role) }
    }

    /// An `@Owned` member the composer cannot read yet.
    public mutating func owned<Member>(
        _: Member, role: String, given _: [String: String] = [:], access _: @escaping (inout Holder, (inout Member) -> Void) -> Void
    ) {
        unread.append(role)
    }

    /// A given link to a member the composer cannot read yet.
    public mutating func given<Member, Action>(
        role: String, to _: Member.Type, carries: @escaping (Holder._Said) -> Action?,
        asks: @escaping (Holder._Said) -> (Action, LinkedReturnAddress)? = { _ in nil }
    ) {
        unread.append(role)
    }

    /// Copies the composer can't compose yet (a copy that holds members): the holder is not composed.
    public mutating func copies<Copy, Output, Action>(
        role: String, capacity: Int, handler: String, given bindings: [String: String] = [:],
        held: @escaping (Holder) -> [MemberID<Copy>: Copy],
        delivers: @escaping (MemberID<Copy>, Output) -> Holder._Input,
        carries: @escaping (Holder._Said) -> LinkCopyCarry<MemberID<Copy>, Action>?
    ) {
        unread.append(role)
    }

    /// The holder's copies link `role`: each copy is a member of its own from the step that inserts it, its outputs
    /// going to `handler` with its id. `held` reads the copies a value of the holder holds, as inserted; `carries`
    /// reads what the holder said on the link.
    public mutating func copies<Copy: _LinkedComposable>(
        role: String, capacity: Int, handler: String, given bindings: [String: String] = [:],
        held: @escaping (Holder) -> [MemberID<Copy>: Copy],
        delivers: @escaping (MemberID<Copy>, Copy._Output) -> Holder._Input,
        carries: @escaping (Holder._Said) -> LinkCopyCarry<MemberID<Copy>, Copy._Action>?
    ) {
        func keyed(_ copy: Copy) -> AnyHashable { AnyHashable(LinkedKeyed(copy, key: copy._linkedKey)) }
        var family = -1
        // Each call site at which a copy's process awaits an answer is one route for every copy, numbered where the
        // link is declared, as the export numbers them; the address names the copy.
        var routes: [Int: Int] = [:]
        links.append(Link(
            role: role,
            target: .copies(add: { composition, holder, given, view in
                for site in Copy._linkedAwaitSites {
                    routes[site] = composition.callers.count
                    composition.callers.append(LinkedCaller(member: holder, site: site))
                }
                // The owned member the copies link is declared in: each copy's steps are named within it (`p_ms_receive`).
                let within = composition.within
                family = composition.linkCopies(LinkedCopyFamily(
                    role: role, holder: holder, within: within, capacity: capacity, outputsHandler: handler,
                    held: { stored in
                        guard let value = view(stored).base as? LinkedKeyed<Holder> else {
                            preconditionFailure("A holder's value is of its own type.")
                        }
                        return held(value.value).map { (AnyHashable($0.key), keyed($0.value)) }
                    },
                    member: { number, stored, value in
                        guard let id = stored.base as? MemberID<Copy>, let copy = value.base as? LinkedKeyed<Copy> else {
                            preconditionFailure("A copy is of its link's type.")
                        }
                        // A copy's links are its outbox, to its holder, and the links its holder gives it.
                        let toHolder: (Copy._Said) -> LinkedMessage = { said in
                            guard let output = Copy._linkedOutput(said) else {
                                preconditionFailure("A copy's outbox carries only its outputs.")
                            }
                            let input = delivers(id, output)
                            return LinkedMessage(to: holder, LinkedKeyed(input, key: Holder._linkedKey(input)))
                        }
                        // The copy and the members it links, composed as any model is, numbered from `number`: the places
                        // before it are stand-ins, which no port of theirs names.
                        let standIn = LinkedMember(composable: copy.value, role: nil, holder: nil, within: [], capacity: 0,
                                                   outputsHandler: nil, ports: [], owned: [])
                        var composed = LinkedComposition(members: Array(repeating: standIn, count: number), inputs: [])
                        composed.within = within
                        var unread: [String] = []
                        composed.compose(copy.value, role: role, heldBy: holder, capacity: capacity, outputsHandler: handler,
                                         given: given, unread: &unread,
                                         asCopy: LinkedCopyCaller(routes: routes, id: id.tlaValue), toHolder: toHolder)
                        precondition(unread.isEmpty && composed.families.isEmpty,
                                     "A copy holds only members the composer reads, and no copies of its own.")
                        return Array(composed.members[number...])
                    },
                    formalID: { stored in (stored.base as? MemberID<Copy>)?.tlaValue ?? .string("\(stored)") }))
                return family
            }, bindings: bindings),
            carries: { said in
                switch carries(said) {
                case .send(let id, let action)?:
                    let input = Copy._linkedInput(action)
                    return AnyHashable(LinkedMessage(toCopy: AnyHashable(id), of: family,
                                                     LinkedKeyed(input, key: Copy._linkedKey(input))))
                case .remove(let id)?: return AnyHashable(LinkedMessage(removing: AnyHashable(id), of: family))
                case nil: return nil
                }
            },
            asks: { _ in nil },
            // What an owned member sent its copies from inside its owner's step: a send names the copy, and a removal
            // carries no fields.
            door: { request in
                guard let number = request.copyNumber else { preconditionFailure("A message on a copies link names its copy.") }
                let id = AnyHashable(MemberID<Copy>(number: number))
                guard !request.arguments.isEmpty else { return AnyHashable(LinkedMessage(removing: id, of: family)) }
                guard let action = try? LinkedDoorSend.action(request, as: Copy._Action.self) else {
                    preconditionFailure("A message sent through a door carries an action of its member.")
                }
                let input = Copy._linkedInput(action)
                return AnyHashable(LinkedMessage(toCopy: id, of: family, LinkedKeyed(input, key: Copy._linkedKey(input))))
            }))
    }
}

/// A value the composer stores in a state, told apart by its key: a model's state or a message.
struct LinkedKeyed<Value>: Hashable {
    let value: Value
    let key: AnyHashable

    init(_ value: Value, key: AnyHashable) {
        self.value = value
        self.key = key
    }

    static func == (left: Self, right: Self) -> Bool { left.key == right.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

extension LinkedComposition {
    /// The composition of `top` and every member it links, at any depth, as their own wiring declares them.
    /// Nil while some member, at any depth, is one the composer cannot read yet (`_LinkWiring.unread`).
    init?<Top: _LinkedComposable>(composing top: Top, inputs: [Top._Input]) {
        self.init(members: [], inputs: inputs.map { AnyHashable(LinkedKeyed($0, key: Top._linkedKey($0))) })
        var unread: [String] = []
        compose(top, role: nil, heldBy: nil, capacity: 0, outputsHandler: nil, given: [:], unread: &unread) { _ in
            preconditionFailure("Nothing is routed out of the system.")
        }
        guard unread.isEmpty else { return nil }
    }

    /// Adds `model` and then its links, depth first, and returns its number. `toHolder` routes what its outbox carries.
    @discardableResult
    mutating func compose<Model: _LinkedComposable>(
        _ model: Model, role: String?, heldBy holder: Int?, capacity: Int, outputsHandler: String?,
        given: [String: Int], unread: inout [String], asCopy copy: LinkedCopyCaller? = nil,
        toHolder: @escaping (Model._Said) -> LinkedMessage
    ) -> Int {
        var wiring = _LinkWiring<Model>()
        model._compose(&wiring)
        unread += wiring.unread
        let number = members.count
        // A model with a member the composer cannot read, at any depth, is not composed: reading its state would read
        // that member (`_ownedKey`). The composition is dropped, so no place is kept for it.
        guard unread.isEmpty else { return number }
        // The owned member of the holder that declares this link; the links this model declares sit in it.
        let within = self.within
        self.within = []
        defer { self.within = within }
        var owned: [LinkedOwnedLinks<Model>] = []
        // Each call site that awaits an answer is one route of the system, numbered as the export numbers them: in the
        // order the composer meets the callers, from the top.
        // A copy's routes are its family's, numbered where the copies link is declared (`asCopy`).
        var routes: [Int: Int] = copy?.routes ?? [:]
        for site in Model._linkedAwaitSites where copy == nil {
            routes[site] = callers.count
            callers.append(LinkedCaller(member: number, site: site))
        }
        func member(_ ports: [LinkedPort<Model._Said>]) -> LinkedMember {
            LinkedMember(composable: model, role: role, holder: holder, within: within, capacity: capacity,
                         outputsHandler: outputsHandler, ports: ports, owned: owned)
        }
        // A stand-in until the members it links are numbered, which its ports name.
        members.append(member([]))
        var ports: [LinkedPort<Model._Said>] = [holder == nil ? .leaves : .to(.outbox(of: number), toHolder)]
        // The member each link reaches, by role: a holder gives a member only links it declared before it.
        var reached: [String: Int] = [:]
        for link in wiring.links {
            let linked: Int
            switch link.target {
            case .member(let add, let bindings):
                var links: [String: Int] = [:]
                for (label, target) in bindings {
                    guard let number = reached[target] else {
                        unread.append(target)
                        continue
                    }
                    links[label] = number
                }
                linked = add(&self, number, links, &unread)
            case .given:
                guard let number = given[link.role] else {
                    unread.append(link.role)
                    ports.append(.leaves)
                    continue
                }
                linked = number
            case .copies(let add, let bindings):
                var links: [String: Int] = [:]
                for (label, target) in bindings {
                    guard let number = reached[target] else {
                        unread.append(target)
                        continue
                    }
                    links[label] = number
                }
                _ = add(&self, number, links, { $0 })
                ports.append(.toCopies { said in
                    guard let message = link.carries(said)?.base as? LinkedMessage else {
                        preconditionFailure("A message is said on its own link.")
                    }
                    return message
                })
                continue
            }
            reached[link.role] = linked
            ports.append(.to(.inbox(of: linked)) { said in
                if let (message, address) = link.asks(said) {
                    guard let route = routes[address.site] else { preconditionFailure("A process awaits only at its declared sites.") }
                    return LinkedMessage(to: linked, LinkedRequest(input: message, caller: number, route: route, address: address,
                                                                   copy: copy?.id))
                }
                guard let message = link.carries(said) else { preconditionFailure("A message is said on its own link.") }
                return LinkedMessage(to: linked, message)
            })
        }
        let links = reached.merging(given) { own, _ in own }
        for member in wiring.owned {
            guard let links = member.add(&self, number, links, { $0 }, &unread) else { continue }
            owned.append(links)
        }
        members[number] = member(ports)
        return number
    }
}

extension LinkedMember {
    /// The mailbox an owned member's message goes to: its receiver's inbox, or none for a message to a copy, which
    /// names its copy (`LinkedComposition.after`).
    static func box(of message: LinkedMessage) -> Int? {
        message.copy == nil ? LinkedBox.inbox(of: message.receiver).index : nil
    }

    /// A model the macro wrote the composer's view of (`_LinkedComposable`): its values and messages are stored keyed.
    init<Model: _LinkedComposable>(
        composable model: Model, role: String?, holder: Int?, within: [String], capacity: Int, outputsHandler: String?,
        ports: [LinkedPort<Model._Said>], owned: [LinkedOwnedLinks<Model>]
    ) {
        precondition(model._said.isEmpty, "A model starts with nothing said.")
        self.role = role
        self.holder = holder
        self.within = within
        sendsUncounted = !owned.isEmpty
        self.capacity = capacity
        self.outputsHandler = outputsHandler
        func keyed(_ model: Model) -> AnyHashable { AnyHashable(LinkedKeyed(model, key: model._linkedKey)) }
        initial = keyed(model)
        self.ports = ports.map(\.lead)
        func taken(_ model: inout Model, most: LinkSlots, answering answer: LinkedMessage? = nil) -> Taken {
            let said = LinkedMember.routed(model._said, ports: ports, port: Model._port, most: most)
            model._said.removeAll()
            guard let answer, case .box(let outbox) = ports.first?.lead else { return (keyed(model), said) }
            return (keyed(model), said + [(outbox, answer)])
        }
        func value(_ stored: AnyHashable) -> Model {
            guard let keyed = stored.base as? LinkedKeyed<Model> else { preconditionFailure("A member's value is of its own type.") }
            return keyed.value
        }
        func input(_ stored: AnyHashable) -> Model._Input {
            if let answer = stored.base as? LinkedAnswer {
                guard let input = Model._linkedAnswered(answer.reply, to: answer.address) else {
                    preconditionFailure("An answer goes only to a model that awaits it.")
                }
                return input
            }
            let message = (stored.base as? LinkedRequest)?.input ?? stored
            guard let keyed = message.base as? LinkedKeyed<Model._Input> else {
                preconditionFailure("A message is routed to a member of another type.")
            }
            return keyed.value
        }
        func ownedLinks(_ stored: AnyHashable) -> LinkedOwnedLinks<Model>? { owned.first { $0.takes(stored) } }
        /// Runs a step of the model and adds what its owned members sent through their doors on their own links, in
        /// order: nil when the step refused. Its owned members' sends are counted when they are made (`sendsUncounted`).
        func stepping(_ model: inout Model, _ step: (inout Model) -> Bool) -> [(box: Int?, message: LinkedMessage)]? {
            guard !owned.isEmpty else { return step(&model) ? [] : nil }
            let log = _AuthoredEffectLog()
            let ran = _AuthoredEffectLog.$current.withValue(log) { step(&model) }
            if let error = log.takeFailure() { _failInPlaceStep(error) }
            guard ran else { return nil }
            let doors = log.takeRequests().map { request in
                guard let message = owned.lazy.compactMap({ $0.door(request.output) }).first else {
                    preconditionFailure("An owned member sends only on its own links.")
                }
                return message
            }
            return (doors + owned.flatMap { $0.drain(&model) }).map { (Self.box(of: $0), $0) }
        }
        /// The most a message's step sends: an awaited request's answer is one more message in the outbox.
        func sends(_ stored: AnyHashable) -> LinkSlots {
            if ownedLinks(stored) != nil { return LinkSlots([]) }
            let most = Model._sends(input(stored))
            guard stored.base is LinkedRequest else { return most }
            var counts = most.counts.isEmpty ? [0] : most.counts
            counts[0] += 1
            return LinkSlots(counts)
        }
        turns = { stored in
            let model = value(stored)
            return model._turnList.map { turn in
                LinkedTurn(name: Model._linkedName(turn), sends: Model._sends(turn), fairness: .turn(turn),
                           holdsActions: Model._holdsActions(turn)) {
                    everyPick { () -> LinkedMember.Outcome? in
                        var model = model
                        let (sent, failure) = _firstFailedAssert { stepping(&model, { $0._take(turn) }) }
                        if let failure { return .failed(failure) }
                        guard let sent else { return nil }
                        let taken = taken(&model, most: Model._sends(turn))
                        return .took((taken.value, taken.said + sent))
                    }
                }
            }
        }
        apply = { stored, message in
            let start = value(stored)
            // One step of the message on a copy of the value: nil when it is refused.
            func step(_ model: inout Model) -> LinkedMember.Taken? {
                if let links = ownedLinks(message) {
                    guard let sent = links.deliver(&model, message) else { return nil }
                    // The holder's own outputs, said by its `@Outputs(of:)` method for the owned member, are counted
                    // when they are made.
                    let taken = taken(&model, most: LinkSlots(Array(repeating: .max, count: ports.count)))
                    return (taken.value, taken.said + sent.map { (Self.box(of: $0), $0) })
                }
                let input = input(message)
                guard let request = message.base as? LinkedRequest else {
                    guard let sent = stepping(&model, { $0._apply(input) }) else { return nil }
                    let taken = taken(&model, most: Model._sends(input))
                    return (taken.value, taken.said + sent)
                }
                // The answer leaves by the outbox, to the caller, after what the step said.
                var reply: TransitionEffectObservation?
                guard let sent = stepping(&model, {
                    reply = $0._answer(input)
                    return reply != nil
                }), let reply else { return nil }
                let answered = taken(&model, most: sends(message), answering: LinkedMessage(to: request.caller,
                    LinkedAnswer(route: request.route, address: request.address, reply: reply, copy: request.copy,
                                 retired: request.retired)))
                return (answered.value, answered.said + sent)
            }
            return everyPick { () -> LinkedMember.Outcome? in
                var model = start
                let (took, failure) = _firstFailedAssert { step(&model) }
                if let failure { return .failed(failure) }
                return took.map { .took($0) }
            }
        }
        sendsOfInput = sends
        if let fairness = Model._linkedFairness {
            fairnessOf = { step, member in
                switch step {
                case .turn(let turn as Model._Turn): _LinkedFairness.conditions(fairness, of: .turn(turn), member: member)
                case .input(let message): _LinkedFairness.conditions(fairness, of: .input(input(message)), member: member)
                case .whole: _LinkedFairness.whole(fairness, member: member)
                default: preconditionFailure("A member's turn is of its own type.")
                }
            }
        }
        formal = { value($0)._linkedFormal }
        inputFormal = { stored in
            if let answer = stored.base as? LinkedAnswer { return answer.formal }
            if let links = ownedLinks(stored) { return links.formal(stored) }
            let formal = Model._linkedFormal(input(stored))
            return (stored.base as? LinkedRequest)?.formal(formal) ?? formal
        }
        inputName = { stored in ownedLinks(stored).map { $0.name(stored) } ?? Model._linkedName(input(stored)) }
    }
}

/// The links of a holder's owned member (`_LinkWiring.owned`), as the holder's member in the composer takes them.
struct LinkedOwnedLinks<Holder> {
    /// Whether a message the holder takes is for the owned member.
    let takes: (AnyHashable) -> Bool
    /// Takes such a message inside the holder's value: what the member then sent on its links, or nil when it refused.
    let deliver: (inout Holder, AnyHashable) -> [LinkedMessage]?
    /// A message the owned member sent through a door on one of its links in a step of the holder; nil for another's.
    let door: (TransitionEffectObservation) -> LinkedMessage?
    /// What the owned member, and its own owned members, said on their links in a step of the holder, such as a
    /// request their process awaits: taken out of the holder's value.
    let drain: (inout Holder) -> [LinkedMessage]
    /// A message for the owned member, as the export writes it in a mailbox, and its step's name.
    let formal: (AnyHashable) -> TLAValue
    let name: (AnyHashable) -> String
}

/// The export's spelling of what the macro hands the composer.
@_documentation(visibility: internal)
public enum _LinkedFormal {
    /// Adds an owned member's state, as the export writes it, to its holder's record `formal` under `role`.
    public static func owned<Member: _LinkedComposable>(_ member: Member, role: String, in formal: inout TLAValue) {
        guard case .record(let record) = formal else { preconditionFailure("A model's state is a record.") }
        formal = .record(TLARecord(record.fields + [TLARecord.Field(role, member._linkedFormal)]))
    }

    /// Adds owned copies' states to their holder's record under `role`: a function from each copy's id to its state, as
    /// the export writes a dictionary of copies (an empty one is the empty function, `<<>>`).
    public static func owned<Member: _LinkedComposable>(
        _ copies: [MemberID<Member>: Member], role: String, in formal: inout TLAValue
    ) {
        guard case .record(let record) = formal else { preconditionFailure("A model's state is a record.") }
        let value: TLAValue = copies.isEmpty
            ? .tuple([])
            : .function(Dictionary(uniqueKeysWithValues: copies.map { ($0.key.tlaValue, $0.value._linkedFormal) }))
        formal = .record(TLARecord(record.fields + [TLARecord.Field(role, value)]))
    }

    /// An owned member the composer cannot read yet: never composed (`_LinkWiring.owned`).
    public static func owned<Member>(_: Member, role _: String, in _: inout TLAValue) {}

    /// A member's output in its holder's mailbox, as the export writes it.
    public static func delivery<Member: _LinkedComposable>(_ output: Member._Output, from _: Member.Type) -> TLAValue {
        Member._linkedOutputFormal(output)
    }

    // swiftlint:disable unavailable_function
    /// An output of a member the composer cannot read yet: never composed (`_LinkWiring.unread`). Generated holders
    /// call it, so it cannot be unavailable.
    public static func delivery<Member, Output>(_ output: Output, from _: Member.Type) -> TLAValue {
        preconditionFailure("The composer never composes a member it cannot read.")
    }
    // swiftlint:enable unavailable_function

    static let effectsVariable = "requestedEffects"
    static let machinePosition = "pc"

    /// A model's state: the record of its formal variables.
    /// A model's state as the export writes it, its process's position, the machine's `pc`, named `position`.
    /// `locals` are the values the process keeps, by the machine's name for each, and whether it may be missing.
    public static func record(_ projection: TLAStateProjection?, position: String? = nil, locals: [String: Bool] = [:]) -> TLAValue {
        guard let projection else { preconditionFailure("A model's state has a formal projection.") }
        // What the last step said is the checker's bookkeeping, not a variable of the export: the composer keeps it in
        // the mailboxes instead.
        return .record(TLARecord(projection.entries.filter { $0.token.description != effectsVariable }.map { entry in
            let name = entry.token.description
            if let optional = locals[name] {
                // The machine keeps a value the process may not have yet as a sequence of at most one; the export
                // writes it as the value or `None`.
                func saved(_ slot: TLAValue) -> TLAValue {
                    slot.tupleElements?.first ?? .constant("None")
                }
                let value: TLAValue
                if !optional {
                    value = entry.value
                } else if case .function(let slots) = entry.value {
                    value = .function(slots.mapValues(saved))
                } else {
                    value = saved(entry.value)
                }
                return TLARecord.Field(String(name.dropFirst("process_".count)), value)
            }
            return TLARecord.Field(name == machinePosition ? position ?? name : name, entry.value)
        }))
    }

    /// A message that calls an action, as the export writes it: `[action |-> <<>>]` without arguments, and
    /// `[action |-> [label |-> value, ...]]` with them, each argument under its name in `labels`.
    public static func message(_ call: FormalActionCall?, labels: [String]) -> TLAValue {
        guard let call else { preconditionFailure("A model's action has a formal call.") }
        guard !call.arguments.isEmpty, labels.count == call.arguments.count else {
            return .record(TLARecord([.init(call.name, .tuple(call.arguments))]))
        }
        return .record(TLARecord([.init(call.name, .record(TLARecord(zip(labels, call.arguments).map { .init($0, $1) })))]))
    }

    /// A message that carries an output: `[output |-> <<>>]`, or its fields.
    public static func message(_ output: TransitionEffectObservation) -> TLAValue {
        guard let value = try? output.formalValue else { preconditionFailure("A model's output has a formal value.") }
        return value
    }
}

/// A copy whose process awaits answers: its family's routes, by call site, and its id, which its return addresses name.
struct LinkedCopyCaller {
    let routes: [Int: Int]
    let id: TLAValue
}

/// A process that awaits an answer, at one call site: one route of the system.
struct LinkedCaller: Hashable {
    let member: Int
    let site: Int
}

/// A request a caller awaits: the receiver's message, and where its answer goes back to.
struct LinkedRequest: Hashable {
    let input: AnyHashable
    /// The member whose process awaits the answer.
    let caller: Int
    /// The system's number for the caller's call site, as the export numbers its return addresses.
    let route: Int
    let address: LinkedReturnAddress
    /// The caller's id, when the caller is one of a holder's copies.
    var copy: TLAValue?
    /// The calling copy was removed: the answer goes to no one (`LinkedComposition.retireCalls`).
    var retired = false

    /// The request in its receiver's inbox: the action, with its caller among its arguments.
    func formal(_ action: TLAValue) -> TLAValue {
        guard case .record(let record) = action, record.fields.count == 1, let call = record.fields.first else {
            preconditionFailure("An action is written as a record of its name.")
        }
        var fields = [TLARecord.Field("_caller", LinkedAnswer.caller(route: route, site: address.site, copy: copy,
                                                                     retired: retired))]
        if case .record(let arguments) = call.value { fields += arguments.fields }
        return .record(TLARecord([.init(call.name, .record(TLARecord(fields)))]))
    }
}

/// An answer on its way back to the caller that awaits it.
struct LinkedAnswer: Hashable {
    let route: Int
    let address: LinkedReturnAddress
    let reply: TransitionEffectObservation
    /// The caller's id, when the caller is one of a holder's copies.
    var copy: TLAValue?
    /// The calling copy was removed: the answer is dropped when it leaves the outbox, as the export drops it.
    var retired = false

    /// A return address as the export writes it.
    static func caller(route: Int, site: Int, copy: TLAValue? = nil, retired: Bool = false) -> TLAValue {
        var fields: [TLARecord.Field] = [.init("site", .int(site)), .init("retired", .bool(retired))]
        if let copy { fields.append(.init("copy", copy)) }
        let address = TLARecord(fields)
        return .record(TLARecord([.init("caller\(route)", .record(address))]))
    }

    /// The answer in the answering model's outbox: the reply, with its caller.
    var formal: TLAValue {
        guard case .record(let record)? = try? reply.formalValue, record.fields.count == 1, let call = record.fields.first,
              case .record(let fields) = call.value else {
            preconditionFailure("An answer is written as a record of its name.")
        }
        let caller = TLARecord.Field("_caller", Self.caller(route: route, site: address.site, copy: copy, retired: retired))
        return .record(TLARecord([.init(call.name, .record(TLARecord([caller] + fields.fields)))]))
    }
}

private extension TLAValue {
    var tupleElements: [TLAValue]? { if case .tuple(let elements) = self { elements } else { nil } }
}

extension _LinkedComposable {
    /// A linked delivery is not an owned process action. Its route supplies the label.
    public static func _ownedAction(_: _Turn) -> _Action? { nil }
    public mutating func _observeOwned(_: _OwnedReadiness) {}
    public static func _ownedObservation(_: _Said) -> TransitionEffectObservation? { nil }
}
