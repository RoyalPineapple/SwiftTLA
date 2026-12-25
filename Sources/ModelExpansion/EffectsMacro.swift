import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompiler

private struct InvalidRequirement: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = "@Outputs: " + text }
}

/// `@Outputs` on anything but an enum, such as a protocol.
private struct InvalidDeclaration: Error, CustomStringConvertible {
    var description: String { "@Outputs goes on an enum; each case is one output." }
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
        // An unlabeled value is `value0`, `value1`, ... in the record, as the gate names it; the method takes it unlabeled.
        var operations: [(name: String, parameters: [(label: String?, type: String)])] = []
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
                let parameters: [(String?, String)] = try element.parameterClause?.parameters.map { parameter in
                    guard parameter.defaultValue == nil, parameter.modifiers.isEmpty else {
                        throw InvalidRequirement("expected a required effect argument")
                    }
                    let label = parameter.firstName.flatMap { $0.tokenKind == .wildcard ? nil : $0.sourceIdentifierName }
                    return (label, parameter.type.trimmedDescription)
                } ?? []
                let unlabeled = parameters.filter { $0.0 == nil }.count
                guard unlabeled == 0 || unlabeled == parameters.count else {
                    throw InvalidRequirement("Label all the values of a case, or leave them all unlabelled.")
                }
                operations.append((element.name.sourceIdentifierName, parameters))
            }
        }
        let access = modifiers.contains { $0.name.text == "public" } ? "public " :
            modifiers.contains { $0.name.text == "package" } ? "package " :
            modifiers.contains { ["private", "fileprivate"].contains($0.name.text) } ? "fileprivate " : ""
        var modelMethods: [String] = []
        var signatures: Set<String> = []
        var observations: [String] = []
        for (methodName, parameters) in operations {
            let labels = parameters.map(\.label)
            let signature = "\(methodName)(" + labels.map { ($0 ?? "_") + ":" }.joined() + ")"
            guard signatures.insert(signature).inserted else { throw InvalidRequirement("duplicate effect \(signature)") }
            let inputs = parameters.enumerated().map { "\($0.element.label.map { "`\($0)`" } ?? "_") _arg\($0.offset): \($0.element.type)" }
            let values = labels.enumerated().map { ($0.element.map { "\($0): " } ?? "") + "_arg\($0.offset)" }
            let fields = labels.enumerated().map { ".init(\(String(reflecting: $0.element ?? "value\($0.offset)")), _arg\($0.offset))" }
            let constructor = "\(name).`\(methodName)`" + (values.isEmpty ? "" : "(\(values.joined(separator: ", ")))")
            modelMethods.append("""
            \(access)mutating func `\(methodName)`(\(inputs.joined(separator: ", "))) {
                _said.append(\(constructor))
            }
            """)
            observations.append("""
            case \(caseBinding(name: methodName, labels: labels)):
                return SwiftTLA.TransitionEffectObservation(\(constructor), named: \(String(reflecting: methodName)),
                    fields: [\(fields.joined(separator: ", "))])
            """)
        }
        // A wire names an effect by its base name. Two effects with one base name share the member, and the reader
        // reports the wire that names it as ambiguous.
        var wireNames: [String] = []
        for (methodName, _) in operations where !wireNames.contains(methodName) { wireNames.append(methodName) }
        // The types an effect carries, as a function that a system's generated wire passes beside the receiving action,
        // so that Swift checks that the two take the same values. An ambiguous base name has none, and its wire fails.
        // Any other name, such as an action that a wired model passes through, has `SystemNoPayload`.
        let payloads = operations.filter { entry in operations.filter { $0.name == entry.name }.count == 1 }.map { entry in
            "\(access)func `\(entry.name)`(\(entry.parameters.map { "_: " + $0.type }.joined(separator: ", "))) {}"
        }
        let generated = DeclSyntax(stringLiteral: """
        nonisolated \(access)struct \(name)Requests: SwiftTLA.WiredEffects {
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
            /// The `outputs` member of a model: what the model said in the current step, in order. A model holding this
            /// one takes them right after each call into it returns; the machine takes a top model's after each step.
            \(access)struct _ModelBinding: Sendable, SwiftTLA._OutputBinding {
                \(access)var _said: [\(name)] = []
                \(access)init() {}
                \(modelMethods.joined(separator: "\n"))
                \(access)static func _observation(_ output: \(name)) -> SwiftTLA.TransitionEffectObservation {
                    \(name)Requests._observation(output)
                }
            }
            /// One output as the checker and the wires carry it.
            \(access)static func _observation(_ output: \(name)) -> SwiftTLA.TransitionEffectObservation {
                switch output {
                \(observations.joined(separator: "\n"))
                }
            }
            \(access)static func _output(_ request: SwiftTLA.TransitionEffectObservation) throws -> \(name) {
                try request.value(as: \(name).self)
            }
            \(access)static func describe(_ request: SwiftTLA.TransitionEffectObservation) throws -> SwiftTLA.TLAValue.StringLiteralType {
                SwiftTLA.TLAValue.StringLiteralType(describing: try _output(request))
            }
        }
        """)
        // The model macro reads the enum's syntax but not this expansion. Bind the
        // declaration and its generated encoding at the output site.
        let digest = GeneratedSwiftDigest.hash(type: name, declaration: enumeration, members: [generated], dependencies: [:])
        var requests = generated.cast(StructDeclSyntax.self)
        let identity: DeclSyntax = """
            \(raw: access)static var _swiftTLAOutputDigest: SwiftTLA.TLAValue.StringLiteralType { \(literal: digest) }
            """
        requests.memberBlock.members.append(MemberBlockItemSyntax(decl: identity))
        return [DeclSyntax(requests)]
    }
}

/// The expansion of `@Outputs` on an enum.
struct OutputsEnum: EffectsExpansion {}

/// The pattern of one case that binds each argument in order: `.name(label: let _arg0, ...)`. An unlabeled argument binds without a label.
private func caseBinding(name: String, labels: [String?]) -> String {
    guard !labels.isEmpty else { return ".`\(name)`" }
    return ".`\(name)`(" + labels.enumerated().map { ($0.element.map { "\($0): " } ?? "") + "let _arg\($0.offset)" }
        .joined(separator: ", ") + ")"
}
