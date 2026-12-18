import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

private struct InvalidRequirement: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = "@Effects: " + text }
}

/// `@Effects` on anything but an enum, such as a protocol.
private struct InvalidDeclaration: Error, CustomStringConvertible {
    var description: String { "@Effects goes on an enum; each case is one output." }
}

public protocol EffectsExpansion: PeerMacro {}
extension EffectsExpansion {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        // Each case of the enum is one output. The application's handler receives the value.
        guard let enumeration = declaration.as(EnumDeclSyntax.self) else {
            throw InvalidDeclaration()
        }
        guard enumeration.genericParameterClause == nil else {
            throw InvalidRequirement("an effects enum cannot have generic parameters")
        }
        let name = enumeration.name.sourceIdentifierName
        let modifiers = enumeration.modifiers
        var operations: [(name: String, parameters: [(label: String, type: String)])] = []
        for member in enumeration.memberBlock.members {
            guard let group = member.decl.as(EnumCaseDeclSyntax.self) else {
                if member.decl.is(IfConfigDeclSyntax.self) {
                    throw InvalidRequirement("conditional effect cases are unsupported")
                }
                continue
            }
            guard group.attributes.isEmpty else { throw InvalidRequirement("expected unconditional effect cases") }
            for element in group.elements {
                guard element.rawValue == nil else { throw InvalidRequirement("expected an effect case without a raw value") }
                let parameters: [(String, String)] = try element.parameterClause?.parameters.map { parameter in
                    guard let label = parameter.firstName, parameter.defaultValue == nil,
                          parameter.modifiers.isEmpty else { throw InvalidRequirement("expected a required labeled effect argument") }
                    return (label.sourceIdentifierName, parameter.type.trimmedDescription)
                } ?? []
                operations.append((element.name.sourceIdentifierName, parameters))
            }
        }
        let access = modifiers.contains { $0.name.text == "public" } ? "public " :
            modifiers.contains { $0.name.text == "package" } ? "package " :
            modifiers.contains { ["private", "fileprivate"].contains($0.name.text) } ? "fileprivate " : ""
        var builders: [String] = [], decoders: [String] = []
        var modelMethods: [String] = []
        var payloadTypes: [(name: String, types: [String])] = []
        var signatures: Set<String> = []
        for (methodName, parameters) in operations {
            var inputs: [String] = [], payload: [String] = [], operands: [String] = []
            var tests: [String] = [], calls: [String] = [], labels: [String] = []
            var recorded: [String] = []
            for (i, parameter) in parameters.enumerated() {
                let (label, spelling) = parameter
                let type = spelling.hasPrefix("Swift.") ? String(spelling.dropFirst(6)) : spelling
                guard label != "_", let tag = ["Int": "integer", "Bool": "boolean", "String": "string"][type] else {
                    throw InvalidRequirement("\(methodName) requires labeled Int, String, or Bool arguments")
                }
                labels.append(label)
                inputs.append("`\(label)` arg\(i): some SwiftTLA.TypedExpression<Swift.\(type)>")
                payload.append("`\(label)`: Swift.\(type)")
                operands.append(".\(tag)(arg\(i).stateExpr)")
                recorded.append(".\(tag)(`\(label)`)")
                tests.append("case .\(tag)(let arg\(i)) = row.arguments[\(i)]")
                calls.append("\(label): arg\(i)")
            }
            payloadTypes.append((methodName, parameters.map { parameter in
                parameter.type.hasPrefix("Swift.") ? parameter.type : "Swift." + parameter.type
            }))
            let signature = "\(methodName)(" + labels.map { $0 + ":" }.joined() + ")"
            guard signatures.insert(signature).inserted else { throw InvalidRequirement("duplicate effect \(signature)") }
            let caseName = "`\(methodName)`"
            let args = calls.joined(separator: ", ")
            let value = "." + caseName + (calls.isEmpty ? "" : "(\(args))")
            let conditions = (["row.arguments.count == \(labels.count)"] + tests).joined(separator: ", ")
            decoders.append("""
            case \(String(reflecting: signature)):
                guard \(conditions) else { throw SwiftTLA.TransitionEffectError.invalidRequest }
                return \(value)
            """)
            builders.append("""
            \(access)func \(caseName)(\(inputs.joined(separator: ", "))) -> SwiftTLA.TransitionEffectCall {
                .init(\(String(reflecting: signature)), arguments: [\(operands.joined(separator: ", "))])
            }
            """)
            modelMethods.append("""
            @discardableResult \(access)func \(caseName)(\(payload.joined(separator: ", "))) -> _Request {
                SwiftTLA._recordAuthoredEffect(\(String(reflecting: signature)), [\(recorded.joined(separator: ", "))],
                    requester: _requester)
                return _Request()
            }
            """)
        }
        // A wire names an effect by its base name. Two effects with one base name share the member, and the reader
        // reports the wire that names it as ambiguous.
        var wireNames: [String] = []
        for (methodName, _) in operations where !wireNames.contains(methodName) { wireNames.append(methodName) }
        // The types an effect carries, as a function that a system's generated wire passes beside the receiving action,
        // so that Swift checks that the two take the same values. An ambiguous base name has none, and its wire fails.
        // Any other name, such as an action that a wired model passes through, has `SystemNoPayload`.
        let payloads = payloadTypes.filter { entry in payloadTypes.filter { $0.name == entry.name }.count == 1 }.map { entry in
            "\(access)func `\(entry.name)`(\(entry.types.map { "_: " + $0 }.joined(separator: ", "))) {}"
        }
        return [DeclSyntax(stringLiteral: """
        \(access)struct \(name)Requests: SwiftTLA.TransitionEffects, SwiftTLA.WiredEffects {
            \(access)init() {}
            /// The family's effects, as a wire of a system names one: `.name`.
            \(access)struct Effect: Sendable {
                private init() {}
                \(wireNames.map { "\(access)static var `\($0)`: Effect { Effect() }" }.joined(separator: "\n"))
            }
            /// Every effect of the family, one associated type each. A system declares a type of this protocol for
            /// each member, with `typealias name = SwiftTLA.SystemNamed` for each name its wiring gives the member, so
            /// Swift names an effect the wiring leaves out.
            \(access)protocol _EveryEffect {
                \(wireNames.map { "associatedtype `\($0)`: SwiftTLA.SystemNameMark" }.joined(separator: "\n"))
            }
            /// The values each effect carries, in order, for the wires of a system.
            @dynamicMemberLookup
            \(access)struct _Payload {
                \(access)init() {}
                \(payloads.joined(separator: "\n"))
                \(access)subscript(dynamicMember _: SwiftTLA.TLAValue.StringLiteralType) -> SwiftTLA.SystemNoPayload { SwiftTLA.SystemNoPayload() }
            }
            \(access)typealias Declaration = \(name)
            /// The `effects` member of a model. `_requester` marks the model that makes the requests: a member that an
            /// action of the model holding it calls requests as itself.
            \(access)struct _ModelBinding {
                private let _requester: SwiftTLA.TLAValue.IntegerLiteralType
                \(access)init(_requester: SwiftTLA.TLAValue.IntegerLiteralType = 0) { self._requester = _requester }
                \(access)struct _Request {
                    fileprivate init() {}
                    \(access)var wasOnlyRequest: SwiftTLA.TLAValue.BooleanLiteralType {
                        Swift.preconditionFailure("Check transition effects through the generated machine.")
                    }
                }
                \(modelMethods.joined(separator: "\n"))
            }
            \(builders.joined(separator: "\n"))
            private static func decode(_ row: SwiftTLA.TransitionEffectObservation) throws -> \(name) {
                switch row.signature {
                \(decoders.joined(separator: "\n"))
                default: throw SwiftTLA.TransitionEffectError.invalidRequest
                }
            }
            /// One request as the application receives it: a case of the enum.
            \(access)static func _output(_ row: SwiftTLA.TransitionEffectObservation) throws -> \(name) {
                try decode(row)
            }
            \(access)static func describe(_ row: SwiftTLA.TransitionEffectObservation) throws -> SwiftTLA.TLAValue.StringLiteralType {
                SwiftTLA.TLAValue.StringLiteralType(describing: try decode(row))
            }
        }
        """)]
    }
}
