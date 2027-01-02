/// Record members are evaluated in declaration order for diagnostics and byte order for capture.
@_documentation(visibility: internal)
public struct _NativeProjectionRecord: Sendable {
    public let names: [String]
    package let canonicalOrder: [Int]?
    /// The UTF-8 of each name, so a sink copies bytes instead of re-encoding a string per state.
    package let utf8Names: [[UInt8]]

    public init(_ names: [String]) {
        self.names = names
        let tokens = names.compactMap(TLAStateProjection.Token.init(validating:))
        canonicalOrder = tokens.count == names.count && Set(tokens).count == names.count
            ? names.indices.sorted { names[$0].utf8.lexicographicallyPrecedes(names[$1].utf8) } : nil
        utf8Names = names.map { Array($0.utf8) }
    }
}

/// A formal value fixed at compile time: an enum case, a model value or a control location.
@_documentation(visibility: internal)
public struct _NativeFormalLiteral: Sendable {
    package enum Kind: Sendable {
        case string, constant, other
        /// Not a valid projection value; a sink treats it as projected.
        case invalid
    }

    public let value: TLAValue
    /// Decided once, so a sink branches on it without reading `value`.
    package let kind: Kind
    /// The UTF-8 of a string or constant literal; empty for every other value.
    package let utf8: [UInt8]

    public init(_ value: TLAValue) {
        self.value = value
        let valid = (try? TLAStateProjection.validate(value, at: "")) != nil
        switch value {
        case .string(let text):
            kind = valid ? .string : .invalid
            utf8 = Array(text.utf8)
        case .constant(let text):
            kind = valid ? .constant : .invalid
            utf8 = Array(text.utf8)
        default:
            kind = valid ? .other : .invalid
            utf8 = []
        }
    }
}

/// A native value that writes its own formal projection, such as an evaluated VIEW.
@_documentation(visibility: internal)
public protocol _NativeFormalValue: Sendable {
    func _visitFormalValue<Sink: _NativeProjectionSink>(into sink: inout Sink) throws
}

/// Generated code supplies the typed values. Each sink owns its representation.
///
/// Each method describes one formal value. `projected` is the materialised escape for a value whose
/// formal shape the compiler cannot fix, such as a function whose keys may be integers or strings.
@_documentation(visibility: internal)
public protocol _NativeProjectionSink: Sendable {
    mutating func projected(_ value: TLAValue) throws
    mutating func integer(_ value: Int) throws
    mutating func boolean(_ value: Bool) throws
    /// A formal string, without normalization.
    mutating func string(_ value: String) throws
    mutating func literal(_ value: _NativeFormalLiteral) throws
    mutating func record(_ layout: _NativeProjectionRecord, _ field: (Int, inout Self) throws -> Void) throws
    /// A tuple of `count` positions, written in order.
    mutating func tuple(_ count: Int, _ element: (Int, inout Self) throws -> Void) throws
    /// A sequence: the tuple of its elements in order.
    mutating func sequence<C: Collection>(_ elements: C, _ write: (C.Element, inout Self) throws -> Void) throws
    mutating func members<C: Collection & Sendable>(_ members: C, _ write: (C.Element, inout Self) throws -> Void) throws where C.Element: Sendable
    /// A function whose keys are never integers or strings, so its formal value is always a mapping.
    mutating func function<S: Sequence, K, V>(
        _ entries: S, key: (K, inout Self) throws -> Void, value: (V, inout Self) throws -> Void
    ) throws where S.Element == (key: K, value: V)
    /// A function on integers. On exactly 1..n it is a sequence.
    mutating func integerFunction<S: Sequence, V>(_ entries: S, value: (V, inout Self) throws -> Void) throws
        where S.Element == (key: Int, value: V)
    /// A function on formal strings: a record.
    mutating func stringFunction<S: Sequence, K, V>(
        _ entries: S, key: (K) -> String, value: (V, inout Self) throws -> Void
    ) throws where S.Element == (key: K, value: V)
    mutating func field<T>(_ token: TLAStateProjection.Token, _ value: T, _ write: (T, inout Self) throws -> Void) throws
}

