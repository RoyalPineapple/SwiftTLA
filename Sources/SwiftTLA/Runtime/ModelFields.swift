// The names of a model's state and configuration fields, which generated code lists. A running model and the
// checker both read them, so they live on the runtime side.

/// A generated machine whose immutable model parameters are represented by a
/// typed configuration. Cross-model composition uses these compiled outputs;
/// it never rebuilds the referenced model from its source specification.
public struct GeneratedModelFieldIdentity: Hashable, Sendable {
    public let swiftName: String
    public let formalName: String

    public init(swiftName: String, formalName: String) {
        self.swiftName = swiftName
        self.formalName = formalName
    }

    package var sourceName: String {
        guard swiftName.hasPrefix("`"), swiftName.hasSuffix("`") else { return swiftName }
        return String(swiftName.dropFirst().dropLast())
    }
}

public protocol GeneratedModelFields: Sendable {
    static var fieldIdentities: [PartialKeyPath<Self>: GeneratedModelFieldIdentity] { get }
    @_documentation(visibility: internal)
    mutating func _swiftTLARebuildStorage(scale: Int)
}

/// Supplies the typed configuration's values to a separate formal compiler client.
public protocol GeneratedModelConfiguration: Hashable, GeneratedModelFields {
    static var modelCompilationIdentity: String? { get }
    func formalParameters() throws -> TLAStateProjection
}

public struct EmptyModelConfiguration: GeneratedModelConfiguration {
    public static let modelCompilationIdentity: String? = nil
    public func formalParameters() throws -> TLAStateProjection { try .init(validating: []) }
    public init() {}
    public static var fieldIdentities: [PartialKeyPath<Self>: GeneratedModelFieldIdentity] { [:] }
}

/// A configuration can include an application type that has no checked value representation.
@_documentation(visibility: internal)
public func _systemParameter(_ name: String, _ value: any Sendable) throws -> TLAStateProjection.Entry {
    guard let token = TLAStateProjection.Token(validating: name),
          let field = value as? any TLAValueConvertible, field.sourceIssue == nil else {
        throw TLAStateProjectionDiagnostic.invalidValue(path: name)
    }
    return .init(token: token, value: field.tlaValue)
}

extension GeneratedModelFields {
    /// A model whose actions run untranslated Swift rebuilds each Set and Dictionary of its state in new storage, so
    /// `#check` can run an action again where those collections list their elements in another order. Other models
    /// keep their storage.
    @_documentation(visibility: internal)
    public mutating func _swiftTLARebuildStorage(scale: Int) {}
}

/// `value` with every Set and Dictionary in it, through arrays, optionals and other sets and dictionaries, copied into
/// new storage `scale` times larger than it needs. A Set's order follows its storage, so the copy may list the same
/// elements in another order.
@_documentation(visibility: internal)
public func _rebuiltStorage<Value>(_ value: Value, scale: Int) -> Value {
    guard let rebuilding = value as? any _StorageRebuilding, let rebuilt = rebuilding._rebuilt(scale: scale) as? Value else {
        return value
    }
    return rebuilt
}

protocol _StorageRebuilding {
    func _rebuilt(scale: Int) -> Self
}

extension Set: _StorageRebuilding {
    func _rebuilt(scale: Int) -> Self {
        var copy = Set(minimumCapacity: Swift.max(count, 1) * scale)
        for element in self { copy.insert(_rebuiltStorage(element, scale: scale)) }
        return copy
    }
}

extension Dictionary: _StorageRebuilding {
    func _rebuilt(scale: Int) -> Self {
        var copy = Dictionary(minimumCapacity: Swift.max(count, 1) * scale)
        for (key, value) in self { copy[_rebuiltStorage(key, scale: scale)] = _rebuiltStorage(value, scale: scale) }
        return copy
    }
}

extension Array: _StorageRebuilding {
    func _rebuilt(scale: Int) -> Self { map { _rebuiltStorage($0, scale: scale) } }
}

extension Optional: _StorageRebuilding {
    func _rebuilt(scale: Int) -> Self { map { _rebuiltStorage($0, scale: scale) } }
}
