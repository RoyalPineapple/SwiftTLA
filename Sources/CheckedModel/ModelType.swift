/// The type of a value in a checked model. There is no "unknown": a node without a type cannot
/// be built.
public indirect enum ModelType: Hashable, Sendable, Codable {
    case bool
    case int
    case string
    /// Even empty ranges keep both bounds. Their sets of elements would all be equal.
    public enum Bounds: Hashable, Sendable, Codable { case closed, halfOpen }
    case range(Bounds)
    case set(ModelType)
    case array(ModelType)
    /// `T?`, one level only: `Expr` and `Model` refuse an optional of an optional.
    case optional(ModelType)
    /// An enum with its case declarations in source order.
    case enumeration(Enumeration)
    /// In the payload of an indirect enum, a reference to its enclosing declaration.
    case recursiveEnum(String)

    /// `[Key: Value]`: a value for each of some keys.
    case dictionary(ModelType, ModelType)
    /// `TotalMap<Key, Value>` keeps the keys it was given. Both reads and writes require an existing key.
    case totalMap(ModelType, ModelType)
    /// A Swift `struct` of stored properties: a value with named parts.
    case record(Record)
    /// `MemberID<Light>`: the key of one copy of the member model `Light`. Two ids are equal or not, and nothing else
    /// is known about them. A check takes them from a pool of a given size.
    case identifier(String)
    /// A generic parameter constrained to TLAKey. Its representation is known only at configuration time.
    case key(String)

    public struct Record: Hashable, Sendable, Codable {
        public struct Field: Hashable, Sendable, Codable {
            public let name: String, type: ModelType
            public init(name: String, type: ModelType) { self.name = name; self.type = type }
        }
        public let name: String, fields: [Field]
        /// SwiftTLA's Pair, Triple, Quadruple and Quintuple have named Swift
        /// properties but use ordered, one-based positions in TLA+.
        package let isTuple: Bool
        public init(name: String, fields: [Field]) { self.name = name; self.fields = fields; isTuple = false }
        package init(tuple name: String, fields: [Field]) { self.name = name; self.fields = fields; isTuple = true }
    }

    /// An enum by its name and its cases, in the order written. `text` is the formal
    /// spelling. Only its encoding says whether that spelling is a string or a model value.
    public struct Enumeration: Hashable, Sendable, Codable {
        public enum Encoding: Hashable, Sendable, Codable { case string, modelValue, integer(Int) }

        public struct Case: Hashable, Sendable, Codable {
            public let name: String, text: String
            public let fields: [Record.Field]
            /// A model value and a string can have the same spelling and are never equal.
            public let tuplePayload: Bool
            public let encoding: Encoding
            public var isModelValue: Bool { encoding == .modelValue }
            /// The Swift raw value can differ from both the case name and its formal value.
            public let rawValue: String?
            public init(
                name: String, text: String, fields: [Record.Field] = [], isModelValue: Bool = false,
                rawValue: String? = nil, tuplePayload: Bool = false
            ) {
                self.tuplePayload = tuplePayload
                self.name = name
                self.text = text
                encoding = isModelValue ? .modelValue : .string
                self.rawValue = rawValue
                self.fields = fields
            }

            package init(name: String, integer: Int) {
                self.name = name
                text = String(integer)
                tuplePayload = false
                encoding = .integer(integer)
                rawValue = nil
                fields = []
            }
        }
        public let name: String, cases: [Case]

        package func emptyCaseIndex(named name: String) -> Int? {
            let identifier = Name.unescaped(name)
            return cases.firstIndex { $0.fields.isEmpty && Name.unescaped($0.name) == identifier }
        }

        /// An authored payload case uses a flat tagged record. Output and input
        /// messages keep their own one-key representation.
        public let tagField: String?
        public let tagged: Bool
        /// A Swift `OneOf` has cases but its formal value is the untagged payload.
        public let isUnion: Bool
        /// `NoneEncodedOptionalElement` reserves the formal string "none" for nil.
        package let usesStringNil: Bool
        /// Swift has more cases than `cases`: a String case whose raw spelling is canonically equal to an earlier
        /// case's, such as `"e\u{301}"` and `"é"`, is left out, because TLA+ sees one value. Swift equality tells the
        /// two apart, so a value of this type compares by its formal value.
        public let hasAliasedCases: Bool

        public var recursive: Bool {
            cases.contains { $0.fields.contains { $0.type == .recursiveEnum(name) } }
        }

        /// Resolve one level of payloads without building an infinite type tree.
        public func payload(_ index: Int) -> [Record.Field] {
            cases[index].fields.map { field in
                field.type == .recursiveEnum(name) ? .init(name: field.name, type: .enumeration(self)) : field
            }
        }

        public init(name: String, cases: [Case], effects: Bool = false, tagField: String = "tag", usesStringNil: Bool = false,
                    hasAliasedCases: Bool = false) {
            self.usesStringNil = usesStringNil
            self.hasAliasedCases = hasAliasedCases
            self.name = name
            self.cases = cases
            tagged = effects || cases.contains { !$0.fields.isEmpty }
            self.tagField = tagged && !effects ? tagField : nil
            isUnion = false
        }

        package init(unionOf first: ModelType, and second: ModelType) {
            name = "OneOf<\(first), \(second)>"
            cases = [
                .init(name: "first", text: "first", fields: [.init(name: "value0", type: first)]),
                .init(name: "second", text: "second", fields: [.init(name: "value0", type: second)])
            ]
            tagged = true
            tagField = nil
            isUnion = true
            usesStringNil = false
            hasAliasedCases = false
        }
    }

    /// Whether an optional appears directly inside an optional anywhere in the type.
    public var hasNestedOptional: Bool {
        switch self {
        case .bool, .int, .string, .key, .identifier, .range, .recursiveEnum: false
        case .enumeration(let declared): declared.cases.contains { $0.fields.contains { $0.type.hasNestedOptional } }
        case .set(let inner), .array(let inner): inner.hasNestedOptional
        case .record(let declared): declared.fields.contains { $0.type.hasNestedOptional }
        case .dictionary(let key, let value), .totalMap(let key, let value): key.hasNestedOptional || value.hasNestedOptional
        case .optional(.optional): true
        case .optional(let inner): inner.hasNestedOptional
        }
    }

    package var mapTypes: (key: ModelType, value: ModelType)? {
        switch self {
        case .dictionary(let key, let value), .totalMap(let key, let value): (key, value)
        default: nil
        }
    }

    package var usesStringNil: Bool {
        if case .optional(.enumeration(let family)) = self { family.usesStringNil } else { false }
    }

    public var isOptional: Bool { if case .optional = self { true } else { false } }

    /// An enum with aliased cases (`Enumeration.hasAliasedCases`): Swift equality is not formal equality.
    public var hasAliasedCases: Bool {
        if case .enumeration(let declared) = self { declared.hasAliasedCases } else { false }
    }

    /// Swift's `==` on a value of this type is its formal equality: no part of it is an enum with aliased cases, whose
    /// two Swift cases are one formal value.
    public var hasFormalSwiftEquality: Bool { parts.allSatisfy { !$0.hasAliasedCases } }

    /// Every member of a set and every key and value of a dictionary inside this type has formal Swift equality
    /// (`hasFormalSwiftEquality`): a Swift `Set` or `Dictionary` of it holds one entry for each formal value.
    public var collectsFormally: Bool {
        parts.allSatisfy { part in
            switch part {
            case .set(let member): member.hasFormalSwiftEquality
            case .dictionary(let key, let value), .totalMap(let key, let value):
                key.hasFormalSwiftEquality && value.hasFormalSwiftEquality
            default: true
            }
        }
    }

    /// This type and every type inside it, each once. A recursive enum is named, not entered.
    private var parts: [ModelType] {
        var found: [ModelType] = [], pending = [self]
        while let type = pending.popLast() {
            guard !found.contains(type) else { continue }
            found.append(type)
            switch type {
            case .set(let inner), .array(let inner), .optional(let inner): pending.append(inner)
            case .dictionary(let key, let value), .totalMap(let key, let value): pending += [key, value]
            case .enumeration(let declared): pending += declared.cases.flatMap { $0.fields.map(\.type) }
            case .record(let declared): pending += declared.fields.map(\.type)
            case .bool, .int, .string, .range, .recursiveEnum, .identifier, .key: break
            }
        }
        return found
    }

    /// An enum whose cases carry no payloads, such as `enum Light { case red, green }`: its values are its cases.
    public var isPlainEnumeration: Bool {
        guard case .enumeration(let declared) = self else { return false }
        return !declared.isUnion && declared.cases.allSatisfy(\.fields.isEmpty)
    }

    /// The element type of a collection, or `nil` for a type that has no elements.
    public var element: ModelType? {
        switch self {
        case .range: .int
        case .set(let element), .array(let element): element
        case .bool, .int, .string, .key, .identifier, .recursiveEnum, .optional, .enumeration, .record, .dictionary, .totalMap: nil
        }
    }
}

