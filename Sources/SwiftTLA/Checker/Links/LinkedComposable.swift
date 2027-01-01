/// The output type of a model that has none.
public typealias _NoOutput = Never

/// Model identity, embedded formal fields and typed operations used by the shared collector.
@_documentation(visibility: internal)
public protocol _LinkedComposable: _LinkedModel, _HeldFields {
    /// The model's own state as the export writes it: a record of its fields, without its linked members.
    var _linkedFormal: TLAValue { get }
    /// The export's name of a turn.
    static func _linkedName(_ turn: _Turn) -> String
    /// One of the model's public actions, as its holder sends it.
    associatedtype _Action
    /// The public action of a process turn, when it belongs to a pure owned tree.
    static func _ownedAction(_ turn: _Turn) -> _Action?
    /// A blocked turn reports capacity only at its current process position.
    /// This does not evaluate the step, its guards or its choices.
    func _turnIsCurrent(_ turn: _OwnedTurn) -> Bool
    /// Whether the turn refuses on this state: its step, tried on a copy of the one model that owns it, refuses
    /// without an error, an ambiguous choice or a failed assert. False whenever that is not known, so a caller may
    /// skip a turn only on true.
    func _turnRefuses(_ turn: _OwnedTurn) -> Bool
    mutating func _observeOwned(_ enabled: _OwnedReadiness)
    /// The ordered observation that leaves the root on this turn.
    static func _ownedObservation(_ output: _Said) -> TransitionEffectObservation?
    /// Whether every process of the model has finished: a state where nothing can run is stuck only if some process
    /// has not.
    var _finished: Bool { get }
}

extension _LinkedComposable {
    @_documentation(visibility: internal)
    public func _turnRefuses(_ turn: _OwnedTurn) -> Bool { false }

    /// A turn's export name is its case, written as Swift writes it.
    @_documentation(visibility: internal)
    public static func _linkedName(_ turn: _Turn) -> String { "\(turn)" }
}

/// The formal fields of an embedded model.
@_documentation(visibility: internal)
public enum _LinkedFormal {
    /// The empty function is the empty tuple in the exported model.
    public static func copies<Member>(_ copies: [MemberID<Member>: Member], _ record: (Member) -> TLAValue) -> TLAValue {
        copies.isEmpty ? .tuple([]) : .function(Dictionary(uniqueKeysWithValues: copies.map { ($0.key.tlaValue, record($0.value)) }))
    }

    static let effectsVariable = "requestedEffects"
    static let machinePosition = "pc"

    /// A model's state as the export writes it, its process's position, the machine's `pc`, named `position`.
    /// `locals` are the values the process keeps, by the machine's name for each, and whether it may be missing.
    public static func record(_ projection: TLAStateProjection?, position: String? = nil,
                              locals: [String: Bool] = [:], members: [TLARecord.Field] = []) -> TLAValue {
        guard let projection else { preconditionFailure("A model's state has a formal projection.") }
        // Queues carry emitted messages separately from the receiver’s fields.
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
        } + members))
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

/// Try a process turn on a copy of the model that owns it. Checks come before writes, so a step that refuses has
/// changed nothing, and the same state refuses it again wherever its holder runs it.
@_documentation(visibility: internal)
public func _probeRefuses<Model>(_ model: Model,
                                 _ take: (inout Model, ChoiceScript, _AuthoredAssertions) throws -> Bool) -> Bool {
    var trial = model
    let choices = ChoiceScript(single: true)
    var ran = true
    do {
        try _checkingAssertions(_AuthoredAssertions(sites: [])) { ran = try take(&trial, choices, $0) }
    } catch {
        return false
    }
    return !ran && !choices.ambiguous
}
