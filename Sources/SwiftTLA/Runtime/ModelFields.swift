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
}

/// Supplies the typed configuration's values to a separate formal compiler client.
public protocol GeneratedModelConfiguration: Hashable, GeneratedModelFields {
    static var modelCompilationIdentity: String? { get }
    func formalParameters() throws -> TLAStateProjection
    /// The configuration whose `formalParameters()` are `projection`, or nil when its fields cannot be read back from
    /// their formal values. A check's own process rebuilds its configuration this way (`_ConfigurationWire`).
    @_documentation(visibility: internal)
    static func _restored(from projection: TLAStateProjection) throws -> Self?
}

extension GeneratedModelConfiguration {
    @_documentation(visibility: internal)
    public static func _restored(from projection: TLAStateProjection) throws -> Self? { nil }
}

public struct EmptyModelConfiguration: GeneratedModelConfiguration {
    public static let modelCompilationIdentity: String? = nil
    public func formalParameters() throws -> TLAStateProjection { try .init(validating: []) }
    public init() {}
    @_documentation(visibility: internal)
    public static func _restored(from projection: TLAStateProjection) throws -> Self? {
        projection.entries.isEmpty ? Self() : nil
    }
    public static var fieldIdentities: [PartialKeyPath<Self>: GeneratedModelFieldIdentity] { [:] }
}

/// A setting read back from its formal value under `formalName`, as the generated `_restored(from:)` of a
/// configuration reads each field.
@_documentation(visibility: internal)
public func _restoredSetting<Value>(_ projection: TLAStateProjection, _ formalName: String?, as type: Value.Type) -> Value? {
    guard let formalName, let token = TLAStateProjection.Token(validating: formalName) else { return nil }
    return projection._restoringField(token, as: type)
}

/// The rebuilt configuration. A generated `_restored(from:)` calls its initializers through this, so one `try` covers
/// those that check their settings' domains and those that cannot fail.
@_documentation(visibility: internal)
public func _restoredConfiguration<Configuration>(_ make: @autoclosure () throws -> Configuration) throws -> Configuration {
    try make()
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
