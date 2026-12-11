/// A type a model can take as its key type parameter: `enum Closure<Key: ModelKey>`.
///
/// Inside the model a key supports equality, set membership, use as a dictionary key and use as a
/// sequence element, and nothing else: the compiler rejects ordering, arithmetic and any result that
/// depends on the order of a set of keys. So the model behaves the same for every key type, and a check
/// over a few `ModelValue`s, which TLA+ writes as model values, covers `String`, `Int` and every other
/// key type.
public protocol ModelKey: TLAValueType, Hashable {}

extension String: ModelKey {}
extension Int: ModelKey {}

/// An abstract key: a TLA+ model value. Two model values are equal when their names are, and nothing
/// else is known about them. The checker runs a generic model over model values, as TLC does.
public struct ModelValue: ModelKey, CustomStringConvertible {
    public let name: String

    public init(_ name: String) {
        self.name = name
    }

    /// The model values `k1` through `kcount`.
    public static func first(_ count: Int) -> [ModelValue] {
        count > 0 ? (1...count).map { ModelValue("k\($0)") } : []
    }

    public var description: String { name }
    public var tlaValue: TLAValue { .constant(name) }
    public static var defaultValue: ModelValue { ModelValue("k0") }
    public static var formalValueShape: FormalValueShape { .unsupported("model value") }
    @inlinable public static var _formalKind: _FormalKind { .constant }
    @inlinable public static func _formallyEqual(_ lhs: ModelValue, _ rhs: ModelValue) -> Bool { lhs.name == rhs.name }
    @inlinable public static func _formalHash(_ value: ModelValue, into hasher: inout Hasher) {
        _FormalHash.constant(value.name, into: &hasher)
    }

    public init?(formalValue: TLAValue) {
        guard case .constant(let name) = formalValue else { return nil }
        self.name = name
    }
}

extension ModelKey {
    /// Every value of this key type: the model's `CONSTANT` set of keys, named after its type parameter.
    /// Generated code spells the domain of a key-typed configuration input with it.
    public static func all(named parameter: String) -> Expr<Set<Self>> {
        Expr(.typeParameterValues(parameter))
    }
}
