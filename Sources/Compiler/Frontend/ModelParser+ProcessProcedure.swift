import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    /// A procedure of a process: an async instance method that awaits steps. The `@Process` function is the entry procedure.
    struct ProcedureMethod {
        let function: FunctionDeclSyntax
        /// The synchronous methods it awaits. Each is one atomic step.
        let turns: [ActionMethod]

        var swiftName: String { function.name.sourceIdentifierName }
    }

    static func procedureMethods(in model: StructDeclSyntax, process: ProcessMethod?) throws -> [ProcedureMethod] {
        guard let process else { return [] }
        let methods = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        // Only a process or procedure has a list of awaited calls. Use the
        // gate's ownership even for inlined procedures with no saved frame.
        let names = Set(process.awaited.keys).subtracting([process.function.name.sourceIdentifierName])
        let primitives = ModelPrimitiveBindings(model: model)
        return try methods.filter { names.contains($0.name.sourceIdentifierName) }.map { method in
            let steps = (process.awaited[method.name.sourceIdentifierName] ?? []).subtracting(names)
            let turns = try methods.filter { steps.contains($0.name.sourceIdentifierName) }.map {
                try process.turn($0, primitives: primitives)
            }
            return ProcedureMethod(function: method, turns: turns)
        }
    }
}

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
