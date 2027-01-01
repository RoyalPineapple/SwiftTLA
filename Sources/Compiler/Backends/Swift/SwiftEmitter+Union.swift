import SwiftTLA

extension SwiftEmitter {
    func unionCase(_ type: CompiledValueType, index: Int) -> String {
        if type.optionalScalar != nil { return index == 0 ? "none" : "some" }
        if case .oneOf = type { return index == 0 ? "first" : "second" }
        return "alternative\(index + 1)"
    }

    private func arm(_ type: CompiledValueType, _ index: Int, _ binding: String = "payload") throws -> String {
        if type.optionalScalar != nil, index == 0 {
            let absent = try literal(CompiledValueType.missingScalar, as: .finite([CompiledValueType.missingScalar]))
            return "case .none: let \(binding) = \(absent);"
        }
        return "case .\(unionCase(type, index: index))(let \(binding)):"
    }

    func unionValue(_ payload: String, type: CompiledValueType, index: Int) throws -> String {
        let name = try swiftType(type)
        if type.optionalScalar != nil, index == 0 { return "\(name).none" }
        let value = "\(name).\(unionCase(type, index: index))(\(payload))"
        if case .oneOf = type { return "(\(value) as \(name))" }
        return value
    }

    func checkedView(_ value: String, from source: CompiledValueType, to target: CompiledValueType) throws -> String {
        if program.canProject(source: source, to: target) { return try projected(value, from: source, to: target) }
        if source.unionAlternatives != nil { return try unionProjection(value, from: source, to: target, checked: true) }
        if let alternatives = target.unionAlternatives,
           case .alternative(let index)? = try program.unionInjection(from: source, to: target) {
            let payload = try checkedView(value, from: source, to: alternatives[index])
            return try unionValue(payload, type: target, index: index)
        }
        if case .finite(let members) = source {
            let cases = try members.indices.map { index in
                let payload = try viewed(members[index], as: target)
                let result = payload.map { "return " + $0 } ?? "throw NativeMachineEvaluationError.noMatchingCase"
                return "case .\(finiteCaseName(members, index: index)): \(result)"
            }.joined(separator: "\n")
            return try projectionSwitch(value, from: source, to: target, cases: cases, checked: true)
        }
        if case .named(let name) = source,
           let members = program.enums.cases[name] {
            let cases = try members.map { item in
                let payload = try viewed(item.value, as: target)
                return "case .\(enumMember(item.name, of: name)): " + (payload.map { "return " + $0 } ?? "throw NativeMachineEvaluationError.noMatchingCase")
            }.joined(separator: "\n")
            return try projectionSwitch(value, from: source, to: target, cases: cases, checked: true)
        }
        if [.int, .bool, .string, .modelValue].contains(source) {
            let mapped = try program.enums.finiteMembers(of: target).compactMap { member -> (value: CompiledValue, clause: String)? in
                guard let pattern = try? literal(member, as: source),
                      let payload = try viewed(member, as: target) else { return nil }
                return (member, "case \(pattern): return \(payload)")
            }
            let cases = mapped.map(\.clause).joined(separator: "\n")
            let members = Set(mapped.map(\.value))
            let exhaustive = switch source {
            case .bool: members == Set([.boolean(false), .boolean(true)])
            case .modelValue: members == Set(typeDeclarations.modelValueCases.keys.map(CompiledValue.constant))
            default: false
            }
            let fallback = exhaustive ? "" : "\ndefault: throw NativeMachineEvaluationError.noMatchingCase"
            if !mapped.isEmpty {
                return try projectionSwitch(value, from: source, to: target, cases: cases + fallback, checked: true)
            }
            return "(try { (value: \(try swiftType(source))) throws -> \(try swiftType(target)) in\nswitch value { \(cases)\(fallback) } }(\(value)))"
        }
        if let inputs = source.recordFields, let outputs = target.recordFields,
           let sourceIndices = program.checkedProjectionRoutes.recordFields[.init(source: source, target: target)] {
            let fields = try outputs.enumerated().map { index, output -> String in
                let sourceIndex = sourceIndices[index]
                let projected = try checkedView(fieldRead("value", type: source, index: sourceIndex),
                    from: inputs[sourceIndex].type, to: output.type)
                return fieldArgument(projected, type: target, index: index)
            }.joined(separator: ", ")
            return "(try { (value: \(try swiftType(source))) throws -> \(try swiftType(target)) in \(try swiftType(target))(\(fields)) }(\(value)))"
        }
        switch (source, target) {
        case (.set(let input), .set(let output)):
            return "\(try swiftType(target))(try (\(value)).map { element in \(try checkedView("element", from: input, to: output)) })"
        case (.array(let input), .array(let output)):
            return "(try (\(value)).map { element in \(try checkedView("element", from: input, to: output)) })"
        case (.dictionary(let sourceKey, let sourceValue), .dictionary(let targetKey, let targetValue)):
            let key = try checkedView("entry.key", from: sourceKey, to: targetKey)
            let item = try checkedView("entry.value", from: sourceValue, to: targetValue)
            return "\(try dictionaryConstructor(target))(\(uniqueKeysLabel(target)): try (\(value)).map { entry in (\(key), \(item)) })"
        case (.tuple(let inputs), .array(let element)):
            let elements = try inputs.indices.map { index in
                try checkedView(fieldRead("value", type: source, index: index), from: inputs[index], to: element)
            }.joined(separator: ", ")
            return "(try { (value: \(try swiftType(source))) throws -> \(try swiftType(target)) in [\(elements)] }(\(value)))"
        case (.tuple(let inputs), .tuple(let outputs)) where inputs.count == outputs.count:
            return try checkedFields(value, from: source, to: target, inputs: inputs, outputs: outputs)
        default:
            return "(try { (_: \(try swiftType(source))) throws -> \(try swiftType(target)) in throw NativeMachineEvaluationError.noMatchingCase }(\(value)))"
        }
    }

