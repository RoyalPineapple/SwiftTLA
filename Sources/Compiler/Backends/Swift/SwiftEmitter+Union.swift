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
}