/// The formal value of one value of the author's, as `write` walks it: an action's argument in a formal call.
@_documentation(visibility: internal)
public func _nativeFormalArgument<T>(
    _ value: T, _ write: (T, inout _NativeProjectionCollector) throws -> Void
) throws -> TLAValue {
    try _NativeProjectionCollector.project(value, write)
}

@_documentation(visibility: internal)
public struct _NativeProjectionCollector: _NativeProjectionSink {
    private var entries: [TLAStateProjection.Entry] = []
    private var value: TLAValue?

    private let omittingHolderOutputs: Bool

    public init() { omittingHolderOutputs = false }
    init(omittingHolderOutputs: Bool) { self.omittingHolderOutputs = omittingHolderOutputs }

    fileprivate static func project<T>(_ input: T, _ write: (T, inout Self) throws -> Void) throws -> TLAValue {
        var child = Self()
        try write(input, &child)
        guard let value = child.value else { throw TLAStateProjectionDiagnostic.invalidValue(path: "missing projected value") }
        return value
    }
    // The scalar writers never throw here, but they keep the protocol's `throws`: generated code writes every
    // value with one spelling, whichever sink it is given.
    public mutating func projected(_ value: TLAValue) throws { self.value = value }
    public mutating func integer(_ value: Int) throws { self.value = .int(value) }
    public mutating func boolean(_ value: Bool) throws { self.value = .bool(value) }
    public mutating func string(_ value: String) throws { self.value = .string(value) }
    public mutating func literal(_ value: _NativeFormalLiteral) throws { self.value = value.value }
    public mutating func record(_ layout: _NativeProjectionRecord, _ field: (Int, inout Self) throws -> Void) throws {
        value = try .record(TLARecord(layout.names.enumerated().map { index, name in
            .init(name, try Self.project(index, field))
        }))
    }
    public mutating func tuple(_ count: Int, _ element: (Int, inout Self) throws -> Void) throws {
        value = .tuple(try (0..<count).map { try Self.project($0, element) })
    }
    public mutating func sequence<C: Collection>(_ elements: C, _ write: (C.Element, inout Self) throws -> Void) throws {
        value = .tuple(try elements.map { try Self.project($0, write) })
    }
    public mutating func members<C: Collection & Sendable>(_ members: C, _ write: (C.Element, inout Self) throws -> Void) throws where C.Element: Sendable {
        value = try TLAStateProjection.losslessSet(members) { try Self.project($0, write) }
    }
    public mutating func function<S: Sequence, K, V>(
        _ entries: S, key: (K, inout Self) throws -> Void, value write: (V, inout Self) throws -> Void
    ) throws where S.Element == (key: K, value: V) {
        try mapping(entries, key: { try Self.project($0, key) }, value: write)
    }
    public mutating func integerFunction<S: Sequence, V>(_ entries: S, value write: (V, inout Self) throws -> Void) throws
        where S.Element == (key: Int, value: V) {
        try mapping(entries, key: { .int($0) }, value: write)
    }
    public mutating func stringFunction<S: Sequence, K, V>(
        _ entries: S, key: (K) -> String, value write: (V, inout Self) throws -> Void
    ) throws where S.Element == (key: K, value: V) {
        try mapping(entries, key: { .string(key($0)) }, value: write)
    }
    /// The formal value of a native dictionary, with the same duplicate check as its materialised projection.
    private mutating func mapping<S: Sequence, K, V>(
        _ entries: S, key: (K) throws -> TLAValue, value write: (V, inout Self) throws -> Void
    ) throws where S.Element == (key: K, value: V) {
        var result: [TLAValue: TLAValue] = [:]
        for entry in entries {
            let index = try key(entry.key)
            guard try result.updateValue(Self.project(entry.value, write), forKey: index) == nil else {
                throw TLAStateProjectionDiagnostic.invalidValue(path: "duplicate formal function key")
            }
        }
        value = .function(result)
    }
    public mutating func field<T>(_ token: TLAStateProjection.Token, _ value: T, _ write: (T, inout Self) throws -> Void) throws {
        // The holder routes its requests within the turn. Identify the compiler's
        // typed outbox even when an authored field owns the usual formal name.
        if omittingHolderOutputs && T.self == [TransitionEffectObservation].self { return }
        entries.append(.init(token: token, value: try Self.project(value, write)))
    }
    public func projection() throws -> TLAStateProjection { try TLAStateProjection(validating: entries) }
}
