import SwiftTLA

extension AlgorithmProcedureParameterModel {
    static func initialValue(for type: CompiledValueType) -> TLAValue? {
        switch type {
        case .int: .int(0)
        case .bool: .bool(false)
        case .string: .string("")
        default: nil
        }
    }
}
