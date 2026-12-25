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
    /// The output, if `said` is one of the model's own outputs, which go to its holder.
    static func _linkedOutput(_ said: _Said) -> _Output?
    /// An output in its holder's mailbox, as the export writes it.
    static func _linkedOutputFormal(_ output: _Output) -> TLAValue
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
            /// A copies link: declares the copies family, held by `holder`, whose copies are given the holder's links
            /// `given` (by label, each a member's number), and returns the family's number.
            case copies(declare: (_ composition: inout LinkedComposition, _ holder: Int, _ given: [String: Int]) -> Int,
                        bindings: [String: String])
        }
        let role: String
        let target: Target
        /// What the holder said on this link, as the member's message.
        let carries: (Holder._Said) -> AnyHashable?
        /// For a copies link, what the holder said on it: the copy's id and the copy's message.
        var carriesToCopy: ((Holder._Said) -> (id: AnyHashable, message: AnyHashable)?)?
    }

    var links: [Link] = []
    /// The roles of links to members the composer cannot read yet: they are not `_LinkedComposable`.
    var unread: [String] = []

    /// Declares the link `role` to `member`, with mailboxes of `capacity`. The holder's `@Outputs(of:)` method `handler`
    /// takes what the member's outbox carries, which `delivers` makes the holder's input; `carries` gives the member's
    /// message for what the holder sends on this link.
    public mutating func link<Member: _LinkedComposable>(
        _ member: Member, role: String, capacity: Int, handler: String, given bindings: [String: String],
        delivers: @escaping (Member._Output) -> Holder._Input, carries: @escaping (Holder._Said) -> Member._Action?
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
            }))
    }

    /// Declares the copies link `role`, `@Linked var ms: [MemberID<Member>: Member]`, each copy with mailboxes of
    /// `capacity`. A copy exists from the step that puts its id in the dictionary, which `members` reads; from then on
    /// its value is its own. The holder's `@Outputs(of:)` method `handler` takes what each copy's outbox carries, which
    /// `delivers` makes the holder's input with the copy's id; `carries` gives the copy and its message for what the
    /// holder sends on this link. `given` names, for each link a copy is given (`M(svc: \Self.$svc)`), the holder's
    /// link that it is.
    public mutating func copies<Member: _LinkedComposable>(
        role: String, capacity: Int, handler: String, given bindings: [String: String] = [:],
        members: @escaping (Holder) -> [MemberID<Member>: Member],
        delivers: @escaping (MemberID<Member>, Member._Output) -> Holder._Input,
        carries: @escaping (Holder._Said) -> (MemberID<Member>, Member._Action)?
    ) {
        var link = Link(role: role, target: .copies(declare: { composition, holder, given in
            composition.linkCopies(role: role, heldBy: holder, capacity: capacity, outputsHandler: handler, given: given,
                                   members: members) { id, output in
                let input = delivers(id, output)
                return LinkedMessage(to: holder, LinkedKeyed(input, key: Holder._linkedKey(input)))
            }
        }, bindings: bindings), carries: { _ in nil })
        link.carriesToCopy = { said in
            carries(said).map { id, action in
                let input = Member._linkedInput(action)
                return (AnyHashable(id), AnyHashable(LinkedKeyed(input, key: Member._linkedKey(input))))
            }
        }
        links.append(link)
    }

    /// A copies link to a model the composer cannot read yet.
    public mutating func copies<Member, Output, Action>(
        role: String, capacity: Int, handler: String, given bindings: [String: String] = [:],
        members: @escaping (Holder) -> [MemberID<Member>: Member],
        delivers: @escaping (MemberID<Member>, Output) -> Holder._Input,
        carries: @escaping (Holder._Said) -> (MemberID<Member>, Action)?
    ) {
        unread.append(role)
    }

    /// A link to a member the composer cannot read yet. The holder still compiles and runs; the composer names the
    /// link instead of composing it (`LinkedComposition(composing:)`).
    public mutating func link<Member, Output, Action>(
        _ member: Member, role: String, capacity: Int, handler: String, given bindings: [String: String],
        delivers: @escaping (Output) -> Holder._Input, carries: @escaping (Holder._Said) -> Action?
    ) {
        unread.append(role)
    }

    /// Declares the link `role` that the holder's own holder gives it, to a `Member`: what it says on the link,
    /// `carries`, goes to that member's inbox.
    public mutating func given<Member: _LinkedComposable>(
        role: String, to _: Member.Type, carries: @escaping (Holder._Said) -> Member._Action?
    ) {
        links.append(Link(role: role, target: .given, carries: { said in
            carries(said).map(Member._linkedInput).map { AnyHashable(LinkedKeyed($0, key: Member._linkedKey($0))) }
        }))
    }

    /// A given link to a member the composer cannot read yet.
    public mutating func given<Member, Action>(role: String, to _: Member.Type, carries: @escaping (Holder._Said) -> Action?) {
        unread.append(role)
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
        given: [String: Int], unread: inout [String], toHolder: @escaping (Model._Said) -> LinkedMessage
    ) -> Int {
        var wiring = _LinkWiring<Model>()
        model._compose(&wiring)
        unread += wiring.unread
        let number = members.count
        func member(_ ports: [LinkedPort<Model._Said>]) -> LinkedMember {
            LinkedMember(composable: model, role: role, holder: holder, capacity: capacity, outputsHandler: outputsHandler,
                         ports: ports)
        }
        // A stand-in until the members it links are numbered, which its ports name.
        members.append(member([]))
        var ports: [LinkedPort<Model._Said>] = [holder == nil ? .leaves : .to(.outbox(of: number), toHolder)]
        // The member each link reaches, by role: a holder gives a member only links it declared before it.
        var reached: [String: Int] = [:]
        func resolved(_ bindings: [String: String]) -> [String: Int] {
            var links: [String: Int] = [:]
            for (label, target) in bindings {
                guard let number = reached[target] else {
                    unread.append(target)
                    continue
                }
                links[label] = number
            }
            return links
        }
        for link in wiring.links {
            let linked: Int
            switch link.target {
            case .member(let add, let bindings):
                linked = add(&self, number, resolved(bindings), &unread)
            case .copies(let declare, let bindings):
                let family = declare(&self, number, resolved(bindings))
                guard let carries = link.carriesToCopy else { preconditionFailure("A copies link names its copies.") }
                ports.append(.toCopies { said in
                    guard let sent = carries(said) else { preconditionFailure("A message is said on its own link.") }
                    return LinkedMessage(toCopy: sent.id, of: family, sent.message)
                })
                continue
            case .given:
                guard let number = given[link.role] else {
                    unread.append(link.role)
                    ports.append(.leaves)
                    continue
                }
                linked = number
            }
            reached[link.role] = linked
            ports.append(.to(.inbox(of: linked)) { said in
                guard let message = link.carries(said) else { preconditionFailure("A message is said on its own link.") }
                return LinkedMessage(to: linked, message)
            })
        }
        members[number] = member(ports)
        return number
    }
}

