import SwiftSyntax
import SwiftTLA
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

    /// Whether `method` is a procedure: an async instance method, not an action, that awaits something.
    static func isProcedure(_ method: FunctionDeclSyntax) -> Bool {
        guard method.signature.effectSpecifiers?.asyncSpecifier != nil, let body = method.body,
              !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
              attribute(named: "Action", in: method.attributes) == nil, attribute(named: "Process", in: method.attributes) == nil
        else { return false }
        return !Gate.AwaitedCalls(in: body).names.isEmpty
    }

    static func procedureMethods(in model: StructDeclSyntax, process: ProcessMethod?) throws -> [ProcedureMethod] {
        let methods = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let grouped = Dictionary(grouping: methods, by: { $0.name.sourceIdentifierName })
        guard let process else { return [] }
        let declarations = methods.filter(isProcedure)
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
            let names = Gate.AwaitedCalls(in: body).names.subtracting(procedureNames)
            for name in names {
                guard let step = grouped[name], step.count == 1, step[0].signature.effectSpecifiers?.asyncSpecifier == nil else {
                    throw SourceParseDiagnostic(message: "A procedure awaits only the model's synchronous steps and other procedures.",
                        source: body)
                }
            }
            let local = ProcessMethod(function: method, name: name, parameter: process.parameter, names: names)
            let turns = try methods.filter { names.contains($0.name.sourceIdentifierName) }.map { turn in
                guard ownedTurns.insert(turn.name.sourceIdentifierName).inserted,
                      attribute(named: "Action", in: turn.attributes) == nil else {
                    throw SourceParseDiagnostic(message: "Each awaited step belongs to exactly one process or procedure.",
                        source: turn)
                }
                return try local.turn(turn, primitives: .init(model: model))
            }
            return ProcedureMethod(function: method, name: name, parameters: parameters, turns: turns)
        }
    }
}

struct AuthoredProcessProcedure {
    let source: StructModelSyntax.ProcedureMethod
    let slots: [AlgorithmProcedureParameterModel]
}

extension ParserSession {
    func authoredProcessProcedures(_ model: StructModelSyntax) throws -> [AuthoredProcessProcedure] {
        try model.procedures.map { procedure in
            let types = try procedure.parameters.map { try sourceTypeResolver.resolve($0.type) }
            let slots = try zip(procedure.parameters, types).enumerated().map { index, pair -> AlgorithmProcedureParameterModel in
                let (parameter, type) = pair
                guard parameter.domain == nil, let initial = AlgorithmProcedureParameterModel.initialValue(for: type) else {
                    throw SourceParseDiagnostic(message: "Use an Int, Bool or String procedure parameter without a domain.",
                        source: parameter.syntax)
                }
                return AlgorithmProcedureParameterModel(root: AlgorithmProcedureParameterModel.rootName(at: index),
                    initial: .value(initial), swiftTypeName: type.swiftType)
            }
            return AuthoredProcessProcedure(source: procedure, slots: slots)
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
