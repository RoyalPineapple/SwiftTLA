import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Values of an authored enum whose cases carry payloads: a case, written `.node(left, key, right)` or `.leaf`, is a
/// record tagged with the case name; a `switch` over such a value is a `CASE` on the tag with a binding for each
/// payload value that a pattern names.
extension ParserSession {
    /// The variant an expression constructs or reads, or nil when it is not one.
    func decodeVariantExpression(_ expression: ExprSyntax, scope: TypedFacadeScope,
                                 expectedType: CompiledValueType?) -> StateExpr?? {
        if let name = variantOfAllValues(expression) {
            algorithmParseFailure = Self.variantDomainRule(name)
            return .some(nil)
        }
        if let choice = expression.as(SwitchExprSyntax.self) {
            return .some(decodeVariantSwitch(choice, scope: scope))
        }
        if let choice = expression.as(IfExprSyntax.self), let conditional = Self.variantConditional(choice) {
            return .some(decodeVariantConditional(conditional, scope: scope))
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let variant = variantOwning(member, expectedType: expectedType, scope: scope) {
            return .some(decodeVariantCase(variant, member.declName.baseName.sourceIdentifierName, call: call, scope: scope))
        }
        if let member = expression.as(MemberAccessExprSyntax.self),
           let variant = variantOwning(member, expectedType: expectedType, scope: scope) {
            return .some(decodeVariantCase(variant, member.declName.baseName.sourceIdentifierName, call: nil, scope: scope))
        }
        return .none
    }

    /// Decision 3: a value of an enum with payloads has no finite domain of its own, since a recursive one has
    /// infinitely many values (every tree). A start chosen from "any tree" names its values.
    static func variantDomainRule(_ name: String) -> String {
        "\(name) has no finite domain of all its values: an enum with payloads can hold itself, so it can have "
            + "infinitely many values. Choose a starting value from an explicit finite domain, a literal set or array "
            + "of values, or build the value in the steps."
    }

    /// `Tree.all`, the domain of every value of a variant: the variant's name.
    func variantOfAllValues(_ expression: ExprSyntax) -> String? {
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "all",
              let base = member.base, let name = Self.sourceTypePath(base)?.last,
              sourceTypeResolver.enums.variants[name] != nil || sourceTypes.variants[name] != nil else { return nil }
        return name
    }

    /// The type of a variant expression, for the parser's own inference.
    func variantValueType(_ expression: ExprSyntax, scope: TypedFacadeScope) -> CompiledValueType? {
        let member = expression.as(FunctionCallExprSyntax.self)?.calledExpression.as(MemberAccessExprSyntax.self)
            ?? expression.as(MemberAccessExprSyntax.self)
        guard let member, let variant = variantOwning(member, expectedType: nil, scope: scope) else { return nil }
        return .named(variant.name)
    }

    /// The variant whose case `member` names: the expected variant when it has the case, `Tree.node` by its type
    /// name, or the one variant of the model with a case of that name.
    private func variantOwning(_ member: MemberAccessExprSyntax, expectedType: CompiledValueType?,
                               scope: TypedFacadeScope) -> CompiledVariantType? {
        let variants = sourceTypeResolver.enums.variants
        guard !variants.isEmpty else { return nil }
        let caseName = member.declName.baseName.sourceIdentifierName
        if let base = member.base {
            if let reference = base.as(DeclReferenceExprSyntax.self), scope.containsBinding(named: reference.baseName.text) {
                return nil
            }
            guard let name = Self.sourceTypePath(base)?.last, let variant = variants[name],
                  variant.variantCase(named: caseName) != nil else { return nil }
            return variant
        }
        if case .named(let name)? = expectedType, let variant = variants[name], variant.variantCase(named: caseName) != nil {
            return variant
        }
        let owners = variants.values.filter { $0.variantCase(named: caseName) != nil }
        guard owners.count == 1, let owner = owners.first else {
            if owners.count > 1 {
                algorithmParseFailure = algorithmParseFailure ?? "The case `.\(caseName)` belongs to "
                    + owners.map(\.name).sorted().joined(separator: " and ") + "; write the type, as in `"
                    + "\(owners.map(\.name).sorted()[0]).\(caseName)`."
            }
            return nil
        }
        // A case of a raw-value enum with the same name keeps its meaning.
        guard !sourceTypes.enums.contains(where: { $0.value(named: caseName) != nil }) else { return nil }
        return owner
    }

    /// `.node(left, key, right)` or `.leaf`: the case's tagged record, typed as its enum.
    private func decodeVariantCase(_ variant: CompiledVariantType, _ caseName: String, call: FunctionCallExprSyntax?,
                                   scope: TypedFacadeScope) -> StateExpr? {
        guard let declared = variant.variantCase(named: caseName) else { return nil }
        let arguments = Array(call?.arguments ?? [])
        guard call?.trailingClosure == nil, call?.additionalTrailingClosures.isEmpty ?? true,
              arguments.count == declared.payload.count, call != nil || declared.payload.isEmpty else {
            algorithmParseFailure = algorithmParseFailure ?? "\(variant.name).\(caseName) takes "
                + "\(declared.payload.count) payload values."
            return nil
        }
        var values: [StateExpr] = []
        for (index, argument) in arguments.enumerated() {
            guard argument.label?.sourceIdentifierName == declared.labels?[index] else {
                algorithmParseFailure = algorithmParseFailure ?? "\(variant.name).\(caseName) labels its payload "
                    + (declared.labels.map { $0.joined(separator: ":, ") + ":" } ?? "with no labels") + "."
                return nil
            }
            guard let value = decodeTypedFacadeValue(argument.expression, scope: scope,
                expectedType: declared.payload[index]) else { return nil }
            values.append(value)
        }
        var fields: [StateRecordExpression.Field] = [.init(name: declared.tagField, value: .value(.string(declared.tag)))]
        if let labels = declared.labels {
            fields += zip(labels, values).map { .init(name: $0, value: $1) }
        } else if !values.isEmpty {
            fields.append(.init(name: CompiledVariantCase.valuesField, value: .tupleLiteral(values)))
        }
        return .recordLiteral(.init(orderedFields: fields, nativeType: .named(variant.name)))
    }

    /// `switch value { case .leaf: a; case .node(let left, _, let right): b }`, with one expression for each case.
    private func decodeVariantSwitch(_ choice: SwitchExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        func failure(_ reason: String) -> StateExpr? {
            algorithmParseFailure = algorithmParseFailure ?? reason
            return nil
        }
        guard case .named(let typeName)? = typedFacadeValueType(choice.subject, scope: scope),
              let variant = sourceTypeResolver.enums.variants[typeName] else {
            return failure("A `switch` reads a value of an enum whose cases carry payloads.")
        }
        guard let subject = decodeTypedFacadeValue(choice.subject, scope: scope) else { return nil }
        var arms: [StateVariantArm] = []
        var otherwise: StateExpr?
        for item in choice.cases {
            guard let branch = item.as(SwitchCaseSyntax.self) else {
                return failure("A `switch` over \(typeName) has no `#if` among its cases.")
            }
            guard let bodySyntax = Self.singleExpression(in: branch.statements) else {
                return failure("Each case of a `switch` over \(typeName) is one expression.")
            }
            if branch.label.is(SwitchDefaultLabelSyntax.self) {
                guard let body = decodeTypedFacadeValue(bodySyntax, scope: scope) else { return nil }
                otherwise = body
                continue
            }
            guard let label = branch.label.as(SwitchCaseLabelSyntax.self),
                  label.caseItems.allSatisfy({ $0.whereClause == nil }) else {
                return failure("Each case of a `switch` over \(typeName) names its cases, as in `case .node(let left, _, let right):` "
                    + "or `case .leaf, .empty:`, with no `where`.")
            }
            // `case .commit, .abort:` is one arm for each case it names, each with the same value.
            for caseItem in label.caseItems {
                guard let pattern = variantPattern(caseItem.pattern),
                      let declared = matchedVariantCase(pattern, of: variant) else {
                    return failure(algorithmParseFailure ?? "Each case of a `switch` over \(typeName) names one of its cases, "
                        + "as in `case .node(let left, _, let right):`.")
                }
                guard !pattern.payload.contains(where: { if case .compared = $0 { true } else { false } }) else {
                    return failure("A case of a `switch` over \(typeName) binds or ignores each payload value, as in "
                        + "`case .node(let left, _, _):`; compare a bound value in the case's expression.")
                }
                guard !arms.contains(where: { $0.caseName == pattern.caseName }) else {
                    return failure("A `switch` over \(typeName) names the case `\(pattern.caseName)` twice.")
                }
                let bindings = pattern.bindings(declared)
                var bodyScope = scope
                for (name, type) in zip(bindings, declared.payload) {
                    guard let name else { continue }
                    bodyScope = bodyScope.extending(binding: name, to: .variable(name), shape: type)
                }
                guard let body = decodeTypedFacadeValue(bodySyntax, scope: bodyScope) else { return nil }
                arms.append(.init(caseName: pattern.caseName, labels: declared.labels, bindings: bindings, body: body,
                    tag: declared.tag, tagField: declared.tagField))
            }
        }
        // `default` stands for each case the switch does not name, in declaration order.
        for declared in variant.cases where !arms.contains(where: { $0.caseName == declared.name }) {
            guard let otherwise else {
                return failure("A `switch` over \(typeName) handles every case; `.\(declared.name)` is missing.")
            }
            arms.append(.init(caseName: declared.name, labels: declared.labels,
                bindings: Array(repeating: nil, count: declared.payload.count), body: otherwise,
                tag: declared.tag, tagField: declared.tagField))
        }
        let order = variant.cases.map(\.name)
        arms.sort { order.firstIndex(of: $0.caseName)! < order.firstIndex(of: $1.caseName)! }
        return .variantSwitch(subject, arms)
    }

    /// One case pattern: `.leaf`, `.node(let left, _, let right)`, `let .node(left, _, right)` or `.vote(_, i, .prepared)`.
    func variantPattern(_ pattern: PatternSyntax) -> VariantCasePattern? {
        var pattern = pattern
        var bindsAll = false
        if let binding = pattern.as(ValueBindingPatternSyntax.self), binding.bindingSpecifier.text == "let" {
            bindsAll = true
            pattern = binding.pattern
        }
        guard let expression = pattern.as(ExpressionPatternSyntax.self)?.expression else { return nil }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return .init(caseName: member.declName.baseName.sourceIdentifierName, payload: [], bare: true)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        var payload: [VariantSubpattern] = []
        for argument in call.arguments {
            guard argument.label == nil else { return nil }
            let value = argument.expression
            let inner = value.as(PatternExprSyntax.self)?.pattern
            if value.is(DiscardAssignmentExprSyntax.self) || inner?.is(WildcardPatternSyntax.self) == true {
                payload.append(.ignored)
            } else if bindsAll, let name = inner?.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName {
                // Under `case let`, each name is a binding.
                payload.append(.bound(name))
            } else if let binding = inner?.as(ValueBindingPatternSyntax.self) {
                guard !bindsAll, binding.bindingSpecifier.text == "let",
                      let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName
                else { return nil }
                payload.append(.bound(name))
            } else if inner == nil {
                // Swift's expression pattern: the payload value equals this value (`~=`).
                payload.append(.compared(value))
            } else {
                return nil
            }
        }
        return .init(caseName: member.declName.baseName.sourceIdentifierName, payload: payload, bare: false)
    }

    /// The case of `variant` that `pattern` names, when the pattern matches its payload's size.
    func matchedVariantCase(_ pattern: VariantCasePattern, of variant: CompiledVariantType) -> CompiledVariantCase? {
        guard let declared = variant.variantCase(named: pattern.caseName) else {
            algorithmParseFailure = algorithmParseFailure ?? "\(variant.name) has no case `\(pattern.caseName)`."
            return nil
        }
        guard pattern.payload.count == declared.payload.count || pattern.bare else {
            algorithmParseFailure = algorithmParseFailure ?? "The pattern `.\(pattern.caseName)` names "
                + "\(pattern.payload.count) payload values; the case carries \(declared.payload.count)."
            return nil
        }
        return declared
    }

    /// The one expression of a `case` body or a helper body: `a`, `return a`.
    static func singleExpression(in statements: CodeBlockItemListSyntax) -> ExprSyntax? {
        guard statements.count == 1, let statement = statements.first else { return nil }
        switch statement.item {
        case .expr(let expression): return expression
        case .stmt(let statement):
            if let returned = statement.as(ReturnStmtSyntax.self) { return returned.expression }
            return statement.as(ExpressionStmtSyntax.self)?.expression
        default: return nil
        }
    }
}

/// One payload value of a case pattern: ignored (`_`), bound to a new name (`let x`), or compared with a value of
/// the enclosing scope (`i`, `.prepared`), which is Swift's expression pattern.
enum VariantSubpattern {
    case ignored
    case bound(String)
    case compared(ExprSyntax)
}

/// A case pattern over an enum with payloads: the case and what it does with each payload value. A bare pattern
/// (`.node`) names the case and none of its payload.
struct VariantCasePattern {
    let caseName: String
    let payload: [VariantSubpattern]
    let bare: Bool

    /// The name each payload value of `declared` is bound to, nil for one the pattern does not bind.
    func bindings(_ declared: CompiledVariantCase) -> [String?] {
        guard !bare else { return Array(repeating: nil, count: declared.payload.count) }
        return payload.map { if case .bound(let name) = $0 { name } else { nil } }
    }
}
