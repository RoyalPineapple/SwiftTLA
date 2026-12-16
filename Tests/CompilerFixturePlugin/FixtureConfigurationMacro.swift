import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompiler
import SwiftTLACompilerSupport

struct FixtureConfigurationMacro: MemberMacro, ExtensionMacro {
    static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
                          conformingTo _: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let typeParameters = ModelTypeParameters.enclosing(context.lexicalContext)
        guard let config = declaration.as(StructDeclSyntax.self) else { return [] }
        let fields = try AuthoredStateField.read(config, configuration: true, typeParameters: typeParameters)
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
        return [
            "struct Fields: Sendable { \(raw: handles) }",
            typeParameters.isEmpty
                ? "static let _parameters = CompilerFixtures._ConfigurationParameters { scope in\n\(raw: parameters) }"
                : "static var _parameters: CompilerFixtures._ConfigurationParameters<Fields> { .init { scope in\n\(raw: parameters) } }",
        ]
    }

    static func expansion(of _: AttributeSyntax, attachedTo _: some DeclGroupSyntax,
                          providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo _: [TypeSyntax],
                          in _: some MacroExpansionContext) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type): CompilerFixtures._FixtureConfigurationInputs {}")]
    }
}
