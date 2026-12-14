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

    private func scalarDomain(renderFinite: ((CompiledValue) throws -> String)?) throws -> String? {
        switch self {
        case .integer: return "Int"
        case .boolean: return "BOOLEAN"
        case .string: return "STRING"
        case .finite(_, let values):
            let members = try values.map { try renderFinite?(CompiledValue(formal: $0)) ?? $0.description }
            return "{\(members.joined(separator: ", "))}"
        default: return nil
        }
    }

    package func checksSequenceElements(of source: CompiledValueType) -> Bool {
        guard case .sequence(let element) = self else { return false }
        switch source {
        case .named, .finite: return false // The finite-domain membership test is already compact.
        case .array(let item): return item.canHaveOuterShape(element)
        default: return source.canHaveOuterShape(self)
        }
    }

    package func predicate(
        for value: String,
        sourceType: CompiledValueType? = nil,
        recordInput: CompiledValueType? = nil,
        depth: Int = 0,
        namedMembers: ((String) -> [CompiledValue]?)? = nil,
        renderFinite: ((CompiledValue) throws -> String)? = nil
    ) throws -> String {
        if case .named(let name)? = sourceType {
            guard let members = namedMembers?(name) else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                    path: "checkedView", expected: "a resolved finite domain for \(name)",
                    actual: "the named source domain is unavailable",
                    nextSafeAction: "Declare the domain before rendering the checked view.")
            }
            return try predicate(for: value, sourceType: .finite(members), depth: depth,
                namedMembers: namedMembers, renderFinite: renderFinite)
        }
        if case .finite(let members)? = sourceType {
            let matching = members.filter(accepts).sorted()
            guard !matching.isEmpty else { return "FALSE" }
            guard let renderFinite else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                    path: "checkedView", expected: "renderable finite-domain members",
                    actual: "the finite-domain member renderer is unavailable",
                    nextSafeAction: "Render the checked view through the compiled TLA+ renderer.")
            }
            return "(\(value) \\in {\(try matching.map(renderFinite).joined(separator: ", "))})"
        }
        if let sourceType, !sourceType.canHaveOuterShape(self) { return "FALSE" }
        var bound = "_shapeMember\(depth)"
        while value.contains(bound) || String(describing: self).contains(bound) { bound += "_" }
        func nested(_ shape: Self, _ value: String, sourceType: CompiledValueType? = nil,
                    recordInput: CompiledValueType? = nil) throws -> String {
            try shape.predicate(for: value, sourceType: sourceType, recordInput: recordInput, depth: depth + 1,
                namedMembers: namedMembers, renderFinite: renderFinite)
        }
        switch self {
        case .set(let item):
            let elementType: CompiledValueType?
            if case .set(let element)? = sourceType { elementType = element }
            else { elementType = nil }
            return "(\\A \(bound) \\in \(value) : \(try nested(item, bound, sourceType: elementType)))"
        case .sequence(let item):
            let elementType: CompiledValueType?
            if case .array(let element)? = sourceType { elementType = element }
            else { elementType = nil }
            if elementType == nil {
                // Seq membership can reject a model-value sentinel before any use of DOMAIN or Len.
                let shapes = item.possibleShapes
                let domains = try shapes.compactMap { try $0.scalarDomain(renderFinite: renderFinite) }
                if domains.count == shapes.count {
                    return "(\(value) \\in Seq(\(domains.joined(separator: " \\cup "))))"
                }
            }
            return "(DOMAIN \(value) = 1..Len(\(value)) /\\ (\\A \(bound) \\in DOMAIN \(value) : \(try nested(item, "\(value)[\(bound)]", sourceType: elementType))))"
        case .tuple(let items):
            let sourceItems: [CompiledValueType]?
            switch sourceType {
            case .tuple(let elements)?: sourceItems = elements
            case .array(let element)?: sourceItems = Array(repeating: element, count: items.count)
            default: sourceItems = nil
            }
            if let sourceItems, sourceItems.count != items.count { return "FALSE" }
            let checks = try items.enumerated().map {
                try nested($0.element, "\(value)[\($0.offset + 1)]", sourceType: sourceItems?[$0.offset])
            }
            return "(DOMAIN \(value) = 1..\(items.count)" + checks.map { " /\\ (\($0))" }.joined() + ")"
        case .function(let key, let item):
            let keyType: CompiledValueType?
            let valueType: CompiledValueType?
            if case .dictionary(let sourceKey, let sourceValue)? = sourceType {
                keyType = sourceKey
                valueType = sourceValue
            } else {
                keyType = nil
                valueType = nil
            }
            return "(\\A \(bound) \\in DOMAIN \(value) : (\(try nested(key, bound, sourceType: keyType))) /\\ (\(try nested(item, "\(value)[\(bound)]", sourceType: valueType))))"
        case .record(let fields):
            let sourceFields = sourceType?.recordFields
            if let sourceFields, Set(sourceFields.map(\.name)) != Set(fields.map(\.name)) { return "FALSE" }
            let keys = fields.map { TLAValue.string($0.name).description }.joined(separator: ", ")
            let matched = recordInput?.fieldsAfterDomainCheck(fields.map(\.name), namedMembers: namedMembers)
            if fields.count > 1, let matched,
               let domains = try totalRecordDomains(fields, sourceFields: matched,
                   namedMembers: namedMembers, renderFinite: renderFinite) {
                return "(DOMAIN \(value) = {\(keys)} /\\ \(value) \\in [\(domains)])"
            }
            let checks = try fields.map { field in
                try nested(field.shape, "\(value)[\(TLAValue.string(field.name).description)]",
                    sourceType: sourceFields?.first { $0.name == field.name }?.type,
                    recordInput: matched?.first { FormalStringIdentity.equal($0.name, field.name) }?.type)
            }
            return "(DOMAIN \(value) = {\(keys)}" + checks.map { " /\\ (\($0))" }.joined() + ")"
        case .union:
            let ordered = possibleShapes.filter(\.isScalar) + possibleShapes.filter { !$0.isScalar }
            let predicates = try ordered.map {
                try $0.predicate(for: value, sourceType: sourceType, recordInput: recordInput, depth: depth + 1,
                    namedMembers: namedMembers, renderFinite: renderFinite)
            }
            return "(" + predicates.map { "(\($0))" }.joined(separator: " \\/ ") + ")"
        case .integer, .boolean, .string, .finite, .unsupported:
            guard let domain = try scalarDomain(renderFinite: renderFinite) else { return "FALSE" }
            return "\(value) \\in \(domain)"
        }
    }

    // TLC can test record-set fields in a different order. Each membership must be total.
    private func totalRecordDomains(_ fields: [Field], sourceFields: [CompiledFieldType],
                                    namedMembers: ((String) -> [CompiledValue]?)?,
                                    renderFinite: ((CompiledValue) throws -> String)?) throws -> String? {
        var domains: [String] = []
        for field in fields {
            guard let type = sourceFields.first(where: { FormalStringIdentity.equal($0.name, field.name) })?.type
            else { return nil }
            let domain: String
            switch (field.shape, type) {
            case (.integer, .int): domain = "Int"
            case (.boolean, .bool): domain = "BOOLEAN"
            case (.string, .string): domain = "STRING"
            case (.finite(_, let allowed), .int):
                guard allowed.allSatisfy({ if case .int = $0 { return true }; return false }) else { return nil }
                domain = "{\(allowed.map(\.description).joined(separator: ", "))}"
            case (.finite(_, let allowed), _):
                let source: [CompiledValue]
                switch type {
                case .named(let name):
                    guard let members = namedMembers?(name) else { return nil }
                    source = members
                case .finite(let members): source = members
                default: return nil
                }
                // Model values with type prefixes can raise when TLC compares unlike types.
                guard !source.isEmpty, (source + allowed.map(CompiledValue.init(formal:))).allSatisfy({ value in
                    if case .constant(let name) = value { return !name.contains("_") }
                    return false
                }), let renderFinite else { return nil }
                let matching = source.filter(field.shape.accepts).sorted()
                guard !matching.isEmpty else { return nil }
                domain = "{\(try matching.map(renderFinite).joined(separator: ", "))}"
            default: return nil
            }
            domains.append("\(field.name): \(domain)")
        }
        return domains.joined(separator: ", ")
    }
}

