import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

private struct InvalidRequirement: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = "@Effects: " + text }
}

public protocol EffectsExpansion: PeerMacro {}
extension EffectsExpansion {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let name: String
        let modifiers: DeclModifierListSyntax
        let isProtocol: Bool
        var onMainActor = false
        var operations: [(name: String, parameters: [(label: String, type: String)])] = []
        if let proto = declaration.as(ProtocolDeclSyntax.self) {
            guard proto.primaryAssociatedTypeClause == nil, proto.genericWhereClause == nil,
                  let inherited = proto.inheritanceClause?.inheritedTypes, inherited.count == 1,
                  ["Sendable", "Swift.Sendable"].contains(inherited.first?.type.trimmedDescription ?? "") else {
                throw InvalidRequirement("declare a protocol inheriting Sendable")
            }
            name = proto.name.sourceIdentifierName
            modifiers = proto.modifiers
            isProtocol = true
            onMainActor = proto.attributes.contains {
                ["MainActor", "Swift.MainActor"].contains($0.as(AttributeSyntax.self)?.attributeName.trimmedDescription ?? "")
            }
            for member in proto.memberBlock.members {
                guard let method = member.decl.as(FunctionDeclSyntax.self),
                      method.signature.effectSpecifiers == nil, method.modifiers.isEmpty,
                      method.genericParameterClause == nil, method.genericWhereClause == nil,
                      method.attributes.isEmpty,
                      ["Void", "Swift.Void", "()"].contains(method.signature.returnClause?.type.trimmedDescription ?? "Void")
                else { throw InvalidRequirement("expected a synchronous instance method returning Void") }
                let parameters = try method.signature.parameterClause.parameters.map { parameter in
                    guard parameter.ellipsis == nil, parameter.attributes.isEmpty,
                          parameter.modifiers.isEmpty, parameter.defaultValue == nil
                    else { throw InvalidRequirement("expected a required labeled effect argument") }
                    return (parameter.firstName.sourceIdentifierName, parameter.type.trimmedDescription)
                }
                operations.append((method.name.sourceIdentifierName, parameters))
            }
        } else if let enumeration = declaration.as(EnumDeclSyntax.self), enumeration.genericParameterClause == nil {
            name = enumeration.name.sourceIdentifierName
            modifiers = enumeration.modifiers
            isProtocol = false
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
        } else {
            throw InvalidRequirement("expected a Sendable protocol or a nongeneric enum")
        }
        let access = modifiers.contains { $0.name.text == "public" } ? "public " :
            modifiers.contains { $0.name.text == "package" } ? "package " :
            modifiers.contains { ["private", "fileprivate"].contains($0.name.text) } ? "fileprivate " : ""
        var builders: [String] = [], cases: [String] = [], decoders: [String] = [], deliveries: [String] = []
        var modelMethods: [String] = []
        var payloadTypes: [(name: String, types: [String])] = []
        var signatures: Set<String> = []
        for (methodName, parameters) in operations {
            var inputs: [String] = [], payload: [String] = [], operands: [String] = []
            var tests: [String] = [], calls: [String] = [], bindings: [String] = [], labels: [String] = []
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
                bindings.append("\(label): let arg\(i)")
            }
            payloadTypes.append((methodName, parameters.map { parameter in
                parameter.type.hasPrefix("Swift.") ? parameter.type : "Swift." + parameter.type
            }))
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
        let receiver = isProtocol ? "any \(name)" : "(\(name)) -> Void"
        let receiverParameter = isProtocol ? "Receiver" : "@escaping Receiver"
        let requestType = isProtocol ? "Request" : name
        let requestDeclaration = isProtocol ? "private enum Request: Sendable { \(cases.joined(separator: "\n")) }" : ""
        var dispatch = isProtocol ? "switch request { \(deliveries.joined(separator: "\n")) }" : "delegate(request)"
        // A session calls a request on its own actor. A main-actor protocol needs a session on the main actor.
        if onMainActor { dispatch = "_Concurrency.MainActor.assumeIsolated { \(dispatch) }" }
        let isolatedPreparation = onMainActor ? """
            \(access)static func prepare(_ row: SwiftTLA.TransitionEffectObservation,
                                          isolation: any _Concurrency.Actor) throws -> @Sendable (\(receiverParameter)) -> Void {
                guard isolation === _Concurrency.MainActor.shared else { throw SwiftTLA.TransitionEffectIsolationMismatch() }
                return try prepare(row)
            }
        """ : ""
        return [DeclSyntax(stringLiteral: """
        \(access)struct \(name)Requests: SwiftTLA.TransitionEffects, SwiftTLA.WiredEffects {
            \(access)init() {}
            /// The family's effects, as a wire of a system names one: `.name`.
            \(access)struct Effect: Swift.Sendable {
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
                \(access)subscript(dynamicMember _: Swift.String) -> SwiftTLA.SystemNoPayload { SwiftTLA.SystemNoPayload() }
            }
            \(access)typealias Declaration = \(isProtocol ? "any " : "")\(name)
            \(access)typealias Receiver = \(receiver)
            /// The `effects` member of a model. `_requester` marks the model that makes the requests: a member that an
            /// action of the model holding it calls requests as itself.
            \(access)struct _ModelBinding {
                private let _requester: Swift.Int
                \(access)init(_requester: Swift.Int = 0) { self._requester = _requester }
                \(access)struct _Request {
                    fileprivate init() {}
                    \(access)var wasOnlyRequest: Swift.Bool {
                        Swift.preconditionFailure("Check transition effects through the generated machine.")
                    }
                }
                \(modelMethods.joined(separator: "\n"))
            }
            \(requestDeclaration)
            \(builders.joined(separator: "\n"))
            private static func decode(_ row: SwiftTLA.TransitionEffectObservation) throws -> \(requestType) {
                switch row.signature {
                \(decoders.joined(separator: "\n"))
                default: throw SwiftTLA.TransitionEffectError.invalidRequest
                }
            }
            \(access)static func describe(_ row: SwiftTLA.TransitionEffectObservation) throws -> Swift.String {
                Swift.String(describing: try decode(row))
            }
            \(access)static func prepare(_ row: SwiftTLA.TransitionEffectObservation) throws -> @Sendable (\(receiverParameter)) -> Void {
                let request = try decode(row)
                return { delegate in \(dispatch) }
            }
            \(isolatedPreparation)
        }
        """)]
    }
}