extension ModelType: CustomStringConvertible {
    public var description: String {
        switch self {
        case .bool: "bool"
        case .int: "int"
        case .string: "string"
        case .range(.closed): "ClosedRange<Int>"
        case .range(.halfOpen): "Range<Int>"
        case .set(let element): "set(\(element))"
        case .array(let element): "array(\(element))"
        case .optional(let wrapped): "optional(\(wrapped))"
        case .recursiveEnum(let name): "enum(\(name))"
        case .enumeration(let declared): "enum(\(declared.name))"
        case .record(let declared): "record(\(declared.name))"
        case .totalMap(let key, let value): "TotalMap(\(key), \(value))"
        case .dictionary(let key, let value): "dictionary(\(key), \(value))"
        case .key(let name): name
        case .identifier(let model): "MemberID<\(model)>"
        }
    }
}

extension ModelType {
    /// A formal projection preserves the value's TLA+ shape. When the receiving
    /// type has a smaller domain, Export checks membership in it at every state.
    package func canProject(to target: ModelType) -> Bool {
        if self == target { return true }
        if let source = mapTypes, let destination = target.mapTypes {
            return source.key.canProject(to: destination.key) && source.value.canProject(to: destination.value)
        }
        switch (self, target) {
        case (.optional(let from), .optional(let to)):
            return usesStringNil == target.usesStringNil && from.canProject(to: to)
        case (.set(let from), .set(let to)), (.array(let from), .array(let to)):
            return from.canProject(to: to)
        case (.record(let from), .record(let to)):
            guard from.isTuple == to.isTuple, from.fields.count == to.fields.count else { return false }
            return from.fields.allSatisfy { field in
                guard let destination = to.fields.first(where: { $0.name == field.name }) else { return false }
                return field.type.canProject(to: destination.type)
            }
        case (.string, .enumeration(let family)), (.enumeration(let family), .string):
            return !family.tagged && family.cases.allSatisfy { $0.encoding == .string }
        case (.int, .enumeration(let family)), (.enumeration(let family), .int):
            return family.cases.allSatisfy { if case .integer = $0.encoding { true } else { false } }
        case (.enumeration(let from), .enumeration(let to)):
            guard !from.tagged && !to.tagged else { return false }
            // Either domain may be narrower. A model value and a string with the
            // same spelling remain distinct. Export checks the actual value at each state.
            func subset(_ left: Enumeration, _ right: Enumeration) -> Bool {
                left.cases.allSatisfy { source in
                    right.cases.contains { $0.encoding == source.encoding && $0.text == source.text }
                }
            }
            return subset(from, to) || subset(to, from)
        default: return false
        }
    }
}
