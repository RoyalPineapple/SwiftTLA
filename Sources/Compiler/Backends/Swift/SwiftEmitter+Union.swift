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
            return "\(try dictionaryConstructor(target))(uniqueKeysWithValues: try (\(value)).map { entry in (\(key), \(item)) })"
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
}
