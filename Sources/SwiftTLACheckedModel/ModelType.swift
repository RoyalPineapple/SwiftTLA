/// The type of a value in a checked model. There is no "unknown": a node without a type cannot
/// be built.
public indirect enum ModelType: Hashable, Sendable {
    case bool
    case int
    case string
    case set(ModelType)
    case array(ModelType)

    /// The element type of a collection, or `nil` for a type that has no elements.
    public var element: ModelType? {
        switch self {
        case .set(let element), .array(let element): element
        case .bool, .int, .string: nil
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
        }
    }
}
