import SwiftTLA
import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public protocol AuthoredConfigurationExpansion: MemberMacro, ExtensionMacro {}
extension AuthoredConfigurationExpansion {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo _: [TypeSyntax], in _: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let config = declaration.as(StructDeclSyntax.self),
              let owner = node.arguments?.as(LabeledExprListSyntax.self)?.first?.expression.as(MemberAccessExprSyntax.self)?.base else { return [] }
        let fields = try AuthoredStateField.read(config, configuration: true)
        let constrained = fields.contains(where: \.hasExplicitDomain)
        let check = constrained ? "try " + owner.trimmedDescription + "._validateConfiguration(self)" : ""
        let arguments = fields.map { "`\($0.name)`: \($0.type)" }.joined(separator: ", ")
        let assignments = fields.map { "self.`\($0.name)` = `\($0.name)`" }.joined(separator: "\n")
        let names = fields.map { "\\\(config.name.text).\($0.identifier.text): \(String(reflecting: $0.displayLabel ?? $0.name))" }.joined(separator: ", ")
        // Each field read back from its formal value, by the formal name the owner gives it.
        let restoredFields = fields.enumerated().map { index, field in
            "let _read\(index) = SwiftTLA._restoredSetting(projection, _formal[\\Self.\(field.identifier.text)]?.formalName, as: (\(field.type)).self)"
        }
        let restoredCheck = fields.isEmpty ? "" : "guard " + fields.indices.map { "let `\(fields[$0].name)` = _read\($0)" }.joined(separator: ", ") + " else { return nil }"
        let restoredArguments = fields.map { "`\($0.name)`: `\($0.name)`" }.joined(separator: ", ")
        let restored = """
            public static func _restored(from projection: SwiftTLA.TLAStateProjection) throws -> Self? {
                \(fields.isEmpty ? "" : "let _formal = \(owner)._configurationFields")
                \(restoredFields.joined(separator: "\n"))
                \(restoredCheck)
                return \(constrained ? "try " : "")Self(\(restoredArguments))
            }
            """
        return [
            "public static var displayNames: [PartialKeyPath<Self>: SwiftTLA.TLAValue.StringLiteralType] { [\(raw: names.isEmpty ? ":" : names)] }",
            "public init(\(raw: arguments)) \(raw: constrained ? "throws" : "") { \(raw: assignments)\n\(raw: check) }",
            "public static var modelCompilationIdentity: String? { \(owner)._configurationIdentity }",
            "public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { \(owner)._configurationFields }",
            "public func formalParameters() throws -> SwiftTLA.TLAStateProjection { try \(owner)._projectConfiguration(self) }",
            "\(raw: restored)"
        ] + IdentityMembers.record(fields: fields.map(\.name), formalFields: IdentityMembers.fields(in: node))
    }

    public static func expansion(of _: AttributeSyntax, attachedTo _: some DeclGroupSyntax,
                                providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                                in _: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): SwiftTLA.GeneratedModelConfiguration {}")]
    }
}

public protocol ConfigurationDomainExpansion: PeerMacro {}
extension ConfigurationDomainExpansion {
    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let owner = context.lexicalContext.first?.as(StructDeclSyntax.self)
        // A struct model's `let` input, and the Configuration that `@TLAModel` generates from it (whose lexical
        // context stops at the generated struct, so it is known by its `@_TLAConfiguration` attribute).
        let structModelInput = isTLAModelStruct(owner.map(Syntax.init))
            || owner?.attributes.contains(where: {
                $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "_TLAConfiguration"
            }) == true
        guard declaration.is(VariableDeclSyntax.self), let owner, structModelInput || (owner.name.text == "Configuration"
              && context.lexicalContext.dropFirst().contains(where: { $0.is(EnumDeclSyntax.self) || $0.is(StructDeclSyntax.self) })) else {
            throw SourceParseDiagnostic(message: "Use @\(node.attributeName.trimmedDescription) on a configuration `let` of a "
                + "@TLAModel struct.", source: node.trimmedDescription)
        }
        return []
    }
}
