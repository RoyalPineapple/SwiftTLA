import SwiftTLA
import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

public protocol AuthoredConfigurationExpansion: MemberMacro, ExtensionMacro {}
extension AuthoredConfigurationExpansion {
    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                                 conformingTo _: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        // A generic type has no static stored properties, so a generic model's parameters are computed.
        let typeParameters = ModelTypeParameters.enclosing(context.lexicalContext)
        guard let config = declaration.as(StructDeclSyntax.self),
              let owner = node.arguments?.as(LabeledExprListSyntax.self)?.first?.expression.as(MemberAccessExprSyntax.self)?.base else { return [] }
        let fields = try AuthoredStateField.read(config, configuration: true, typeParameters: typeParameters)
        let constrained = fields.contains(where: \.hasExplicitDomain)
        let check = constrained ? "try " + owner.trimmedDescription + "._validateConfiguration(self)" : ""
        let arguments = fields.map { "`\($0.name)`: \($0.type)" }.joined(separator: ", ")
        let assignments = fields.map { "self.`\($0.name)` = `\($0.name)`" }.joined(separator: "\n")
        let handles = fields.map { "public let `\($0.name)`: SwiftTLA.ModelParameter<\($0.type)>" }.joined(separator: "\n")
        let register = try fields.enumerated().map { index, field in
            let label = field.displayLabel.map { "label: " + String(reflecting: $0) + ", " } ?? ""
            let formal = field.tlaName.map { "tlaName: " + String(reflecting: $0) + ", " } ?? ""
            guard let domain = field.configurationDomain?.trimmedDescription ?? field.implicitDomain?.swiftExpression else {
                throw SourceParseDiagnostic(message: "Missing Configuration domain.", source: field.name)
            }
            let expression: String
            switch field.domainDependency {
            case .keys(let input):
                expression = "Functions(from: _field\(input), to: \(domain))"
            case .expression(let input, let binder):
                expression = "{ \(binder) in \(domain) }(_field\(input))"
            case nil:
                expression = domain
            }
            return "let _field\(index) = scope.parameter(\(formal)as: \(field.type).self, in: \(expression), \(label)_name: \(String(reflecting: field.name)), _sourceOffset: \(field.identifier.positionAfterSkippingLeadingTrivia.utf8Offset), _sourceLength: \(field.identifier.trimmedLength.utf8Length))"
        }.joined(separator: "\n")
        let registered = fields.enumerated().map { $0.element.name + ": _field" + String($0.offset) }.joined(separator: ", ")
        let parameters = register + "\nreturn Fields(" + registered + ")"
        let bindings = fields.map { "SwiftTLA.Bind(Self._parameters.fields.`\($0.name)`, to: self.`\($0.name)`)" }.joined(separator: "\n")
        let names = fields.map { "\\\(config.name.text).\($0.identifier.text): \(String(reflecting: $0.displayLabel ?? $0.name))" }.joined(separator: ", ")
        return [
            "public static var displayNames: [PartialKeyPath<Self>: SwiftTLA.TLAValue.StringLiteralType] { [\(raw: names.isEmpty ? ":" : names)] }",
            "public init(\(raw: arguments)) \(raw: constrained ? "throws" : "") { \(raw: assignments)\n\(raw: check) }",
            "public struct Fields: Sendable { \(raw: handles) }",
            typeParameters.isEmpty
                ? "public static let _parameters = SwiftTLA._ConfigurationParameters { scope in\n\(raw: parameters) }"
                : "public static var _parameters: SwiftTLA._ConfigurationParameters<Fields> { .init { scope in\n\(raw: parameters) } }",
            "public static var modelCompilationIdentity: String? { \(owner)._configurationIdentity }",
            "public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { \(owner)._configurationFields }",
            "public func formalParameters() throws -> SwiftTLA.TLAStateProjection { try \(owner)._projectConfiguration(self) }",
            "fileprivate func _validation(_ name: SwiftTLA.TLAValue.StringLiteralType, label: SwiftTLA.TLAValue.StringLiteralType?) -> SwiftTLA.ValidationDeclaration { SwiftTLA.Validation(name, label: label) { \(raw: bindings) } }",
        ] + IdentityMembers.record(fields: fields.map(\.name), formalFields: IdentityMembers.fields(in: node))
    }

    public static func expansion(of _: AttributeSyntax, attachedTo _: some DeclGroupSyntax,
                                providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                                in _: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): SwiftTLA._AuthoredConfiguration {}")]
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
            throw SourceParseDiagnostic(message: "Use @TLADomain on a model Configuration field.", source: node.trimmedDescription)
        }
        return []
    }
}
