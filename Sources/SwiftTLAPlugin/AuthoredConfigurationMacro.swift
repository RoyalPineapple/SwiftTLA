import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public struct AuthoredConfigurationMacro: MemberMacro, ExtensionMacro {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                conformingTo _: [TypeSyntax], in _: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let config = declaration.as(StructDeclSyntax.self),
              let owner = node.arguments?.as(LabeledExprListSyntax.self)?.first?.expression.as(MemberAccessExprSyntax.self)?.base else { return [] }
        let fields = try AuthoredStateField.read(config, configuration: true)
        let constrained = fields.contains(where: \.hasExplicitDomain)
        let check = constrained ? "try " + owner.trimmedDescription + "._validateConfiguration(self)" : ""
        let arguments = fields.map { "`\($0.name)`: \($0.type)" }.joined(separator: ", ")
        let assignments = fields.map { "self.`\($0.name)` = `\($0.name)`" }.joined(separator: "\n")
        let handles = fields.map { "public let `\($0.name)`: SwiftTLA.ModelParameter<\($0.type)>" }.joined(separator: "\n")
        let register = try fields.enumerated().map { index, field in
            let formal = field.tlaName.map { "tlaName: " + String(reflecting: $0) + ", " } ?? ""
            guard let domain = field.configurationDomain?.trimmedDescription ?? field.implicitDomain?.swiftExpression else {
                throw SourceParseDiagnostic(message: "Missing Configuration domain.", source: field.name)
            }
            let expression = field.domainKeysIndex.map { "Functions(from: _field" + String($0) + ", to: " + domain + ")" } ?? domain
            return "let _field\(index) = scope.parameter(\(formal)as: \(field.type).self, in: \(expression), _name: \(String(reflecting: field.name)))"
        }.joined(separator: "\n")
        let registered = fields.enumerated().map { $0.element.name + ": _field" + String($0.offset) }.joined(separator: ", ")
        let bindings = fields.map { "SwiftTLA.Bind(Self._parameters.fields.`\($0.name)`, to: self.`\($0.name)`)" }.joined(separator: "\n")
        return [
            "public init(\(raw: arguments)) \(raw: constrained ? "throws" : "") { \(raw: assignments)\n\(raw: check) }",
            "public struct Fields: Sendable { \(raw: handles) }",
            "public static let _parameters = SwiftTLA._ConfigurationParameters { scope in\n\(raw: register)\nreturn Fields(\(raw: registered)) }",
            "public static var modelCompilationIdentity: String? { \(owner)._configurationIdentity }",
            "public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { \(owner)._configurationFields }",
            "public func formalParameters() throws -> SwiftTLA.TLAStateProjection { try \(owner)._projectConfiguration(self) }",
            "fileprivate func _validation(_ name: String, label: String?) -> SwiftTLA.ValidationDeclaration { SwiftTLA.Validation(name, label: label) { \(raw: bindings) } }",
        ]
    }

    public static func expansion(of _: AttributeSyntax, attachedTo _: some DeclGroupSyntax,
                                providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                                in _: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): SwiftTLA._AuthoredConfiguration {}")]
    }
}

public struct ConfigurationDomainMacro: PeerMacro {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard declaration.is(VariableDeclSyntax.self),
              let owner = context.lexicalContext.first?.as(StructDeclSyntax.self), owner.name.text == "Configuration",
              context.lexicalContext.dropFirst().contains(where: { $0.is(EnumDeclSyntax.self) || $0.is(StructDeclSyntax.self) }) else {
            throw SourceParseDiagnostic(message: "Use @TLADomain on a model Configuration field.", source: node.trimmedDescription)
        }
        return []
    }
}
