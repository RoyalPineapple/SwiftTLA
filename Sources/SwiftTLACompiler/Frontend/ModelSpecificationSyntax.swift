import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax

package enum ModelSpecificationSyntax {
    package typealias Specification = (name: String, closure: ClosureExprSyntax, effects: String?, header: SpecTypeHeader?)

    package enum Failure: Error {
        case nonLiteralSpecification, dynamicModuleName, multipleEffectDeclarations
    }

    package static func algorithmBody(_ call: FunctionCallExprSyntax) -> ClosureExprSyntax? {
        call.trailingClosure ?? call.arguments.first(where: { $0.label?.text == "scoped" })?.expression.as(ClosureExprSyntax.self)
    }

    package static func parameterNames(in closure: ClosureExprSyntax) -> [String] {
        func spelling(_ token: TokenSyntax) -> String { token.identifier?.name ?? token.text }
        switch closure.signature?.parameterClause {
        case .simpleInput(let list): return list.map { spelling($0.name) }
        case .parameterClause(let clause): return clause.parameters.map { spelling($0.secondName ?? $0.firstName) }
        case nil: return []
        }
    }

    package static func find(in members: MemberBlockItemListSyntax, defaultName: String? = nil) throws(Failure) -> Specification? {
        let declarations = members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter {
            $0.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "spec" }
        }
        guard let declaration = declarations.first else { return nil }
        guard declarations.count == 1,
              declaration.modifiers.contains(where: { $0.name.text == "static" }),
              declaration.bindings.count == 1,
              let binding = declaration.bindings.first else { throw Failure.nonLiteralSpecification }
        if let initializer = binding.initializer {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), binding.accessorBlock == nil,
                  let source = try specMacroSource(from: initializer.value, defaultName: defaultName)
            else { throw Failure.nonLiteralSpecification }
            return source
        }
        let expression = singleGetterExpression(binding)
        guard let source = try specMacroSource(from: expression, defaultName: defaultName) else {
            throw Failure.nonLiteralSpecification
        }
        return source
    }

    static func singleGetterExpression(_ binding: PatternBindingSyntax) -> ExprSyntax? {
        guard let accessors = binding.accessorBlock?.accessors else { return nil }
        let statements: CodeBlockItemListSyntax
        if let body = accessors.as(CodeBlockItemListSyntax.self) {
            statements = body
        } else if let getters = accessors.as(AccessorDeclListSyntax.self),
                  getters.count == 1,
                  let getter = getters.first,
                  getter.accessorSpecifier.tokenKind == .keyword(.get),
                  getter.effectSpecifiers == nil,
                  let body = getter.body {
            statements = body.statements
        } else {
            return nil
        }
        guard statements.count == 1, let statement = statements.first else {
            return nil
        }
        let expression: ExprSyntax?
        if case .expr(let value) = statement.item {
            expression = value
        } else {
            expression = statement.item.as(ReturnStmtSyntax.self)?.expression
        }
        return expression
    }

    private static func specMacroSource(from expression: ExprSyntax?, defaultName: String?) throws(Failure) -> Specification? {
        guard let macro = expression?.as(MacroExpansionExprSyntax.self),
              macro.macroName.text == "spec" else { return nil }
        guard macro.additionalTrailingClosures.isEmpty else {
            throw Failure.nonLiteralSpecification
        }
        let arguments = macro.arguments
        if arguments.lazy.filter({ $0.label?.text == "effects" }).count > 1 { throw Failure.multipleEffectDeclarations }
        let trailingClosure = macro.trailingClosure
        if let header = try? SpecTypeHeader.read(arguments), let trailingClosure, let name = header.name ?? defaultName {
            return (name, trailingClosure, header.effects.map { $0 + "Requests" }, header)
        }
        if arguments.count == 1, arguments.first?.label?.text == "effects", let defaultName, let trailingClosure,
           let metatype = arguments.first?.expression.as(MemberAccessExprSyntax.self),
           metatype.declName.baseName.text == "self", let type = metatype.base?.as(DeclReferenceExprSyntax.self),
           parameterNames(in: trailingClosure).count == 2 {
            return (defaultName, trailingClosure, type.baseName.text, nil)
        }
        if arguments.isEmpty, let trailingClosure, let defaultName {
            return (defaultName, trailingClosure, nil, nil)
        }
        guard let first = arguments.first,
              first.label == nil,
              let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
            throw Failure.dynamicModuleName
        }
        if arguments.count == 1, let trailingClosure {
            return (name, trailingClosure, nil, nil)
        }
        if arguments.count == 2, trailingClosure == nil,
           let last = arguments.last,
           last.label == nil || last.label?.text == "scoped",
           let closure = last.expression.as(ClosureExprSyntax.self) {
            return (name, closure, nil, nil)
        }
        throw Failure.nonLiteralSpecification
    }
}
