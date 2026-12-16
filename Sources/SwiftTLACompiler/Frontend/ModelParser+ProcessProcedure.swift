import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    struct ProcedureMethod {
        let function: FunctionDeclSyntax
        let name: String
        let parameters: [Parameter]
        let turns: [ActionMethod]

        var swiftName: String { function.name.sourceIdentifierName }
        var isAsync: Bool { function.signature.effectSpecifiers?.asyncSpecifier != nil }

        func actionName(_ turn: ActionMethod) -> String { "procedure.\(name).\(turn.formalName)" }
    }

    static func procedureMethods(in model: StructDeclSyntax, process: ProcessMethod?) throws -> [ProcedureMethod] {
        let methods = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let grouped = Dictionary(grouping: methods, by: { $0.name.sourceIdentifierName })
        let declarations = methods.compactMap { method in attribute(named: "Procedure", in: method.attributes).map { (method, $0) } }
        var formalNames: Set<String> = []
        var ownedTurns = process?.names ?? []
        return try declarations.map { method, marker in
            let sourceName = method.name.sourceIdentifierName
            guard process != nil, grouped[sourceName]?.count == 1, !ownedTurns.contains(sourceName),
                  attribute(named: "Action", in: method.attributes) == nil,
                  !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  method.signature.effectSpecifiers?.throwsClause == nil, method.signature.returnClause == nil,
                  method.genericParameterClause == nil, method.genericWhereClause == nil, let body = method.body else {
                throw SourceParseDiagnostic(message: "Declare a result-free @Procedure instance method in a model with a @Process.",
                    source: method)
            }
            let name = try procedureName(marker, defaultingTo: sourceName)
            guard formalNames.insert(name).inserted else {
                throw SourceParseDiagnostic(message: "Give every @Procedure a distinct name.", source: marker)
            }
            let parameters = try parameters(of: method)
            guard Set(parameters.map(\.name)).count == parameters.count else {
                throw SourceParseDiagnostic(message: "Give each @Procedure parameter a distinct name.", source: method.signature)
            }
            let turns: [ActionMethod]
            if method.signature.effectSpecifiers?.asyncSpecifier != nil {
                let names = ProcessFlow.stepNames(in: body.statements)
                guard !names.isEmpty else {
                    throw SourceParseDiagnostic(message: "An async @Procedure needs at least one awaited turn.", source: body)
                }
                let local = ProcessMethod(function: method, name: name, parameter: nil, names: names)
                turns = try methods.filter { names.contains($0.name.sourceIdentifierName) }.map { turn in
                    let name = turn.name.sourceIdentifierName
                    guard grouped[name]?.count == 1, ownedTurns.insert(name).inserted,
                          attribute(named: "Action", in: turn.attributes) == nil,
                          attribute(named: "Procedure", in: turn.attributes) == nil else {
                        throw SourceParseDiagnostic(message: "Each awaited procedure turn belongs to exactly one process or procedure.",
                            source: turn)
                    }
                    return try local.turn(turn, primitives: .init(model: model))
                }
            } else {
                turns = [.init(function: method, formalName: try ParserSession.structHelperName(method), swiftName: sourceName,
                    parameters: [], fairness: nil, fairnessProjection: nil, isProcessTurn: true)]
            }
            return ProcedureMethod(function: method, name: name, parameters: parameters, turns: turns)
        }
    }

    private static func procedureName(_ marker: AttributeSyntax, defaultingTo sourceName: String) throws(SourceParseDiagnostic) -> String {
        guard let arguments = marker.arguments?.as(LabeledExprListSyntax.self), !arguments.isEmpty else { return sourceName }
        guard arguments.count == 1, let argument = arguments.first, argument.label == nil,
              let name = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty else {
            throw SourceParseDiagnostic(message: "Use one string literal for the @Procedure name.", source: marker)
        }
        return name
    }
}

struct AuthoredProcessProcedure {
    let source: StructModelSyntax.ProcedureMethod
    let slots: [AlgorithmProcedureParameterModel]
    let types: [CompiledValueType]

    var parameters: [String: ProcessFlow.Value] {
        Dictionary(uniqueKeysWithValues: zip(source.parameters, zip(slots, types)).map { parameter, entry in
            (parameter.name, ProcessFlow.Value(expression: .variable(entry.0.root), type: entry.1))
        })
    }
}

extension ParserSession {
    func authoredProcessProcedures(_ model: StructModelSyntax) throws -> [AuthoredProcessProcedure] {
        try model.procedures.map { procedure in
            let types = try procedure.parameters.map { try sourceTypeResolver.resolve($0.type) }
            let slots = try zip(procedure.parameters, types).enumerated().map { index, pair -> AlgorithmProcedureParameterModel in
                let (parameter, type) = pair
                guard parameter.domain == nil, [.int, .bool, .string].contains(type) else {
                    throw SourceParseDiagnostic(message: "Use an Int, Bool or String @Procedure parameter without a domain.",
                        source: parameter.syntax)
                }
                return AlgorithmProcedureParameterModel(root: AlgorithmProcedureParameterModel.rootName(at: index),
                    initial: Self.procedureParameterInitialValue(type.swiftType), swiftTypeName: type.swiftType)
            }
            return AuthoredProcessProcedure(source: procedure, slots: slots, types: types)
        }
    }

    func processProcedureCall(
        _ call: FunctionCallExprSyntax, awaited: Bool, procedure: AuthoredProcessProcedure, scope: TypedFacadeScope
    ) -> AlgorithmStatementModel? {
        let source = procedure.source
        guard source.isAsync == awaited,
              !call.calledExpression.is(DeclReferenceExprSyntax.self) || !scope.containsBinding(named: source.swiftName),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.count == source.parameters.count else { return nil }
        var values: [StateExpr] = []
        for (index, (argument, parameter)) in zip(call.arguments, source.parameters).enumerated() {
            let label = parameter.syntax.firstName.text == "_" ? nil : parameter.syntax.firstName.sourceIdentifierName
            guard argument.label?.sourceIdentifierName == label,
                  let value = decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: procedure.types[index]) else { return nil }
            values.append(value)
        }
        return .call(target: source.name, arguments: values)
    }

    static func endsWithProcedureCall(_ statements: [AlgorithmStatementModel]) -> Bool {
        guard let last = statements.last else { return false }
        return switch last {
        case .call: true
        case .letBinding(_, _, let body), .with(_, _, let body): endsWithProcedureCall(body)
        default: false
        }
    }
}
