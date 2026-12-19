import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// `xs.first`, `xs.first(where: p)` or `xs.first { p }` on a Swift `Set` or `Dictionary` (or its `keys` or
    /// `values`) in a model body: two equal sets can list their members in different orders, so the member is not
    /// fixed, while TLA+ and TLC pick one fixed member. `#choose(from:) { test }` is the one way to pick it.
    ///
    /// The receiver must be one whose Swift type the reader knows from a declaration: a state field or a configuration
    /// field declared as `Set` or `Dictionary`, or a `Set(...)` built in place. Every other receiver, among them an
    /// `Array`, a range, a `FormalSet` and a local binding, is left as before.
    func unorderedFirst(_ expression: ExprSyntax, scope: TypedFacadeScope) -> SourceParseDiagnostic? {
        guard decodesHelperBody else { return nil }
        var expression = unparenthesized(expression)
        while true {
            if let unwrap = expression.as(ForceUnwrapExprSyntax.self) {
                expression = unparenthesized(unwrap.expression)
            } else if let chain = expression.as(OptionalChainingExprSyntax.self) {
                expression = unparenthesized(chain.expression)
            } else {
                break
            }
        }
        let member: MemberAccessExprSyntax
        if let call = expression.as(FunctionCallExprSyntax.self),
           let called = call.calledExpression.as(MemberAccessExprSyntax.self) {
            member = called
        } else if let access = expression.as(MemberAccessExprSyntax.self) {
            member = access
        } else {
            return nil
        }
        guard member.declName.baseName.text == "first", let receiver = member.base,
              let kind = unorderedCollectionKind(receiver, scope: scope) else { return nil }
        return SourceParseDiagnostic(
            message: "A \(kind) has no first member: its order can change between runs. "
                + "Use `#choose(from:) { test }` to pick one fixed member.",
            source: expression,
            expected: "#choose(from: \(receiver.trimmedDescription)) { test }",
            nextSafeAction: "Replace `.first` with `#choose(from:) { test }`, which picks the passing member that comes first "
                + "in the canonical order of values.")
    }

    /// "Set" or "Dictionary" when the reader knows from a declaration that `receiver` is a Swift `Set` or `Dictionary`,
    /// or the `keys` or `values` of such a dictionary.
    private func unorderedCollectionKind(_ receiver: ExprSyntax, scope: TypedFacadeScope) -> String? {
        let receiver = unparenthesized(receiver)
        if let member = receiver.as(MemberAccessExprSyntax.self), let base = member.base,
           ["keys", "values"].contains(member.declName.baseName.text),
           unorderedCollectionKind(base, scope: scope) == "Dictionary" {
            return "Dictionary"
        }
        if let call = receiver.as(FunctionCallExprSyntax.self), isCollectionConstructor(call, named: "Set", scope: scope),
           Self.sourceTypePath(call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression
               ?? call.calledExpression)?.last == "Set" {
            return "Set"
        }
        switch declaredSwiftType(receiver, scope: scope) {
        case .swiftSet?: return "Set"
        case .swiftDictionary?: return "Dictionary"
        default: return nil
        }
    }

    /// The Swift type written on the state or configuration field that `expression` names, if it names one.
    private func declaredSwiftType(_ expression: ExprSyntax, scope: TypedFacadeScope) -> AuthoredSwiftType? {
        if let named = authoredField(expression, scope: scope) { return stateFieldType(named: named.0) }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            if let field = scope.declaredField(for: reference) { return stateFieldType(named: field) }
            guard case .parameter(let input)? = scope.value(for: reference) else { return nil }
            return configurationFieldType(named: reference.baseName.sourceIdentifierName, input: input)
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        let name = member.declName.baseName.sourceIdentifierName
        if let input = configurationParameter(expression, in: scope)?.reference {
            return configurationFieldType(named: name, input: input)
        }
        // `self.members` in a struct model names the configuration field even where a local shadows `members`.
        guard authoredState.namesFieldsBare, base.baseName.tokenKind == .keyword(.self),
              let input = configurationParameters[name]?.reference else { return nil }
        return configurationFieldType(named: name, input: input)
    }

    private func stateFieldType(named name: String) -> AuthoredSwiftType? {
        authoredStateFields.first(where: { $0.field.name == name })?.authored
    }

    private func configurationFieldType(named name: String, input: ParameterReference) -> AuthoredSwiftType? {
        guard configurationParameters[name]?.reference == input,
              let field = configurationFields.first(where: { $0.name == name }) else { return nil }
        return try? field.authoredSwiftType(using: sourceTypeResolver)
    }
}
