import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct EffectsMacro: PeerMacro {
    private struct InvalidRequirement: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = "@TLAEffects: " + text }
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let proto = declaration.as(ProtocolDeclSyntax.self), proto.primaryAssociatedTypeClause == nil,
              proto.genericWhereClause == nil,
              let inherited = proto.inheritanceClause?.inheritedTypes, inherited.count == 1,
              ["Sendable", "Swift.Sendable"].contains(inherited.first?.type.trimmedDescription ?? "") else {
            throw InvalidRequirement("declare a protocol inheriting Sendable")
        }
        let access = proto.modifiers.contains { $0.name.text == "public" } ? "public " :
            proto.modifiers.contains { $0.name.text == "package" } ? "package " :
            proto.modifiers.contains { ["private", "fileprivate"].contains($0.name.text) } ? "fileprivate " : ""
        let name = proto.name.sourceIdentifierName
        var builders: [String] = [], cases: [String] = [], decoders: [String] = [], deliveries: [String] = []
        var signatures: Set<String> = []
        for member in proto.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self),
                  method.signature.effectSpecifiers == nil, method.modifiers.isEmpty,
                  method.genericParameterClause == nil, method.genericWhereClause == nil,
                  method.attributes.isEmpty,
                  ["Void", "Swift.Void", "()"].contains(method.signature.returnClause?.type.trimmedDescription ?? "Void")
            else { throw InvalidRequirement("expected a synchronous instance method returning Void") }
            let methodName = method.name.sourceIdentifierName
            var inputs: [String] = [], payload: [String] = [], operands: [String] = []
            var tests: [String] = [], calls: [String] = [], bindings: [String] = [], labels: [String] = []
            for (i, parameter) in method.signature.parameterClause.parameters.enumerated() {
                let label = parameter.firstName.sourceIdentifierName
                let spelling = parameter.type.trimmedDescription
                let type = spelling.hasPrefix("Swift.") ? String(spelling.dropFirst(6)) : spelling
                guard label != "_", parameter.ellipsis == nil, parameter.attributes.isEmpty,
                      parameter.modifiers.isEmpty, parameter.defaultValue == nil,
                      let tag = ["Int": "integer", "Bool": "boolean", "String": "string"][type] else {
                    throw InvalidRequirement("\(methodName) requires labeled Int, String, or Bool arguments")
                }
                labels.append(label)
                inputs.append("`\(label)` arg\(i): some SwiftTLA.TypedExpression<Swift.\(type)>")
                payload.append("`\(label)`: Swift.\(type)")
                operands.append(".\(tag)(arg\(i).stateExpr)")
                tests.append("case .\(tag)(let arg\(i)) = row.arguments[\(i)]")
                calls.append("\(label): arg\(i)")
                bindings.append("\(label): let arg\(i)")
            }
            let signature = "\(methodName)(" + labels.map { $0 + ":" }.joined() + ")"
            guard signatures.insert(signature).inserted else { throw InvalidRequirement("duplicate effect \(signature)") }
            let caseName = "`\(methodName)`"
            let args = calls.joined(separator: ", ")
            let value = "." + caseName + (calls.isEmpty ? "" : "(\(args))")
            let pattern = "." + caseName + (bindings.isEmpty ? "" : "(" + bindings.joined(separator: ", ") + ")")
            cases.append("case " + caseName + (payload.isEmpty ? "" : "(" + payload.joined(separator: ", ") + ")"))
            let conditions = (["row.arguments.count == \(labels.count)"] + tests).joined(separator: ", ")
            decoders.append("""
            case \(String(reflecting: signature)):
                guard \(conditions) else { throw SwiftTLA.TransitionEffectError.invalidRequest }
                return \(value)
            """)
            deliveries.append("case \(pattern): delegate.\(caseName)(\(args))")
            builders.append("""
            \(access)func \(caseName)(\(inputs.joined(separator: ", "))) -> SwiftTLA.TransitionEffectCall {
                .init(\(String(reflecting: signature)), arguments: [\(operands.joined(separator: ", "))])
            }
            """)
        }
        return [DeclSyntax(stringLiteral: """
        \(access)struct \(name)Requests: SwiftTLA.TransitionEffects {
            \(access)init() {}
            \(access)typealias Delegate = any \(name)
            \(access)enum Request: Hashable, Sendable {
                \(cases.joined(separator: "\n"))
            }
            \(builders.joined(separator: "\n"))
            \(access)static func decode(_ row: SwiftTLA.TransitionEffectObservation) throws -> Request {
                switch row.signature {
                \(decoders.joined(separator: "\n"))
                default: throw SwiftTLA.TransitionEffectError.invalidRequest
                }
            }
            @MainActor \(access)static func deliver(_ request: Request, to delegate: Delegate) {
                switch request {
                \(deliveries.joined(separator: "\n"))
                }
            }
        }
        """)]
    }
}