    /// A declared value as `target`. The value enters a union by the route its own conversion resolved.
    func injected(_ member: CompiledValue, into target: CompiledValueType) throws -> String {
        guard target.unionAlternatives != nil else { return try literal(member, as: target) }
        guard let value = try viewed(member, as: target) else { throw unsupported("union injection") }
        return value
    }

    /// The same value in a checked view, or nil when the view does not hold it.
    func viewed(_ member: CompiledValue, as target: CompiledValueType) throws -> String? {
        guard let alternatives = target.unionAlternatives else { return try? literal(member, as: target) }
        guard case .alternative(let index)? = try program.unionInjection(from: .finite([member]), to: target),
              let payload = try viewed(member, as: alternatives[index]) else { return nil }
        return try unionValue(payload, type: target, index: index)
    }

    func checkedFields(_ value: String, from source: CompiledValueType, to target: CompiledValueType, inputs: [CompiledValueType], outputs: [CompiledValueType]) throws -> String {
        let fields = try inputs.indices.map { index in
            fieldArgument(try checkedView(fieldRead("value", type: source, index: index), from: inputs[index], to: outputs[index]), type: target, index: index)
        }.joined(separator: ", ")
        return "(try { (value: \(try swiftType(source))) throws -> \(try swiftType(target)) in \(try swiftType(target))(\(fields)) }(\(value)))"
    }

    func unionProjection(_ value: String, from source: CompiledValueType, to target: CompiledValueType, checked: Bool) throws -> String {
        guard let alternatives = source.unionAlternatives else { throw unsupported("union projection source") }
        let cases = try alternatives.enumerated().map { index, alternative in
            let payload = checked
                ? try checkedView("payload", from: alternative, to: target)
                : try projected("payload", from: alternative, to: target)
            return "\(try arm(source, index)) return \(payload)"
        }.joined(separator: "\n")
        return try projectionSwitch(value, from: source, to: target, cases: cases, checked: checked)
    }

    func recordDomainCases(
        _ type: CompiledValueType, pattern: (String) -> String,
        result: ([CompiledFieldType]) throws -> String
    ) throws -> [String] {
        if let fields = type.recordFields {
            return ["case \(pattern("_")): return \(try result(fields))"]
        }
        guard let alternatives = type.unionAlternatives else { throw unsupported("DOMAIN") }
        return try alternatives.enumerated().flatMap { index, alternative in
            try recordDomainCases(alternative, pattern: {
                pattern(".\(self.unionCase(type, index: index))(\($0))")
            }, result: result)
        }
    }