private extension CompiledValueType {
    // Only the arm with these exact keys can get past the preceding DOMAIN guard.
    func fieldsAfterDomainCheck(_ keys: [String], namedMembers: ((String) -> [CompiledValue]?)?) -> [CompiledFieldType]? {
        var candidates = [self]
        var matched: [CompiledFieldType]?
        while let candidate = candidates.popLast() {
            if let alternatives = candidate.unionAlternatives {
                candidates.append(contentsOf: alternatives)
            } else if let fields = candidate.recordFields {
                guard fields.allSatisfy({ isTLARecordFieldName($0.name) && !$0.name.hasPrefix(FormalStringEncoding.prefix) })
                else { return nil }
                guard fields.count == keys.count,
                      keys.allSatisfy({ key in fields.contains { FormalStringIdentity.equal($0.name, key) } })
                else { continue }
                guard matched == nil else { return nil }
                matched = fields
            } else {
                let members: [CompiledValue]
                switch candidate {
                case .int, .bool, .string, .modelValue, .controlLocation: continue
                case .finite(let values): members = values
                case .named(let name):
                    guard let values = namedMembers?(name) else { return nil }
                    members = values
                default: return nil
                }
                guard members.allSatisfy({ value in
                    switch value {
                    case .integer, .boolean, .string, .constant, .controlLocation: true
                    default: false
                    }
                }) else { return nil }
            }
        }
        return matched
    }

    func canHaveOuterShape(_ shape: FormalValueShape) -> Bool {
        if let alternatives = unionAlternatives {
            return alternatives.contains { $0.canHaveOuterShape(shape) }
        }
        if case .union(let first, let second) = shape {
            return canHaveOuterShape(first) || canHaveOuterShape(second)
        }
        switch shape {
        case .integer: if case .int = self { return true }
        case .boolean: if case .bool = self { return true }
        case .string: if case .string = self { return true }
        case .set: if case .set = self { return true }
        case .sequence, .tuple: if case .array = self { return true }; if case .tuple = self { return true }
        case .function: if case .dictionary = self { return true }
        case .record: if recordFields != nil { return true }
        case .finite, .unsupported, .union: return true
        }
        // Named and finite domains need their resolved members to establish disjointness.
        switch self {
        case .unknown, .named, .finite: return true
        default: return false
        }
    }
}
