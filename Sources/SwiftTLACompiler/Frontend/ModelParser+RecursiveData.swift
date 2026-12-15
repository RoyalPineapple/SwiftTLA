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
            guard let label = branch.label.as(SwitchCaseLabelSyntax.self), label.caseItems.count == 1,
                  let caseItem = label.caseItems.first, caseItem.whereClause == nil,
                  let pattern = variantPattern(caseItem.pattern) else {
                return failure("Each case of a `switch` over \(typeName) names one case, as in `case .node(let left, _, let right):`, "
                    + "with no `where`.")
            }
            guard let declared = variant.variantCase(named: pattern.caseName) else {
                return failure("\(typeName) has no case `\(pattern.caseName)`.")
            }
            guard pattern.bindings.count == declared.payload.count || (pattern.bindings.isEmpty && pattern.bare) else {
                return failure("The pattern `.\(pattern.caseName)` binds \(pattern.bindings.count) values; the case carries "
                    + "\(declared.payload.count).")
            }
            guard !arms.contains(where: { $0.caseName == pattern.caseName }) else {
                return failure("A `switch` over \(typeName) names the case `\(pattern.caseName)` twice.")
            }
            var bodyScope = scope
            for (name, type) in zip(pattern.bindings, declared.payload) {
                guard let name else { continue }
                bodyScope = bodyScope.extending(binding: name, to: .variable(name), shape: type)
            }
            guard let body = decodeTypedFacadeValue(bodySyntax, scope: bodyScope) else { return nil }
            let bindings = pattern.bindings.count == declared.payload.count
                ? pattern.bindings : Array(repeating: nil, count: declared.payload.count)
            arms.append(.init(caseName: pattern.caseName, labels: declared.labels, bindings: bindings, body: body,
                tag: declared.tag, tagField: declared.tagField))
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

    /// One case pattern: `.leaf`, `.node(let left, _, let right)` or `let .node(left, _, right)`.
    private func variantPattern(_ pattern: PatternSyntax) -> (caseName: String, bindings: [String?], bare: Bool)? {
        var pattern = pattern
        var bindsAll = false
        if let binding = pattern.as(ValueBindingPatternSyntax.self), binding.bindingSpecifier.text == "let" {
            bindsAll = true
            pattern = binding.pattern
        }
        guard let expression = pattern.as(ExpressionPatternSyntax.self)?.expression else { return nil }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return (member.declName.baseName.sourceIdentifierName, [], true)
        }
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              call.trailingClosure == nil else { return nil }
        var bindings: [String?] = []
        for argument in call.arguments {
            guard argument.label == nil else { return nil }
            let value = argument.expression
            if value.is(DiscardAssignmentExprSyntax.self) {
                bindings.append(nil)
            } else if bindsAll, let reference = value.as(DeclReferenceExprSyntax.self) {
                bindings.append(reference.baseName.sourceIdentifierName)
            } else if !bindsAll, let inner = value.as(PatternExprSyntax.self)?.pattern.as(ValueBindingPatternSyntax.self),
                      inner.bindingSpecifier.text == "let",
                      let name = inner.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName {
                bindings.append(name)
            } else if !bindsAll, let inner = value.as(PatternExprSyntax.self)?.pattern,
                      inner.is(WildcardPatternSyntax.self) {
                bindings.append(nil)
            } else {
                return nil
            }
        }
        return (member.declName.baseName.sourceIdentifierName, bindings, false)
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
