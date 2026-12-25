/// Structure required by an explicitly asserted formal value view.
public indirect enum FormalValueShape: Hashable, Sendable {
    case integer, boolean, string
    case finite(typeName: String, values: [TLAValue])
    case set(FormalValueShape)
    case sequence(FormalValueShape)
    case tuple([FormalValueShape])
    case function(key: FormalValueShape, value: FormalValueShape)
    case record([Field])
    case union(FormalValueShape, FormalValueShape)
    case unsupported(String)

    public struct Field: Hashable, Sendable {
        public let name: String
        public let shape: FormalValueShape
        public init(name: String, shape: FormalValueShape) {
            self.name = name
            self.shape = shape
        }
    }

    package var isSupported: Bool {
        switch self {
        case .unsupported: return false
        case .finite(_, let values): return !values.isEmpty && Set(values).count == values.count
        case .set(let item), .sequence(let item): return item.isSupported
        case .tuple(let items): return items.allSatisfy(\.isSupported)
        case .function(let key, let value): return key.isSupported && value.isSupported
        case .union:
            let hasSupportedShapes = possibleShapes.allSatisfy(\.isSupported)
            let collectionShapes = Set(possibleShapes.filter { !$0.isScalar })
            if collectionShapes.count <= 1 { return hasSupportedShapes }
            // Record variants share DOMAIN and can be distinguished before reading a field.
            let keySets = collectionShapes.compactMap { shape -> Set<String>? in
                guard case .record(let fields) = shape else { return nil }
                return Set(fields.map(\.name))
            }
            return hasSupportedShapes && keySets.count == possibleShapes.count
                && Set(keySets).count == keySets.count
        case .record(let fields):
            let hasUniqueNames = Set(fields.map(\.name)).count == fields.count
            let hasSupportedFields = fields.allSatisfy { $0.shape.isSupported }
            return hasUniqueNames && hasSupportedFields
        default: return true
        }
    }

    private var possibleShapes: [Self] {
        if case .union(let first, let second) = self {
            return first.possibleShapes + second.possibleShapes
        }
        return [self]
    }

    private var isScalar: Bool {
        switch self {
        case .integer, .boolean, .string, .finite: true
        default: false
        }
    }

    package func accepts(_ value: CompiledValue) -> Bool {
        switch (self, value) {
        case (.integer, .integer), (.boolean, .boolean), (.string, .string): return true
        case (.finite(_, let members), _): return members.contains { CompiledValue(formal: $0) == value }
        case (.set(let item), .set(let members)): return members.allSatisfy(item.accepts)
        case (.sequence(let item), .tuple(let members)): return members.allSatisfy(item.accepts)
        case (.tuple(let shapes), .tuple(let members)):
            guard members.count == shapes.count else { return false }
            return zip(shapes, members).allSatisfy { $0.accepts($1) }
        case (.function(let key, let item), .function(let values)):
            return values.allSatisfy { key.accepts($0.key) && item.accepts($0.value) }
        case (.record(let fields), .record(let record)):
            guard record.fields.count == fields.count else { return false }
            return fields.allSatisfy { field in
                record.value(for: .string(field.name)).map(field.shape.accepts) ?? false
            }
        case (.union(let first, let second), _): return first.accepts(value) || second.accepts(value)
        default: return false
        }
    }
}