extension LinkedMember {
    /// A model the macro wrote the composer's view of (`_LinkedComposable`): its values and messages are stored keyed.
    init<Model: _LinkedComposable>(
        composable model: Model, role: String?, holder: Int?, capacity: Int, outputsHandler: String?,
        ports: [LinkedPort<Model._Said>]
    ) {
        precondition(model._said.isEmpty, "A model starts with nothing said.")
        self.role = role
        self.holder = holder
        within = []
        self.capacity = capacity
        self.outputsHandler = outputsHandler
        func keyed(_ model: Model) -> AnyHashable { AnyHashable(LinkedKeyed(model, key: model._linkedKey)) }
        initial = keyed(model)
        self.ports = ports.map(\.lead)
        func taken(_ model: inout Model, most: LinkSlots) -> Taken {
            let said = LinkedMember.routed(model._said, ports: ports, port: Model._port, most: most)
            model._said.removeAll()
            return (keyed(model), said)
        }
        func value(_ stored: AnyHashable) -> Model {
            guard let keyed = stored.base as? LinkedKeyed<Model> else { preconditionFailure("A member's value is of its own type.") }
            return keyed.value
        }
        func input(_ stored: AnyHashable) -> Model._Input {
            guard let keyed = stored.base as? LinkedKeyed<Model._Input> else {
                preconditionFailure("A message is routed to a member of another type.")
            }
            return keyed.value
        }
        turns = { stored in
            let model = value(stored)
            return model._turnList.map { turn in
                LinkedTurn(name: Model._linkedName(turn), sends: Model._sends(turn)) {
                    var model = model
                    guard model._take(turn) else { return nil }
                    return taken(&model, most: Model._sends(turn))
                }
            }
        }
        apply = { stored, message in
            var model = value(stored)
            let input = input(message)
            guard model._apply(input) else { return nil }
            return taken(&model, most: Model._sends(input))
        }
        sendsOfInput = { Model._sends(input($0)) }
        formal = { value($0)._linkedFormal }
        inputFormal = { Model._linkedFormal(input($0)) }
        inputName = { Model._linkedName(input($0)) }
        waitsForIdle = Model._inputsWaitForIdle
    }
}

