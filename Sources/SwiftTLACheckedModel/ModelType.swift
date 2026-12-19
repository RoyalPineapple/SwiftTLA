/// The type of a value in a checked model. There is no "unknown": a node without a type cannot
/// be built.
public indirect enum ModelType: Hashable, Sendable {
    case bool
    case int
    case string
    case set(ModelType)
    case array(ModelType)
    /// `T?`, one level only: `Expr` and `Model` refuse an optional of an optional.
    case optional(ModelType)

    /// Whether an optional appears directly inside an optional anywhere in the type.
    public var hasNestedOptional: Bool {
        switch self {
        case .bool, .int, .string: false
        case .set(let inner), .array(let inner): inner.hasNestedOptional
        case .optional(.optional): true
        case .optional(let inner): inner.hasNestedOptional
        }
    }

    public var isOptional: Bool { if case .optional = self { true } else { false } }

    /// The element type of a collection, or `nil` for a type that has no elements.
    public var element: ModelType? {
        switch self {
        case .set(let element), .array(let element): element
        case .bool, .int, .string, .optional: nil
        }
    }
}

extension ModelType: CustomStringConvertible {
    public var description: String {
        switch self {
        case .bool: "bool"
        case .int: "int"
        case .string: "string"
        case .set(let element): "set(\(element))"
        case .array(let element): "array(\(element))"
        case .optional(let wrapped): "optional(\(wrapped))"
        }
    }
}
