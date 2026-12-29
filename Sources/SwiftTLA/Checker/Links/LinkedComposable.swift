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

extension _LinkedComposable where Self: SystemMemberModel, _Input == Subject.Action {
    /// A model that takes only its own actions: each is the call the export writes for it.
    @_documentation(visibility: internal)
    public static func _linkedFormal(_ input: _Input) -> TLAValue {
        _LinkedFormal.message(try? Subject._systemFormalCall(for: input), labels: Subject._systemFormalLabels(for: input))
    }

    /// A model that takes only its own actions: each is named as the export names the call.
    @_documentation(visibility: internal)
    public static func _linkedName(_ input: _Input) -> String {
        (try? Subject._systemFormalCall(for: input).name) ?? "\(input)"
    }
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

private extension TLAValue {
    var tupleElements: [TLAValue]? { if case .tuple(let elements) = self { elements } else { nil } }
}

extension _LinkedComposable {
    /// A linked delivery is not an owned process action. Its route supplies the label.
    public static func _ownedAction(_: _Turn) -> _Action? { nil }
    public mutating func _observeOwned(_: _OwnedReadiness) {}
    public static func _ownedObservation(_: _Said) -> TransitionEffectObservation? { nil }
}

extension _LinkedComposable {
    @_documentation(visibility: internal)
    public static func _returnSlots(_ action: _Action) -> Int { _sends(_linkedInput(action))[0] }

    @_documentation(visibility: internal)
    public static func _returnSlots<M: SystemMemberMachine>(_ machine: M, _ site: Int) throws -> Int
        where M.SystemModel == Self {
        let turns = try _fixedTurns ?? machine._systemModelForStep()._turnList
        if let turn = turns.first(where: { ($0 as? _OwnedTurn)?.number == site }) { return _sends(turn)[0] }
        guard turns.indices.contains(site - 1) else { throw SystemMachineError.memberMismatch }
        return _sends(turns[site - 1])[0]
    }
}
