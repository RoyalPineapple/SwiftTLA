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
    /// An enum with its case declarations in source order.
    case enumeration(Enumeration)

    /// `[Key: Value]`: a value for each of some keys.
    case dictionary(ModelType, ModelType)
    /// A Swift `struct` of stored properties: a value with named parts.
    case record(Record)
    /// `MemberID<Light>`: the key of one copy of the member model `Light`. Two ids are equal or not, and nothing else
    /// is known about them. A check takes them from a pool of a given size.
    case identifier(String)

    public struct Record: Hashable, Sendable {
        public struct Field: Hashable, Sendable {
            public let name: String, type: ModelType
            public init(name: String, type: ModelType) { self.name = name; self.type = type }
        }
        public let name: String, fields: [Field]
        public init(name: String, fields: [Field]) { self.name = name; self.fields = fields }
    }

    /// An enum by its name and its cases, in the order written. `text` is what a case is
    /// called outside Swift: its raw `String` value when it has one, otherwise its name.
    public struct Enumeration: Hashable, Sendable {
        public struct Case: Hashable, Sendable {
            public let name: String, text: String
            public let fields: [Record.Field]
            public init(name: String, text: String, fields: [Record.Field] = []) {
                self.name = name
                self.text = text
                self.fields = fields
            }
        }
        public let name: String, cases: [Case]
        public let tagged: Bool
        public init(name: String, cases: [Case], effects: Bool = false) {
            self.name = name
            self.cases = cases
            tagged = effects || cases.contains { !$0.fields.isEmpty }
        }
    }

    /// Whether an optional appears directly inside an optional anywhere in the type.
    public var hasNestedOptional: Bool {
        switch self {
        case .bool, .int, .string, .identifier: false
        case .enumeration(let declared): declared.cases.contains { $0.fields.contains { $0.type.hasNestedOptional } }
        case .set(let inner), .array(let inner): inner.hasNestedOptional
        case .record(let declared): declared.fields.contains { $0.type.hasNestedOptional }
        case .dictionary(let key, let value): key.hasNestedOptional || value.hasNestedOptional
        case .optional(.optional): true
        case .optional(let inner): inner.hasNestedOptional
        }
    }

    public var isOptional: Bool { if case .optional = self { true } else { false } }

    /// The element type of a collection, or `nil` for a type that has no elements.
    public var element: ModelType? {
        switch self {
        case .set(let element), .array(let element): element
        case .bool, .int, .string, .optional, .enumeration, .record, .dictionary, .identifier: nil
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
        case .enumeration(let declared): "enum(\(declared.name))"
        case .record(let declared): "record(\(declared.name))"
        case .dictionary(let key, let value): "dictionary(\(key), \(value))"
        case .identifier(let model): "MemberID<\(model)>"
        }
    }
}
