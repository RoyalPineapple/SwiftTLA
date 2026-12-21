import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLACompilerSupport
import SwiftTLAGateCore

extension StructModelSyntax {
    /// A procedure of a process: an async instance method that awaits steps. The `@Process` function is the entry procedure.
    struct ProcedureMethod {
        let function: FunctionDeclSyntax
        let name: String
        let parameters: [Parameter]
        /// The synchronous methods it awaits. Each is one atomic step.
        let turns: [ActionMethod]

        var swiftName: String { function.name.sourceIdentifierName }

        func actionName(_ turn: ActionMethod) -> String {
            function.signature.returnClause == nil ? "procedure.\(name).\(turn.formalName)" : turn.formalName
        }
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
            return try ProcedureMethod(function: method, name: ParserSession.structHelperName(method),
                parameters: parameters(of: method), turns: turns)
        }
    }
}

extension ParserSession {
    /// The native scheduler uses the types of the gate's checked arguments.
    /// For an unresolved call only, keep the diagnostic on an invalid Swift parameter.
    func procedureSlots(
        for procedure: StructModelSyntax.ProcedureMethod, in plan: SwiftTLACheckedModel.Model.Process.Plan?
    ) throws -> [AlgorithmProcedureParameterModel] {
        let frame = plan?.turns.compactMap(\.frame).first { $0.procedure == procedure.function.name.text }
        return try procedure.parameters.enumerated().map { index, parameter in
            let type: CompiledValueType
            if let frame, frame.arguments.indices.contains(index),
               let stored = CompiledValueType.checkedStorage(frame.arguments[index].type) {
                type = stored
            } else {
                guard plan == nil else {
                    throw SourceParseDiagnostic(message: "Missing a checked procedure argument.", source: parameter.syntax)
                }
                type = try sourceTypeResolver.resolve(parameter.type)
            }
            guard parameter.domain == nil, let initial = AlgorithmProcedureParameterModel.initialValue(for: type) else {
                throw SourceParseDiagnostic(message: "Use an Int, Bool or String procedure parameter without a domain.",
                    source: parameter.syntax)
            }
            return AlgorithmProcedureParameterModel(root: AlgorithmProcedureParameterModel.rootName(at: index),
                initial: .value(initial), swiftTypeName: type.swiftType)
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
