import SwiftBasicFormat
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompiler
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

/// The process is a declaration of control flow. Only its generated synchronous
/// turns run. Let Swift check linked calls against a message-only interface
/// without loading a service, running a task, or exposing the linked getter.
public protocol ProcessExpansion: FormalNameExpansion, ProcessWitnessExpansion {}
public protocol ProcessWitnessExpansion: BodyMacro {}

extension ProcessWitnessExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        providingBodyFor declaration: some DeclSyntaxProtocol & WithOptionalCodeBlockSyntax,
        in context: some MacroExpansionContext
    ) throws -> [CodeBlockItemSyntax] {
        guard let original = declaration.body else { return [] }
        // A body macro detaches these expressions from the enclosing model.
        // Expand instance-process words just as in the generated synchronous turn.
        let body: CodeBlockSyntax
        if let function = declaration.as(FunctionDeclSyntax.self),
           !function.modifiers.contains(where: { $0.name.text == "static" }) {
            GeneratedProcessWords.diagnose(original, outside: context.lexicalContext, in: context)
            body = GeneratedProcessWords(viewMode: .sourceAccurate).visit(original)
        } else {
            body = original
        }
        var services: [String: TokenSyntax] = [:]
        var parameters: [FunctionParameterSyntax] = []
        let projection = ServiceProjection(viewMode: .sourceAccurate)
        for call in Gate.linkedAwaits(in: body) {
            guard let token = call.receiver else { continue }
            let name = token.sourceIdentifierName
            if services[name] == nil {
                let parameter = context.makeUniqueName(name)
                services[name] = parameter
                let type: TypeSyntax = "any Self._SwiftTLAService_\(raw: name)"
                parameters.append(FunctionParameterSyntax(firstName: parameter, colon: .colonToken(trailingTrivia: .space), type: type))
            }
            projection.parameters[call.call.calledExpression.id] = services[name]
        }
        guard !parameters.isEmpty else { return Array(body.statements) }
        let inputs = parameters.enumerated().map { index, parameter in
            parameter.with(\.trailingComma, index + 1 == parameters.count ? nil : .commaToken(trailingTrivia: .space))
        }
        let result = declaration.as(FunctionDeclSyntax.self)?.signature.returnClause
        let witness = FunctionDeclSyntax(name: .identifier("_swiftTLACheckCalls"), signature: FunctionSignatureSyntax(
            parameterClause: FunctionParameterClauseSyntax(parameters: FunctionParameterListSyntax(inputs)),
            effectSpecifiers: FunctionEffectSpecifiersSyntax(
                asyncSpecifier: .keyword(.async), throwsClause: ThrowsClauseSyntax(throwsSpecifier: .keyword(.throws))),
            returnClause: result
        ), body: projection.visit(body))
        var items = [CodeBlockItemSyntax(item: .decl(DeclSyntax(witness)))]
        if result != nil { items.append("SwiftTLA._unavailableProcessCall()") }
        return items
    }
}

/// Qualify only the awaited method access. Even an explicit self.service
/// uses the typed parameter here, while ordinary field reads stay unavailable.
private final class ServiceProjection: SyntaxRewriter {
    var parameters: [SyntaxIdentifier: TokenSyntax] = [:]

    override func visit(_ node: MemberAccessExprSyntax) -> ExprSyntax {
        guard let parameter = parameters[node.id] else { return super.visit(node) }
        return ExprSyntax(node.with(\.base, ExprSyntax(DeclReferenceExprSyntax(baseName: parameter))))
    }
}

extension ModelExpansion {
    /// Include only result-bearing public inputs, never state, helpers or process turns.
    static func operationInterface(_ syntax: StructModelSyntax) -> [DeclSyntax] {
        let signatures = syntax.linkedOperations.map { method -> FunctionDeclSyntax in
            var method = method.trimmed
            method.attributes = []
            method.modifiers = []
            method.body = nil
            let parameters = method.signature.parameterClause.parameters.map { $0.with(\.attributes, []) }
            method.signature.parameterClause.parameters = FunctionParameterListSyntax(parameters)
            method.signature.effectSpecifiers = FunctionEffectSpecifiersSyntax(
                asyncSpecifier: .keyword(.async), throwsClause: ThrowsClauseSyntax(throwsSpecifier: .keyword(.throws)))
            return method
        }
        guard !signatures.isEmpty else { return [] }
        let operations = ProtocolDeclSyntax(modifiers: [DeclModifierSyntax(name: .keyword(.public))],
            name: .identifier("_LinkedOperations"), memberBlock: MemberBlockSyntax(members: MemberBlockItemListSyntax(
                signatures.map { MemberBlockItemSyntax(decl: $0, trailingTrivia: .newline) })))
        // The target writes this declaration directly, outside macro expansion.
        return [operations.formatted().cast(DeclSyntax.self)]
    }

    static func serviceInterfaces(_ system: WiredSystemSyntax.System, for services: Set<String>) -> [DeclSyntax] {
        (system.members + system.requirements).compactMap { member in
            guard member.isLinked, services.contains(member.handle) else { return nil }
            return "private typealias _SwiftTLAService_\(raw: member.handle) = \(raw: member.typeName)._LinkedOperations"
        }
    }
}
