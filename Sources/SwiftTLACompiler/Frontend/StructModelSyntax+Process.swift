import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension StructModelSyntax {
    struct ProcessMethod {
        let function: FunctionDeclSyntax
        let name: String
        let parameter: Parameter?
        let names: Set<String>

        func turn(_ method: FunctionDeclSyntax) throws -> ActionMethod {
            let parameters = try StructModelSyntax.parameters(of: method)
            guard method.signature.effectSpecifiers == nil, method.genericParameterClause == nil,
                  method.genericWhereClause == nil, method.body != nil, parameters.allSatisfy({ $0.domain == nil }),
                  !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else {
                throw SourceParseDiagnostic(message: "An awaited step must be a synchronous instance method. "
                    + "Give its inputs at the call site.", source: method.signature)
            }
            if let parameter, parameter.type.trimmedDescription != parameters.first?.type.trimmedDescription {
                throw SourceParseDiagnostic(message: "The first step parameter must be the process identifier.", source: method.signature)
            }
            return ActionMethod(function: method, formalName: try ParserSession.structHelperName(method),
                swiftName: method.name.sourceIdentifierName, parameters: parameter.map { [$0] } ?? [],
                fairness: nil, fairnessProjection: nil, isProcessTurn: true)
        }

        // Swift type-checks the process as ordinary async calls. Only the generated machine schedules turns.
        func declarations(_ turns: [ActionMethod]) -> String {
            var source = "\n"
            for turn in turns {
                let function = turn.function
                let result = turn.payloadType.map { " -> " + $0.trimmedDescription } ?? ""
                source += """
                private mutating func \(function.name.trimmedDescription)\(function.signature.parameterClause.trimmedDescription) async\(result) {
                    Swift.preconditionFailure("Execute the process through its generated Machine.")
                }

                """
            }
            if let parameter {
                let cases = turns.map { "case " + $0.function.name.trimmedDescription }.joined(separator: "\n")
                source += """
                enum Position: Swift.Hashable, Swift.Sendable {
                    \(cases)
                }
                private var positionDomain: Swift.Set<\(parameter.type.trimmedDescription)> {
                    Swift.preconditionFailure("Read process positions through the generated machine.")
                }
                func position(of id: \(parameter.type.trimmedDescription)) -> Position {
                    Swift.preconditionFailure("Read process positions through the generated machine.")
                }
                private func isFinished(of id: \(parameter.type.trimmedDescription)) -> Swift.Bool {
                    Swift.preconditionFailure("Read process completion through the generated machine.")
                }
                """
            } else {
                source += """
                private var isFinished: Swift.Bool {
                    Swift.preconditionFailure("Read termination through the generated machine.")
                }
                """
            }
            return source
        }
    }

    static func processMethod(in model: StructDeclSyntax) throws -> ProcessMethod? {
        var result: ProcessMethod?
        for member in model.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self),
                  let marker = attribute(named: "Process", in: method.attributes) else { continue }
            let parameters = try parameters(of: method)
            guard result == nil, let body = method.body, method.signature.effectSpecifiers?.asyncSpecifier != nil,
                  method.signature.effectSpecifiers?.throwsClause == nil, method.signature.returnClause == nil,
                  method.modifiers.contains(where: { $0.name.text == "mutating" }), method.genericParameterClause == nil,
                  method.genericWhereClause == nil, parameters.count <= 1 else {
                throw SourceParseDiagnostic(message: "Declare one @Process on a mutating async method with no result.",
                    source: method.signature)
            }
            let name: String
            if let args = marker.arguments?.as(LabeledExprListSyntax.self), !args.isEmpty {
                guard args.count == 1, let first = args.first, first.label == nil,
                      let literal = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !literal.isEmpty else {
                    throw SourceParseDiagnostic(message: "Use a string literal for the algorithm name.", source: marker)
                }
                name = literal
            } else {
                name = method.name.sourceIdentifierName
            }
            let parameter = try parameters.first.map { id in
                guard let domain = id.domain else {
                    throw SourceParseDiagnostic(message: "Declare the process population with @In on its ID.", source: id.syntax)
                }
                return Parameter(label: "process", name: id.name, type: id.type, domain: domain, syntax: id.syntax)
            }
            let names = ProcessFlow.stepNames(in: body.statements)
            guard !names.isEmpty else {
                throw SourceParseDiagnostic(message: "A process needs at least one awaited step.", source: body)
            }
            result = ProcessMethod(function: method, name: name, parameter: parameter, names: names)
        }
        return result
    }
}

extension StructModelSyntax.ActionMethod {
    var progressType: TypeSyntax? {
        guard let type = function.signature.returnClause?.type.as(IdentifierTypeSyntax.self),
              type.name.text == "Progress", let arguments = type.genericArgumentClause?.arguments, arguments.count == 1
        else { return nil }
        return arguments.first?.argument.as(TypeSyntax.self)
    }

    var payloadType: TypeSyntax? { progressType ?? function.signature.returnClause?.type }

    var resultKind: ProcessFlow.ResultKind {
        guard let type = payloadType else { return .unit }
        let unit = ["Void", "()"].contains(type.trimmedDescription)
        if progressType != nil {
            if unit { return .progressUnit }
            return type.trimmedDescription == "Bool" ? .progressBoolean : .progressValue
        }
        if unit { return .unit }
        if type.is(OptionalTypeSyntax.self) { return .optional }
        return type.trimmedDescription == "Bool" ? .boolean : .value
    }
}
