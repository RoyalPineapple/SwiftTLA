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
        let methods = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let grouped = Dictionary(grouping: methods, by: { $0.name.sourceIdentifierName })
        guard let process else { return [] }
        let declarations = methods.filter { method in
            method.signature.effectSpecifiers?.asyncSpecifier != nil
                && process.awaited[method.name.sourceIdentifierName]?.isEmpty == false
                && !method.modifiers.contains { ["static", "class"].contains($0.name.text) }
                && attribute(named: "Action", in: method.attributes) == nil
                && attribute(named: "Process", in: method.attributes) == nil
        }
        let procedureNames = Set(declarations.map(\.name.sourceIdentifierName))
        var formalNames: Set<String> = []
        var ownedTurns = process.names.subtracting(procedureNames)
        return try declarations.map { method in
            let sourceName = method.name.sourceIdentifierName
            guard grouped[sourceName]?.count == 1 else {
                throw SourceParseDiagnostic(message: "A procedure is an async instance method with one definition.",
                    source: method.signature)
            }
            let body: CodeBlockSyntax
            do throws(Gate.HeaderError) { body = try Gate.awaitedBody(method, as: .procedure) } catch {
                throw SourceParseDiagnostic(message: error.message, source: error.source)
            }
            let name = try ParserSession.structHelperName(method)
            guard formalNames.insert(name).inserted else {
                throw SourceParseDiagnostic(message: "Give every procedure a distinct name.", source: method.name)
            }
            let parameters = try parameters(of: method)
            guard Set(parameters.map(\.name)).count == parameters.count else {
                throw SourceParseDiagnostic(message: "Give each procedure parameter a distinct name.", source: method.signature)
            }
            let names = (process.awaited[sourceName] ?? []).subtracting(procedureNames)
            for name in names {
                guard let step = grouped[name], step.count == 1, step[0].signature.effectSpecifiers?.asyncSpecifier == nil else {
                    throw SourceParseDiagnostic(message: "A procedure awaits only the model's synchronous steps and other procedures.",
                        source: body)
                }
            }
            let turns = try methods.filter { names.contains($0.name.sourceIdentifierName) }.map { turn in
                guard ownedTurns.insert(turn.name.sourceIdentifierName).inserted,
                      attribute(named: "Action", in: turn.attributes) == nil else {
                    throw SourceParseDiagnostic(message: "Each awaited step belongs to exactly one process or procedure.",
                        source: turn)
                }
                return try process.turn(turn, primitives: .init(model: model))
            }
            return ProcedureMethod(function: method, name: name, parameters: parameters, turns: turns)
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
