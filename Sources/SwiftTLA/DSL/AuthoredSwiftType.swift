/// The Swift type an author wrote for a model value, with every typealias expanded.
///
/// The generated machine stores and computes with the author's own types. The emitter compares
/// this spelling with the Swift type it computes with: equal types need no conversion at all.
package indirect enum AuthoredSwiftType: Hashable, Sendable {
    case int, bool
    /// `Swift.String`, which compares canonically equivalent spellings as equal.
    case swiftString
    /// `FormalString`, which keeps each formal spelling distinct.
    case formalString
    /// An enum or struct the model declares, by its qualified name.
    case nominal(String)
    /// A type parameter of a generic model.
    case parameter(String)
    case optional(AuthoredSwiftType)
    case array(AuthoredSwiftType)
    case swiftSet(AuthoredSwiftType)
    case formalSet(AuthoredSwiftType)
    case swiftDictionary(AuthoredSwiftType, AuthoredSwiftType)
    case formalDictionary(AuthoredSwiftType, AuthoredSwiftType)
    /// `TotalMap`, a dictionary whose keys are fixed when it is made.
    case totalMap(AuthoredSwiftType, AuthoredSwiftType)
    case zeroBasedSequence(AuthoredSwiftType)
    /// `Pair`, `Triple`, `Quadruple` or `Quintuple`.
    case tuple([AuthoredSwiftType])
    case oneOf(AuthoredSwiftType, AuthoredSwiftType)
    /// A builder spelling such as `SetExpr` or `Function`, which names no stored Swift type.
    case builder(String)

    /// The type holds a `Swift.String` somewhere, so generated code converts it through its formal value.
    package var containsSwiftString: Bool {
        switch self {
        case .swiftString: true
        case .optional(let inner), .array(let inner), .swiftSet(let inner), .formalSet(let inner), .zeroBasedSequence(let inner):
            inner.containsSwiftString
        case .swiftDictionary(let key, let value), .formalDictionary(let key, let value), .totalMap(let key, let value),
             .oneOf(let key, let value):
            key.containsSwiftString || value.containsSwiftString
        case .tuple(let elements): elements.contains { $0.containsSwiftString }
        default: false
        }
    }

    /// Swift equality and hashing of the value agree with its formal identity, so a Swift
    /// `Set` or `Dictionary` of it needs no identity of its own.
    package var usesNativeScalarStorage: Bool {
        switch self {
        case .int, .bool: true
        case .array(let element), .swiftSet(let element): element.usesNativeScalarStorage
        case .swiftDictionary(let key, let value): key.usesNativeScalarStorage && value.usesNativeScalarStorage
        default: false
        }
    }

    /// A Swift `Dictionary` whose keys or values compare by Swift equality that the formal identity does not share.
    package var isSwiftDictionaryOfFormalValues: Bool {
        if case .swiftDictionary = self { return !usesNativeScalarStorage }
        return false
    }

    package var isCollection: Bool {
        switch self {
        case .swiftDictionary, .formalDictionary, .totalMap, .zeroBasedSequence: true
        default: false
        }
    }
}
