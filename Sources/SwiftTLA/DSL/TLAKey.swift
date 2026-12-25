/// A type a model can take as its key type parameter: `enum Closure<Key: TLAKey>`.
///
/// Inside the model a key supports equality, set membership, use as a dictionary key and use as a
/// sequence element, and nothing else: the compiler rejects ordering, arithmetic and any result that
/// depends on the order of a set of keys. So the model behaves the same for every key type, and a check
/// over a few `ModelValue`s, which TLA+ writes as model values, covers `String`, `Int` and every other
/// key type.
public protocol TLAKey: TLAValueType, Hashable {}

extension String: TLAKey {}
extension Int: TLAKey {}

// An app's own key type with a `String` or `Int` raw value conforms with one empty extension:
//
//     struct ModuleName: RawRepresentable, Hashable { let rawValue: String }
//     extension ModuleName: TLAKey {}
//
// Its formal value is its raw value (the raw-value extensions of `TLAValueType` give `tlaValue` and
// `init?(formalValue:)`). Its default value has the raw value "" or 0: a type that has no such value
// declares its own `defaultValue`.

extension TLAKey where Self: RawRepresentable, RawValue == String {
    public static var formalValueShape: FormalValueShape { .string }
    public static var _formalKind: _FormalKind { .string }
    public static var defaultValue: Self {
        guard let value = Self(rawValue: "") else {
            preconditionFailure("\(Self.self) has no value with the raw value \"\"; declare its defaultValue")
        }
        return value
    }
}

/// A key type that lists its values, such as a model's `CaseIterable` enum: its shape is its finite domain, as for every
/// other enum of the model, and it can stand in for a type parameter in a check.
extension TLAKey where Self: FiniteTLAValueDomain, Self: RawRepresentable, RawValue == String {
    public static var formalValueShape: FormalValueShape { .finite(typeName: String(describing: Self.self), values: tlaValues) }
}

extension TLAKey where Self: RawRepresentable, RawValue == Int {
    public static var formalValueShape: FormalValueShape { .integer }
    public static var _formalKind: _FormalKind { .integer }
    public static var defaultValue: Self {
        guard let value = Self(rawValue: 0) else {
            preconditionFailure("\(Self.self) has no value with the raw value 0; declare its defaultValue")
        }
        return value
    }
}

/// An abstract key: a TLA+ model value. Two model values are equal when their names are, and nothing
/// else is known about them. The checker runs a generic model over model values, as TLC does.
public struct ModelValue: TLAKey, CustomStringConvertible {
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

extension TLAKey {
    /// Every value of this key type: the model's `CONSTANT` set of keys, named after its type parameter.
    /// Generated code spells the domain of a key-typed configuration input with it.
    public static func all(named parameter: String) -> Expr<Set<Self>> {
        Expr(.typeParameterValues(parameter))
    }
}