extension LinkedComposition {
    /// Declares a copies link of a composable holder (`_LinkWiring.copies`), family number `families.count`, and
    /// returns that number. Each copy is a member of its own: its outbox goes to the holder (`outbox`), and each link
    /// it is given goes to the inbox of the holder's member `given` names. A copy that holds members of its own is not
    /// composed yet.
    mutating func linkCopies<Holder: _LinkedComposable, Model: _LinkedComposable>(
        role: String, heldBy holder: Int, capacity: Int, outputsHandler: String, given: [String: Int],
        members: @escaping (Holder) -> [MemberID<Model>: Model],
        outbox: @escaping (MemberID<Model>, Model._Output) -> LinkedMessage
    ) -> Int {
        func keyed(_ model: Model) -> AnyHashable { AnyHashable(LinkedKeyed(model, key: model._linkedKey)) }
        families.append(LinkedCopyFamily(
            role: role, holder: holder, within: [], capacity: capacity, outputsHandler: outputsHandler,
            held: { value in
                guard let holder = value.base as? LinkedKeyed<Holder> else {
                    preconditionFailure("A holder's value is of its own type.")
                }
                return members(holder.value).sorted { $0.key.number < $1.key.number }
                    .map { (AnyHashable($0.key), keyed($0.value)) }
            },
            member: { number, stored, value in
                guard let id = stored.base as? MemberID<Model>, let model = (value.base as? LinkedKeyed<Model>)?.value else {
                    preconditionFailure("A copy's id and value are of its link's types.")
                }
                var wiring = _LinkWiring<Model>()
                model._compose(&wiring)
                precondition(wiring.unread.isEmpty, "A copy's links are all composable.")
                var ports: [LinkedPort<Model._Said>] = [.to(.outbox(of: number)) { said in
                    guard let output = Model._linkedOutput(said) else {
                        preconditionFailure("A member's outbox carries only its outputs.")
                    }
                    return outbox(id, output)
                }]
                for link in wiring.links {
                    guard case .given = link.target, let target = given[link.role] else {
                        preconditionFailure("A copy that holds members of its own is not composed yet ('\(link.role)').")
                    }
                    ports.append(.to(.inbox(of: target)) { said in
                        guard let message = link.carries(said) else { preconditionFailure("A message is said on its own link.") }
                        return LinkedMessage(to: target, message)
                    })
                }
                return LinkedMember(composable: model, role: role, holder: holder, capacity: capacity,
                                    outputsHandler: outputsHandler, ports: ports)
            },
            formalID: { ($0.base as? MemberID<Model>)?.tlaValue ?? .string("\($0)") }))
        return families.count - 1
    }
}

/// The export's spelling of what the macro hands the composer.
@_documentation(visibility: internal)
public enum _LinkedFormal {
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
    public static func record(_ projection: TLAStateProjection?, position: String? = nil) -> TLAValue {
        guard let projection else { preconditionFailure("A model's state has a formal projection.") }
        // What the last step said is the checker's bookkeeping, not a variable of the export: the composer keeps it in
        // the mailboxes instead.
        return .record(TLARecord(projection.entries.filter { $0.token.description != effectsVariable }.map { entry in
            let name = entry.token.description
            return TLARecord.Field(name == machinePosition ? position ?? name : name, entry.value)
        }))
    }

    /// A message that calls an action: `[action |-> <<arguments>>]`.
    public static func message(_ call: FormalActionCall?) -> TLAValue {
        guard let call else { preconditionFailure("A model's action has a formal call.") }
        return .record(TLARecord([.init(call.name, .tuple(call.arguments))]))
    }

    /// A message that carries an output: `[output |-> <<>>]`, or its fields.
    public static func message(_ output: TransitionEffectObservation) -> TLAValue {
        guard let value = try? output.formalValue else { preconditionFailure("A model's output has a formal value.") }
        return value
    }
}
