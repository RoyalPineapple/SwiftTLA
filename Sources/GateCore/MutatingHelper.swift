import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    /// Whether a step or action runs `method` as a statement: a private instance method with a body and no result,
    /// `async`, typed `throws`, generic parameters, attributes or function parameters. It may write state if it is
    /// `mutating`, and say no with `try #when` if it `throws`. The turn's assertion sites, the statement reader and the
    /// native parser all ask this.
    package static func runsAsStatement(_ method: FunctionDeclSyntax) -> Bool {
        let modifiers = method.modifiers.map(\.name.tokenKind)
        return modifiers.contains(.keyword(.private)) && !modifiers.contains(.keyword(.static)) && !modifiers.contains(.keyword(.class))
            && method.signature.returnClause == nil && method.signature.effectSpecifiers?.asyncSpecifier == nil
            && (method.signature.effectSpecifiers?.throwsClause.map(Gate.throwsRefusal) ?? true)
            && method.genericParameterClause == nil && method.genericWhereClause == nil
            && method.attributes.isEmpty && method.body != nil
            && !method.signature.parameterClause.parameters.contains { parameter in
                let type = parameter.type.as(AttributedTypeSyntax.self)?.baseType ?? parameter.type
                return type.is(FunctionTypeSyntax.self)
            }
    }
}

/// A synchronous helper runs as part of the calling turn. Its arguments are evaluated once,
/// in the caller, before the helper binds its own names or changes the model.
struct MutatingHelper {
    struct Parameter {
        let label: String?
        let name: String
        let type: ModelType
    }

    let isMutating: Bool
    let parameters: [Parameter]
    let body: CodeBlockItemListSyntax

    init(_ function: FunctionDeclSyntax, expressions: ExprReader) throws(Refusal) {
        if let effects = function.signature.effectSpecifiers {
            if let async = effects.asyncSpecifier {
                throw expressions.refuse(async, "A helper runs inside its step's turn, so it is not `async`.")
            }
            if let clause = effects.throwsClause, let thrown = clause.type, !Gate.throwsRefusal(clause) {
                throw expressions.refuse(thrown, "A helper says no with `try #when`: write `throws(Refusal)`.")
            }
        }
        guard Gate.runsAsStatement(function), let code = function.body else {
            throw expressions.refuse(function.name, "Write a mutating helper as a private method with no result or generic parameters.")
        }
        let types = TypeReader(expressions: expressions)
        var parameters: [Parameter] = []
        for parameter in function.signature.parameterClause.parameters {
            let name = (parameter.secondName ?? parameter.firstName).text
            guard parameter.attributes.isEmpty, parameter.ellipsis == nil, parameter.defaultValue == nil,
                  !parameter.type.is(AttributedTypeSyntax.self), parameter.modifiers.isEmpty,
                  name != "_", !parameters.contains(where: { $0.name == name }) else {
                throw expressions.refuse(parameter, "A mutating helper takes named value parameters without defaults.")
            }
            let label = parameter.firstName.text == "_" ? nil : parameter.firstName.text
            parameters.append(Parameter(label: label, name: name, type: try types.read(parameter.type)))
        }
        isMutating = function.modifiers.contains { $0.name.tokenKind == .keyword(.mutating) }
        self.parameters = parameters
        body = code.statements
    }
}

extension StmtReader {
    /// Check unused helpers too. The temporary locals belong only to this validation.
    func checkMutations(in scope: Scope) throws(Refusal) {
        for name in mutations.keys.sorted() {
            guard let method = mutations[name] else { continue }
            var probe = scope
            probe.parameters = method.parameters.map { ($0.name, $0.type) }
            var reader = self
            reader.expanding.insert(name)
            _ = try reader.read(method.body, &probe)
        }
    }

    func mutation(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> [Stmt]? {
        let name: String
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName.text
        } else if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
                  access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            name = access.declName.baseName.text
        } else { return nil }
        guard let method = mutations[name] else { return nil }
        var reader = self
        guard reader.expanding.insert(name).inserted else {
            throw expressions.refuse(call, "The helper `\(name)` calls itself, directly or through another helper.")
        }
        guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.map({ $0.label?.text }) == method.parameters.map(\.label) else {
            throw expressions.refuse(call, "Pass each argument of `\(name)` with its declared label.")
        }
        var values: [Expr] = []
        for (argument, parameter) in zip(call.arguments, method.parameters) {
            let value = try expressions.read(argument.expression, &scope, expecting: parameter.type)
            guard value.type == parameter.type else {
                throw expressions.refuse(argument, "The parameter `\(parameter.name)` of `\(name)` takes a \(parameter.type).")
            }
            values.append(value)
        }
        return try scope.inHelper { (inner: inout Scope) throws(Refusal) -> [Stmt] in
            var body: [Stmt] = []
            for (parameter, value) in zip(method.parameters, values) {
                let id = inner.bind(parameter.name, parameter.type, at: value.span)
                body.append(.local(id, value, value.span))
            }
            return body + (try reader.read(method.body, &inner))
        }
    }
}
