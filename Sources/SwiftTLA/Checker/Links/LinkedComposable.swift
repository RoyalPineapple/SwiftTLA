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
        _LinkedFormal.message(try? Machine._systemFormalCall(for: input))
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
            /// given, the holder's link that it is.
            case copies(add: (_ composition: inout LinkedComposition, _ holder: Int, _ given: [String: Int]) -> Int,
                        bindings: [String: String])
        }
        let role: String
        let target: Target
        /// What the holder said on this link, as the member's message.
        let carries: (Holder._Said) -> AnyHashable?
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
        links.append(Link(
            role: role,
            target: .copies(add: { composition, holder, given in
                family = composition.linkCopies(LinkedCopyFamily(
                    role: role, holder: holder, within: [], capacity: capacity, outputsHandler: handler,
                    held: { stored in
                        guard let value = stored.base as? LinkedKeyed<Holder> else {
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
                        var wiring = _LinkWiring<Copy>()
                        copy.value._compose(&wiring)
                        var ports: [LinkedPort<Copy._Said>] = [.to(.outbox(of: number), toHolder)]
                        for link in wiring.links {
                            guard case .given = link.target, let linked = given[link.role] else {
                                preconditionFailure("A copy holds no member, and its holder gives it every link it needs.")
                            }
                            ports.append(.to(.inbox(of: linked)) { said in
                                guard let message = link.carries(said) else {
                                    preconditionFailure("A message is said on its own link.")
                                }
                                return LinkedMessage(to: linked, message)
                            })
                        }
                        return LinkedMember(composable: copy.value, role: role, holder: holder, capacity: capacity,
                                            outputsHandler: handler, ports: ports)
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
                _ = add(&self, number, links)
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
