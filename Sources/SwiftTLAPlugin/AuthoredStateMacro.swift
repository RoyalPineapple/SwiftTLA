import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct AuthoredStateMacro: MemberMacro, ExtensionMacro {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo _: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let state = declaration.as(StructDeclSyntax.self) else { return [] }
        let fields = try AuthoredStateField.read(state)
        let ranged = fields.filter { $0.initial == nil || $0.preferredInitial != nil }
        let effect = node.arguments?.as(LabeledExprListSyntax.self)?.first?.expression.as(MemberAccessExprSyntax.self)?.base?.trimmedDescription ?? "Never"
        let parameters = fields.map { "\($0.name): \($0.type)" + ($0.initial.map { " = " + $0.trimmedDescription } ?? "") }.joined(separator: ", ")
        let assignments = fields.map { "self.\($0.name) = \($0.name)" }.joined(separator: "\n")
        let handles = fields.map { "public let \($0.name): SwiftTLA.SharedVariable<\($0.type)>" }.joined(separator: "\n")
        func bindings(scoped: Bool, fixed: Bool = false) -> String { fields.map { field in
            let value = fixed ? field.fixedInitial : (field.preferredInitial == nil ? field.initial : nil)
            let argument: String
            if let value {
                argument = "initial: " + value.trimmedDescription
            } else if scoped {
                argument = "initializing: " + field.name
            } else if let preferred = field.preferredInitial {
                let supplied = "initially." + field.name
                let domain = field.type == "Int"
                    ? supplied + ".map { .oneOf(SwiftTLA.IntRange($0.lowerBound, through: $0.upperBound)) }"
                    : supplied
                argument = "initializing: " + domain + " ?? .value(" + preferred.trimmedDescription + ")"
            } else {
                argument = (field.type == "Int" ? "initiallyIn: initially." : "initializing: initially.") + field.name
            }
            let naming = field.tlaName.map { "tlaName: " + String(reflecting: $0) + ", " } ?? ""
            return "\(field.name): scope.sharedVar(_name: \(String(reflecting: field.name)), \(naming)\(argument))"
        }.joined(separator: ", ") }
        let keys = fields.map { "\\\(state.name.text).\($0.name): .init(swiftName: \(String(reflecting: $0.name)), formalName: \(String(reflecting: $0.tlaName ?? $0.name)))" }.joined(separator: ", ")
        let names = fields.map { "\\\(state.name.text).\($0.name): \(String(reflecting: $0.name))" }.joined(separator: ", ")
        var members: [DeclSyntax] = [
            "public init(\(raw: parameters)) { \(raw: assignments) }",
            "public struct Fields: Sendable { \(raw: handles) }",
            "public typealias Effects = \(raw: effect)",
            "public static func _fields(in scope: SwiftTLA.SpecificationScope, initially: InitialDomains) -> Fields { Fields(\(raw: bindings(scoped: false))) }",
            "public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { [\(raw: keys.isEmpty ? ":" : keys)] }",
            "public static var displayNames: [PartialKeyPath<Self>: String] { [\(raw: names.isEmpty ? ":" : names)] }",
        ]
        if fields.first?.preferredInitial != nil {
            members.append("public static func _fields(in scope: SwiftTLA.SpecificationScope, initially: Void) -> Fields { Fields(\(raw: bindings(scoped: false, fixed: true))) }")
        }
        if ranged.isEmpty { members.append("public typealias InitialDomains = Void") }
        else {
            func domainType(_ field: AuthoredStateField) -> String { field.type == "Int" ? "ClosedRange<Int>" : "SwiftTLA.FieldInitialValue<\(field.type)>" }
            let properties = ranged.map { "public let \($0.name): \(domainType($0))" + ($0.preferredInitial == nil ? "" : "?") }.joined(separator: "\n")
            let parameters = ranged.map { "\($0.name): \(domainType($0))" + ($0.preferredInitial == nil ? "" : "? = nil") }.joined(separator: ", ")
            let assignments = ranged.map { "self.\($0.name) = \($0.name)" }.joined(separator: "\n")
            let initialFields = ranged.map { "\($0.name): SwiftTLA.FieldInitialValue<\($0.type)>" + ($0.preferredInitial.map { " = .value(" + $0.trimmedDescription + ")" } ?? "") }.joined(separator: ", ")
            members.append("public static func initially(in scope: SwiftTLA.SpecificationScope, \(raw: initialFields)) -> Fields { Fields(\(raw: bindings(scoped: true))) }")
            members.append("public struct InitialDomains: Sendable { \(raw: properties)\n public init(\(raw: parameters)) { \(raw: assignments) } }")
        }
        return members
    }

    public static func expansion(of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
                                 providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                                 in context: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): SwiftTLA._AuthoredModelState {}")]
    }
}

/// The enclosing authored state macro reads this field's spelling.
public struct FormalNameMacro: PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        if declaration.is(EnumCaseDeclSyntax.self),
           let action = context.lexicalContext.first?.as(EnumDeclSyntax.self),
           action.name.text == "Action" || action.attributes.contains(where: {
               $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("_TLAActionPayloads") == true
           }) { return [] }
        guard declaration.is(VariableDeclSyntax.self),
              let containingType = context.lexicalContext.first?.as(StructDeclSyntax.self),
              context.lexicalContext.dropFirst().contains(where: { $0.is(StructDeclSyntax.self) || $0.is(EnumDeclSyntax.self) }) else {
            throw SourceParseDiagnostic(message: "Use @TLAName on a nested model State field.", source: node.trimmedDescription)
        }
        guard containingType.attributes.contains(where: {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.hasSuffix("_TLAState") == true
        }) || ["State", "Configuration"].contains(containingType.name.text) else {
            throw SourceParseDiagnostic(message: "Use @TLAName on an authored State field.", source: node.trimmedDescription)
        }
        return []
    }
}
