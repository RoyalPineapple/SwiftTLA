import SwiftTLADirect

// What a generated machine calls to take a step with the author's own compiled method.

/// Runs `body` on a copy of `model` once for each combination of its choices and gives each state it leaves to `visit`.
@_documentation(visibility: internal)
@inlinable
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, _ visit: (Model) throws -> Void
) throws {
    try SwiftTLADirect.forEachSuccessor(of: model, body, visit)
}

/// Builds the author's struct with every `anyOf` at its first value. The machine then sets the state.
@_documentation(visibility: internal)
@inlinable
public func _buildAuthoredModel<Model>(_ build: () throws -> Model) rethrows -> Model {
    try SwiftTLADirect.withFirstChoices(build)
}

/// The value of an action argument that the machine holds with its declaration.
@_documentation(visibility: internal)
@inlinable
public func _authoredArgument<Origin: _NativeFieldOrigin>(_ argument: _NativeFieldValue<Origin>) -> Origin.Value {
    argument.value
}

/// Marks one call of an author's method. The machine writes `try _authoredStep(model.method())` for every method:
/// a method that cannot throw needs no `try` of its own, and this function gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredStep(_ step: Void) throws {}

/// The requests the author's method made through `effects` during one run, in order.
@_documentation(visibility: internal)
public final class _AuthoredEffectLog: Sendable {
    @TaskLocal static var current: _AuthoredEffectLog?
    private let rows = Locked<[TransitionEffectObservation]>([])

    init() {}

    func takeRows() -> [TransitionEffectObservation] {
        rows.withLock { rows in
            defer { rows.removeAll(keepingCapacity: true) }
            return rows
        }
    }

    func append(_ row: TransitionEffectObservation) { rows.withLock { $0.append(row) } }
}

/// Records one request. The `effects` member of a model calls it from inside an action.
@_documentation(visibility: internal)
public func _recordAuthoredEffect(_ signature: String, _ arguments: [TransitionEffectObservation.Argument]) {
    guard let log = _AuthoredEffectLog.current else {
        preconditionFailure("An action asks for an effect only while its machine runs it. Send the action to the machine.")
    }
    log.append(.init(signature: signature, arguments: arguments))
}

/// `_forEachAuthoredSuccessor` for a model with effects: `visit` also gets the requests of the run that left the state.
@_documentation(visibility: internal)
public func _forEachAuthoredSuccessor<Model>(
    of model: Model, _ body: (inout Model) throws -> Void, effects visit: (Model, [TransitionEffectObservation]) throws -> Void
) throws {
    let log = _AuthoredEffectLog()
    try _AuthoredEffectLog.$current.withValue(log) {
        try SwiftTLADirect.forEachSuccessor(of: model, { model in
            // A refused run can leave requests behind. Each run starts with none.
            _ = log.takeRows()
            try body(&model)
        }, { try visit($0, log.takeRows()) })
    }
}

extension TransitionEffectObservation.Argument {
    /// The four lanes that the machine's state keeps for one argument.
    @_documentation(visibility: internal)
    public var _lanes: (tag: Int, integer: Int, string: String, boolean: Bool) {
        switch self {
        case .integer(let value): (0, value, "", false)
        case .string(let value): (1, 0, value, false)
        case .boolean(let value): (2, 0, "", value)
        }
    }
}

/// The result of one call of an author's turn method. Like `_authoredStep`, it gives the `try` a throwing call.
@_documentation(visibility: internal)
@inlinable
@inline(__always)
public func _authoredResult<Result>(_ result: Result) throws -> Result { result }

/// The text of an effect request as the machine's state stores text: a Swift string in some machines, a formal string in others.
@_documentation(visibility: internal)
public func _authoredEffectText(_ text: String) -> String { text }

@_documentation(visibility: internal)
public func _authoredEffectText(_ text: String) -> _NativeString { _NativeString(sourceString: text) }

/// The author's `OneOf` from the two parts of a generated union, of which one is set.
@_documentation(visibility: internal)
@inlinable
public func _authoredOneOf<StoredFirst, StoredSecond, First: TLAValueType, Second: TLAValueType>(
    _ parts: (StoredFirst?, StoredSecond?), _ first: (StoredFirst) throws -> First, _ second: (StoredSecond) throws -> Second
) rethrows -> OneOf<First, Second> {
    if let part = parts.0 { return .first(try first(part)) }
    return .second(try second(parts.1!))
}

/// A generated union from the author's `OneOf`.
@_documentation(visibility: internal)
@inlinable
public func _storedOneOf<First: TLAValueType, Second: TLAValueType, Stored>(
    _ value: OneOf<First, Second>, _ first: (First) throws -> Stored, _ second: (Second) throws -> Stored
) rethrows -> Stored {
    switch value {
    case .first(let part): try first(part)
    case .second(let part): try second(part)
    }
}
