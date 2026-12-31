package struct CompiledFieldType: Hashable, Sendable {
    package let name: String
    package let type: CompiledValueType
    package init(name: String, type: CompiledValueType) {
        self.name = name
        self.type = type
    }

}

/// Compiler value types carried through checking and backend generation.
package indirect enum CompiledValueType: Hashable, Sendable {
    case unknown
    case int, bool, string, modelValue, controlLocation
    case named(String)
    /// A type parameter of the model, such as `Key` in `enum Closure<Key: Hashable & Sendable>`. A value of
    /// this type supports equality only. In TLA+ it is a member of a `CONSTANT` set of model values.
    case parameter(String)
    case finite([CompiledValue])
    case union([CompiledValueType])
    case oneOf(CompiledValueType, CompiledValueType)
    case set(CompiledValueType)
    case array(CompiledValueType)
    case dictionary(CompiledValueType, CompiledValueType)
    case record([CompiledFieldType])
    case nominalRecord(String, [CompiledFieldType])
    case tuple([CompiledValueType])

    package var unionAlternatives: [CompiledValueType]? {
        switch self {
        case .union(let alternatives): alternatives
        case .oneOf(let first, let second): [first, second]
        default: nil
        }
    }

    package var recordFields: [CompiledFieldType]? {
        switch self {
        case .record(let fields), .nominalRecord(_, let fields): fields
        default: nil
        }
    }

    package var hasRecordDomain: Bool {
        if let alternatives = unionAlternatives {
            return !alternatives.isEmpty && alternatives.allSatisfy(\.hasRecordDomain)
        }
        return recordFields != nil
    }

    package func updatingRecordFields(_ fields: [CompiledFieldType]) throws -> Self {
        switch self {
        case .record: return .record(fields)
        case .nominalRecord(let name, _): return .nominalRecord(name, fields)
        default: throw Self.diagnostic("record", "expected a record, found \(swiftType)")
        }
    }

    package var components: [CompiledValueType] {
        switch self {
        case .set(let value), .array(let value): [value]
        case .dictionary(let key, let value): [key, value]
        case .oneOf(let first, let second): [first, second]
        case .record(let fields), .nominalRecord(_, let fields): fields.map(\.type)
        case .tuple(let layout): layout
        case .union(let values): values
        default: []
        }
    }

    /// The first type parameter this type holds, itself or in a component.
    package var typeParameter: String? {
        if case .parameter(let name) = self { return name }
        return components.lazy.compactMap(\.typeParameter).first
    }

    package var componentsRecursivelyContainString: Bool {
        self == .string || components.contains { $0.componentsRecursivelyContainString }
    }

    private func embeds(_ other: CompiledValueType) -> Bool {
        if self == other { return true }
        guard other != .unknown else { return false }
        if components.contains(where: { $0.embeds(other) }) { return true }
        switch (self, other) {
        case (.array(let a), .array(let b)), (.set(let a), .set(let b)): return a.embeds(b)
        case (.dictionary(let a, let b), .dictionary(let c, let d)): return a.embeds(c) && b.embeds(d)
        case (.oneOf(let a, let b), .oneOf(let c, let d)): return a.embeds(c) && b.embeds(d)
        case (.tuple(let a), .tuple(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.embeds($1) }
        case (.union(let a), .union(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.embeds($1) }
        case (.record(let a), .record(let b)) where a.map(\.name) == b.map(\.name):
            return zip(a, b).allSatisfy { $0.type.embeds($1.type) }
        case (.nominalRecord(let aName, let a), .nominalRecord(let bName, let b))
            where aName == bName && a.map(\.name) == b.map(\.name):
            return zip(a, b).allSatisfy { $0.type.embeds($1.type) }
        default: return false
        }
    }

    package func strictlyContains(_ other: CompiledValueType) -> Bool { self != other && embeds(other) }

    package var swiftType: String {
        switch self {
        case .unknown: "<unresolved>"
        case .int: "Int"
        case .bool: "Bool"
        case .string: "String"
        case .modelValue: "_ModelValue"
        case .controlLocation: "_ControlLocation"
        case .named(let name), .parameter(let name): name
        case .nominalRecord(let name, _): name
        case .finite: "FiniteValue"
        case .union: "UnionValue"
        case .oneOf(_, let wrapped) where optionalScalar != nil: wrapped.swiftType + "?"
        case .oneOf(let first, let second): "OneOf<\(first.swiftType), \(second.swiftType)>"
        case .set(let element): "Set<\(element.swiftType)>"
        case .array(let element): "[\(element.swiftType)]"
        case .dictionary(let key, let value): "[\(key.swiftType): \(value.swiftType)]"
        case .record(let fields): "(" + fields.map { "\($0.name): \($0.type.swiftType)" }.joined(separator: ", ") + ")"
        case .tuple(let elements): "(" + elements.map(\.swiftType).joined(separator: ", ") + ")"
        }
    }

    package var resolved: Bool {
        switch self {
        case .unknown: false
        case .set(let element), .array(let element): element.resolved
        case .dictionary(let key, let value): key.resolved && value.resolved
        case .oneOf(let first, let second): first.resolved && second.resolved
        case .record(let fields), .nominalRecord(_, let fields): fields.allSatisfy { $0.type.resolved }
        case .tuple(let elements): elements.allSatisfy(\.resolved)
        case .union(let elements): elements.allSatisfy(\.resolved)
        default: true
        }
    }

    package func missingTypePaths(from path: String = "value") -> [String] {
        switch self {
        case .unknown: return [path]
        case .set(let element), .array(let element):
            return element.missingTypePaths(from: path + ".element")
        case .dictionary(let key, let value):
            return key.missingTypePaths(from: path + ".key")
                + value.missingTypePaths(from: path + ".value")
        case .oneOf(let first, let second):
            return first.missingTypePaths(from: path + ".first")
                + second.missingTypePaths(from: path + ".second")
        case .record(let fields), .nominalRecord(_, let fields):
            return fields.flatMap { $0.type.missingTypePaths(from: path + "." + $0.name) }
        case .tuple(let layout):
            return layout.enumerated().flatMap { $0.element.missingTypePaths(from: path + "[\($0.offset + 1)]") }
        case .union(let elements):
            return elements.enumerated().flatMap {
                $0.element.missingTypePaths(from: path + "[\($0.offset + 1)]")
            }
        default: return []
        }
    }
}

extension CompiledValueType {
    /// The type parameter that stands for `MemberID<model>`: `MemberID_Device`, `MemberID_Hub__Device` for `Hub.Device`.
    package static func memberIDParameter(model: String) -> String {
        "MemberID_" + model.filter { !$0.isWhitespace }.split(separator: ".").joined(separator: "__")
    }

    /// The model `parameter` names the ids of, when it stands for a `MemberID`.
    package static func memberIDModel(parameter: String) -> String? {
        guard parameter.hasPrefix("MemberID_") else { return nil }
        return parameter.dropFirst("MemberID_".count).split(separator: "__").joined(separator: ".")
    }

    package static func diagnostic(_ path: String, _ actual: String) -> CompilationDiagnostic {
        .init(code: .unsupportedGeneratedValueShape, stage: .lowering,
              path: "nativeMachine.\(path)", expected: "a statically resolved native Swift value shape",
              actual: actual, nextSafeAction: "Use a concrete typed value and an operation supported by native machine generation.")
    }

    package static func unresolvedDiagnostic(_ type: CompiledValueType, at path: String) -> CompilationDiagnostic {
        .init(code: .unresolvedGeneratedValueShape, stage: .lowering,
              path: "nativeMachine.\(path)", expected: "concrete Swift types for every value",
              actual: "type inference could not determine \(type.missingTypePaths().joined(separator: ", "))",
              nextSafeAction: "Supply a typed value or an expression with a concrete expected type. If one is already present, report a compiler inference bug.")
    }

    package static func merge(_ lhs: CompiledValueType, _ rhs: CompiledValueType) throws -> CompiledValueType {
        if lhs == rhs || rhs == .unknown { return lhs }
        if lhs == .unknown { return rhs }
        switch (lhs, rhs) {
        case (.set(let a), .set(let b)): return .set(try merge(a, b))
        case (.array(let a), .array(let b)): return .array(try merge(a, b))
        case (.dictionary(let ak, let av), .dictionary(let bk, let bv)):
            return .dictionary(try merge(ak, bk), try merge(av, bv))
        case (.oneOf(let af, let as_), .oneOf(let bf, let bs)):
            return .oneOf(try merge(af, bf), try merge(as_, bs))
        case (.tuple(let a), .tuple(let b)) where a.count == b.count:
            return .tuple(try zip(a, b).map { try merge($0, $1) })
        case (.record(let a), .record(let b)) where a.map(\.name) == b.map(\.name):
            return .record(try zip(a, b).map { .init(name: $0.name, type: try merge($0.type, $1.type)) })
        case (.nominalRecord(let aName, let a), .nominalRecord(let bName, let b))
            where aName == bName && a.map(\.name) == b.map(\.name):
            return .nominalRecord(aName, try zip(a, b).map { .init(name: $0.name, type: try merge($0.type, $1.type)) })
        case (.parameter(let name), let other), (let other, .parameter(let name)):
            throw typeParameterDiagnostic(name, usedAs: other)
        default: throw CompiledValueType.diagnostic("type", "incompatible shapes \(lhs.swiftType) and \(rhs.swiftType)")
        }
    }

    /// A key of type `name` met where a value of `other` is required: an ordering, arithmetic, or any
    /// operation on what the keys are.
    package static func typeParameterDiagnostic(_ name: String, usedAs other: CompiledValueType) -> CompilationDiagnostic {
        .init(code: .unsupportedTypeParameterOperation, stage: .validation,
              path: "nativeMachine.types.\(name)", expected: "equality, set membership, dictionary keys and sequence elements",
              actual: "the type parameter \(name) supports equality only, so a \(name) cannot be used as \(other.swiftType): "
                + "a key has no order and no arithmetic",
              nextSafeAction: "Compare keys with == and !=, keep them in sets, dictionaries and sequences, "
                + "and keep any number or order the model needs in a separate field.")
    }

    /// An operation whose result depends on the iteration order of a set of `element`, which holds a key.
    /// Swift's hash order changes between runs and TLC's order is another, so the output would too.
    package static func orderDependentDiagnostic(_ operation: String, over element: CompiledValueType) -> CompilationDiagnostic {
        let name = element.typeParameter ?? element.swiftType
        return .init(code: .orderDependentTypeParameterUse, stage: .validation,
              path: "nativeMachine.types.\(name)", expected: "a result that does not depend on the order of a set of keys",
              actual: "\(operation) over a set of \(element.swiftType) depends on the order of its members, "
                + "and the type parameter \(name) has no order",
              nextSafeAction: "Keep keys whose order matters in a sequence, or select a key by a property that only one key has.")
    }

    package static func preservingUnion(_ first: Self, _ second: Self,
                                        namedDomains: [String: Set<CompiledValue>]) throws -> Self {
        _ = try normalizedUnion([first, second], namedDomains: namedDomains)
        let a = try normalizedUnion([first], namedDomains: namedDomains)
        let b = try normalizedUnion([second], namedDomains: namedDomains)
        func overlaps(_ lhs: Self, _ rhs: Self) -> Bool {
            if lhs == rhs { return true }
            if let alternatives = lhs.unionAlternatives { return alternatives.contains { overlaps($0, rhs) } }
            if let alternatives = rhs.unionAlternatives { return alternatives.contains { overlaps(lhs, $0) } }
            if case .finite(let left) = lhs, case .finite(let right) = rhs {
                return !Set(left).isDisjoint(with: right)
            }
            if case .finite(let members) = lhs {
                return members.contains { member in
                    switch (member, rhs) {
                    case (.integer, .int), (.boolean, .bool), (.string, .string), (.constant, .modelValue): true
                    default: false
                    }
                }
            }
            if case .finite = rhs { return overlaps(rhs, lhs) }
            if let overlap = recordsOverlap(lhs, rhs, namedDomains: namedDomains) { return overlap }
            return false
        }
        guard !overlaps(a, b) else {
            throw diagnostic("OneOf", "declared alternatives overlap; an untagged formal value cannot preserve its Swift alternative")
        }
        return .oneOf(first, second)
    }

    private static func recordsOverlap(_ lhs: Self, _ rhs: Self,
                                       namedDomains: [String: Set<CompiledValue>]) -> Bool? {
        guard let left = lhs.recordFields, let right = rhs.recordFields else { return nil }
        guard Set(left.map(\.name)) == Set(right.map(\.name)) else { return false }
        return left.allSatisfy { field in
            let other = right.first { $0.name == field.name }!.type
            return (try? preservingUnion(field.type, other, namedDomains: namedDomains)) == nil
        }
    }

    package static func normalizedUnion(_ branches: [CompiledValueType], namedDomains: [String: Set<CompiledValue>]) throws -> CompiledValueType {
        var scalarValues = Set<CompiledValue>()
        var composite: [CompiledValueType] = []
        func append(_ branch: CompiledValueType) throws {
            switch branch {
            case .union(let nested): for item in nested { try append(item) }
            case .oneOf(let first, let second): try append(first); try append(second)
            case .finite(let values): scalarValues.formUnion(values)
            case .named(let name):
                guard let values = namedDomains[name] else { throw CompiledValueType.diagnostic("union", "union branch has no finite declared domain") }
                scalarValues.formUnion(values)
            default:
                if !composite.contains(branch) { composite.append(branch) }
            }
        }
        for branch in branches { try append(branch) }
        func kind(_ type: CompiledValueType) -> Int? {
            switch type {
            case .int: 0
            case .bool: 1
            case .string: 2
            case .modelValue: 8
            case .set: 4
            case .array, .tuple: 5
            case .record, .nominalRecord: 6
            case .dictionary: 7
            default: nil
            }
        }
        for (index, branch) in composite.enumerated() {
            guard let rank = kind(branch), branch.resolved else { throw CompiledValueType.diagnostic("union", "union alternatives require finite scalars or resolved collection shapes") }
            if composite.prefix(index).contains(where: { other in
                guard kind(other) == rank else { return false }
                if let overlap = recordsOverlap(branch, other, namedDomains: namedDomains) { return overlap }
                return true
            }) {
                throw CompiledValueType.diagnostic("union", "overlapping composite union alternatives are ambiguous")
            }
            if scalarValues.contains(where: { value in
                switch (value, branch) {
                case (.set, .set), (.tuple, .array), (.tuple, .tuple), (.record, .record), (.record, .nominalRecord), (.function, .dictionary): true
                default: false
                }
            }) { throw CompiledValueType.diagnostic("union", "finite and composite union alternatives overlap") }
        }
        scalarValues = scalarValues.filter { member in
            !composite.contains { type in
                let primitive = member.orderingKind < 4 || member.orderingKind == 8
                return primitive && kind(type) == member.orderingKind
            }
        }
        if composite.isEmpty { return .finite(scalarValues.sorted()) }
        var alternatives = composite.sorted { (kind($0)!, $0.swiftType) < (kind($1)!, $1.swiftType) }
        if !scalarValues.isEmpty { alternatives.insert(.finite(scalarValues.sorted()), at: 0) }
        return alternatives.count == 1 ? alternatives[0] : .union(alternatives)
    }

}

extension CompiledValueType {
    // Scalar optionals use Swift's native two cases. Only the absent arm has a
    // fixed atom. The wrapped domain remains Int or Bool, never a sampled set.
    package static let missingScalar = CompiledValue.constant("None")

    package var optionalScalar: Self? {
        guard case .oneOf(.finite(let missing), let element) = self,
              missing == [Self.missingScalar], element == .int || element == .bool else { return nil }
        return element
    }
}