    func unionOrdering(_ type: CompiledValueType) throws -> String {
        if let element = type.optionalScalar {
            // Model atoms follow scalar values in the formal order.
            return """
                switch (lhs, rhs) {
                case (.some(let left), .some(let right)): return (\(try ordering(element)))(left, right)
                case (.some, .none): return true
                default: return false
                }
                """
        }
        guard let alternatives = type.unionAlternatives else { throw unsupported("union ordering source") }
        let cases = try alternatives.enumerated().flatMap { leftIndex, left in
            try alternatives.enumerated().map { rightIndex, right in
                "case (.\(unionCase(type, index: leftIndex))(let left), .\(unionCase(type, index: rightIndex))(let right)): return (\(try crossOrdering(left, right)))(left, right)"
            }
        }
        return "switch (lhs, rhs) { \(cases.joined(separator: "\n")) }"
    }

    func crossOrderingBody(_ left: CompiledValueType, _ right: CompiledValueType) throws -> String {
        switch left {
        case .named(let name) where program.enums.variants[name] != nil && left == right:
            return try ordering(left)
        case .int, .bool, .string, .modelValue, .controlLocation, .parameter:
            if left == right { return try ordering(left) }
        default: break
        }
        if left == right, case .finite(let members) = left, members == Set(members).sorted() {
            return try ordering(left)
        }
        func closure(_ body: String) throws -> String {
            "{ (lhs: \(try swiftType(left)), rhs: \(try swiftType(right))) -> \(nativeBoolType) in\n\(body)\n}"
        }
        func compare(_ lhs: String, _ left: CompiledValueType, _ rhs: String, _ right: CompiledValueType) throws -> String {
            if left == right {
                // Nested fields can reuse the same structural comparator in both directions.
                return "do { let precedes = \(try crossOrdering(left, right)); if precedes(\(lhs), \(rhs)) { return true }; if precedes(\(rhs), \(lhs)) { return false } }"
            }
            return "if (\(try crossOrdering(left, right)))(\(lhs), \(rhs)) { return true }; if (\(try crossOrdering(right, left)))(\(rhs), \(lhs)) { return false }"
        }
        if let alternatives = left.unionAlternatives {
            let cases = try alternatives.enumerated().map { index, alternative in
                "\(try arm(left, index)) return (\(try crossOrdering(alternative, right)))(payload, rhs)"
            }.joined(separator: "\n")
            return try closure("switch lhs { \(cases) }")
        }
        if let alternatives = right.unionAlternatives {
            let cases = try alternatives.enumerated().map { index, alternative in
                "\(try arm(right, index)) return (\(try crossOrdering(left, alternative)))(lhs, payload)"
            }.joined(separator: "\n")
            return try closure("switch rhs { \(cases) }")
        }
        func members(_ type: CompiledValueType) -> [(name: String, value: CompiledValue)]? {
            switch type {
            case .named(let name): return program.enums.cases[name]?.map { (enumMember($0.name, of: name), $0.value) }
            case .finite(let values): return values.enumerated().map { (finiteCaseName(values, index: $0.offset), $0.element) }
            default: return nil
            }
        }
        if let a = members(left), let b = members(right) {
            let ordered = Set((a + b).map(\.value)).sorted()
            let ranks = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })
            func cases(_ values: [(name: String, value: CompiledValue)]) -> String {
                values.map { "case .\($0.name): return \(ranks[$0.value]!)" }.joined(separator: "\n")
            }
            let leftRank = rankFunction(type: try swiftType(left), cases: cases(a))
            let rightRank = rankFunction(type: try swiftType(right), cases: cases(b))
            return try closure("return \(leftRank)(lhs) < \(rightRank)(rhs)")
        }
        if let values = members(left) ?? members(right) {
            let fromLeft = members(left) != nil
            let other = fromLeft ? right : left
            let valueName = fromLeft ? "rhs" : "lhs"
            let rank = try formalKindRank(valueName, type: other)
            let cases = try values.map { item in
                let result: String
                if let value = try? literal(item.value, as: other) {
                    result = "(\(try crossOrdering(other, other)))(\(fromLeft ? value : valueName), \(fromLeft ? valueName : value))"
                } else {
                    guard rank != String(item.value.orderingKind) else {
                        throw unsupported("ordering finite value against incompatible composite shape")
                    }
                    result = fromLeft ? "\(item.value.orderingKind) < \(rank)" : "\(rank) < \(item.value.orderingKind)"
                }
                return "case .\(item.name): return \(result)"
            }
            return try closure("switch \(fromLeft ? "lhs" : "rhs") { \(cases.joined(separator: "\n")) }")
        }
        if let a = left.recordFields, let b = right.recordFields {
            var body = ""
            for (i, j) in zip(a.indices.sorted { a[$0].name < a[$1].name }, b.indices.sorted { b[$0].name < b[$1].name }) {
                let x = a[i], y = b[j]
                if x.name != y.name { return try closure(body + "return \(x.name < y.name)") }
                if checksDictionaryFieldProjection(left, index: i) || checksDictionaryFieldProjection(right, index: j) {
                    // Sorting compares stored formal values without projecting to a different Swift container.
                    body += """
                    do {
                        let a = \(storedFormalFieldValue("lhs", type: left, index: i))
                        let b = \(storedFormalFieldValue("rhs", type: right, index: j))
                        if a < b { return true }
                        if b < a { return false }
                    }

                    """
                    continue
                }
                body += try compare(fieldRead("lhs", type: left, index: i), x.type,
                    fieldRead("rhs", type: right, index: j), y.type) + "\n"
            }
            return try closure(body + "return \(a.count < b.count)")
        }
        switch (left, right) {
        case (.array(let a), .array(let b)), (.set(let a), .set(let b)):
            let isSet: Bool = if case .set = left { true } else { false }
            let lhs = isSet ? "lhs.sorted(by: \(try crossOrdering(a, a)))" : "lhs"
            let rhs = isSet ? "rhs.sorted(by: \(try crossOrdering(b, b)))" : "rhs"
            return try closure("for (a, b) in zip(\(lhs), \(rhs)) { \(try compare("a", a, "b", b)) }; return lhs.count < rhs.count")
        case (.dictionary(let ak, let av), .dictionary(let bk, let bv)):
            return try closure("""
            let a = lhs.sorted { (\(try crossOrdering(ak, ak)))($0.key, $1.key) }
            let b = rhs.sorted { (\(try crossOrdering(bk, bk)))($0.key, $1.key) }
            for (x, y) in zip(a, b) {
                \(try compare("x.key", ak, "y.key", bk))
                \(try compare("x.value", av, "y.value", bv))
            }
            return lhs.count < rhs.count
            """)
        case (.tuple(let a), .tuple(let b)):
            let fields = try zip(a, b).enumerated().map { index, types in
                try compare(fieldRead("lhs", type: left, index: index), types.0, fieldRead("rhs", type: right, index: index), types.1)
            }.joined(separator: "\n")
            return try closure(fields + "\nreturn \(a.count < b.count)")
        default:
            let a = try formalKindRank("lhs", type: left)
            let b = try formalKindRank("rhs", type: right)
            guard a != b else { throw unsupported("ordering incompatible shapes of the same formal kind") }
            return try closure("return \(a) < \(b)")
        }
    }

    func formalKindRank(_ value: String, type: CompiledValueType) throws -> String {
        let representative: CompiledValue
        switch type {
        case .int: representative = .integer(0)
        case .bool: representative = .boolean(false)
        case .string: representative = .string("")
        case .modelValue, .parameter: representative = .constant("")
        case .set: representative = .set([])
        case .array, .tuple: representative = .tuple([])
        case .dictionary: representative = .function([:])
        case .record, .nominalRecord: representative = CompiledValue(formal: .record([:]))
        case .oneOf, .union:
            guard let alternatives = type.unionAlternatives else { throw unsupported("union alternative order") }
            let cases = try alternatives.enumerated().map { index, alternative in
                "\(try arm(type, index)) return \(try formalKindRank("payload", type: alternative))"
            }.joined(separator: "\n")
            return "({ (value: \(try swiftType(type))) -> \(nativeIntType) in\nswitch value { \(cases) } })(\(value))"
        case .finite(let members):
            let cases = members.indices.map { "case .\(finiteCaseName(members, index: $0)): return \(members[$0].orderingKind)" }.joined(separator: "\n")
            return "({ (value: \(try swiftType(type))) -> \(nativeIntType) in\nswitch value { \(cases) } })(\(value))"
        // Every value of an enum with payloads is a tagged record.
        case .named(let name) where program.enums.variants[name] != nil: representative = CompiledValue(formal: .record([:]))
        case .named(let name):
            guard let members = program.enums.cases[name] else { throw unsupported("union enum rank") }
            let cases = members.map { "case .\(enumMember($0.name, of: name)): return \($0.value.orderingKind)" }.joined(separator: "\n")
            return "({ (value: \(name)) -> \(nativeIntType) in\nswitch value { \(cases) } })(\(value))"
        default: throw unsupported("union alternative order")
        }
        return String(representative.orderingKind)
    }
}
