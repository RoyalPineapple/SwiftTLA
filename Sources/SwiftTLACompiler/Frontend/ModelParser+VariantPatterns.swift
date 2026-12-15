import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// A closure that tests a value of an enum with payloads against one case pattern, `if case .vote(_, i, let b) = m,
/// b > 0 { ... }`. The test is a `switch` over the value (`StateExpr.variantSwitch`) whose matching arm binds the
/// pattern's payload values and checks its comparisons and conditions, and whose other arms are false. A value read
/// from the matched payload is a `switch` with the matching arm alone, read only where the test holds.
///
/// `Set(values.compactMap { ... })` is the set of the values read from the members that pass the test, TLA+
/// `{f(m) : m \in {m \in S : test}}`; `values.contains { ... }` is `\E m \in S : test`.
extension ParserSession {
    /// `if case P = v, c { return a }; return b`, `guard case P = v, c else { return b }; return a`, or the
    /// expression `if case P = v, c { a } else { b }`: the conditions, the matched value `a` and the other value `b`.
    struct VariantConditional {
        let conditions: ConditionElementListSyntax
        let matched: ExprSyntax
        let otherwise: ExprSyntax
    }

    /// A case pattern matched against a subject, with the scope its conditions and matched value read.
    struct VariantMatch {
        let subject: StateExpr
        let variant: CompiledVariantType
        let declared: CompiledVariantCase
        /// The name of each payload value the pattern binds with `let`; nil for one it ignores or compares.
        let bindings: [String?]
        /// The values the pattern compares payload values with, by payload position, read in the outer scope.
        let comparisons: [(position: Int, value: StateExpr)]
        /// The scope with the pattern's bindings.
        let scope: TypedFacadeScope
    }

    /// The conditional a closure's body is, when its conditions test a case pattern; nil otherwise.
    static func variantConditional(_ closure: ClosureExprSyntax) -> VariantConditional? {
        let statements = Array(closure.statements)
        func ifExpression(_ item: CodeBlockItemSyntax) -> IfExprSyntax? {
            item.item.as(IfExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self)
        }
        func value(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
            Self.singleExpression(in: CodeBlockItemListSyntax([item]))
        }
        var shape: VariantConditional?
        if statements.count == 1, let choice = ifExpression(statements[0]) {
            return variantConditional(choice)
        } else if statements.count == 2, let choice = ifExpression(statements[0]), choice.elseBody == nil,
                  let matched = Self.singleExpression(in: choice.body.statements),
                  statements[1].item.is(ReturnStmtSyntax.self), let other = value(statements[1]) {
            shape = .init(conditions: choice.conditions, matched: matched, otherwise: other)
        } else if statements.count == 2, let early = statements[0].item.as(GuardStmtSyntax.self),
                  let other = Self.singleExpression(in: early.body.statements), let matched = value(statements[1]) {
            shape = .init(conditions: early.conditions, matched: matched, otherwise: other)
        }
        guard let shape, shape.conditions.contains(where: { $0.condition.is(MatchingPatternConditionSyntax.self) }) else {
            return nil
        }
        return shape
    }

    /// The expression `if case P = v, c { a } else { b }`.
    static func variantConditional(_ choice: IfExprSyntax) -> VariantConditional? {
        guard let otherwise = choice.elseBody?.as(CodeBlockSyntax.self),
              let matched = Self.singleExpression(in: choice.body.statements),
              let other = Self.singleExpression(in: otherwise.statements),
              choice.conditions.contains(where: { $0.condition.is(MatchingPatternConditionSyntax.self) }) else { return nil }
        return .init(conditions: choice.conditions, matched: matched, otherwise: other)
    }

    /// `Set(values.compactMap { m in if case P = m, c { return a }; return nil })`: the values `a` read from the
    /// members that match.
    func decodeVariantCompactMap(_ closure: ClosureExprSyntax, domain: StateExpr, elementType: CompiledValueType?,
                                 scope: TypedFacadeScope) -> StateExpr? {
        func failure() -> StateExpr? {
            algorithmParseFailure = algorithmParseFailure ?? "compactMap over a set reads a case pattern, as in "
                + "`Set(values.compactMap { m in if case let .reply(a, b) = m, a > 0 { return b }; return nil })`."
            return nil
        }
        let parameters = closureParameterNames(in: closure)
        guard parameters.count == 1, let parameter = parameters.first,
              let conditional = Self.variantConditional(closure),
              conditional.otherwise.is(NilLiteralExprSyntax.self) else { return failure() }
        let binder = scope.binderName(for: parameter, in: closure)
        let bodyScope = scope.extending(binding: parameter, to: .variable(binder), shape: elementType)
        guard let (match, conditions) = decodeVariantConditions(conditional.conditions, scope: bodyScope),
              let value = decodeTypedFacadeValue(conditional.matched, scope: match.scope) else { return nil }
        return .setMap(variantProjection(match, value), binder,
            .setFilter(domain, binder, variantTest(match, conditions: conditions)))
    }

    /// A closure body that tests a case pattern and gives one value when it matches and another when it does not.
    func decodeVariantConditional(_ conditional: VariantConditional, scope: TypedFacadeScope) -> StateExpr? {
        guard let (match, conditions) = decodeVariantConditions(conditional.conditions, scope: scope),
              let matched = decodeTypedFacadeValue(conditional.matched, scope: match.scope),
              let otherwise = decodeTypedFacadeValue(conditional.otherwise, scope: scope) else { return nil }
        switch (matched, otherwise) {
        case (.value(.bool(true)), .value(.bool(false))): return variantTest(match, conditions: conditions)
        case (_, .value(.bool(false))) where typedFacadeValueType(conditional.matched, scope: match.scope) == .bool:
            return variantTest(match, conditions: conditions + [matched])
        default:
            return .ifThenElse(variantTest(match, conditions: conditions), variantProjection(match, matched), otherwise)
        }
    }

    /// `case P = v, c1, c2`: the case pattern first, then Boolean conditions that read its bindings.
    private func decodeVariantConditions(_ conditions: ConditionElementListSyntax, scope: TypedFacadeScope)
        -> (VariantMatch, [StateExpr])? {
        func failure(_ reason: String) -> (VariantMatch, [StateExpr])? {
            algorithmParseFailure = algorithmParseFailure ?? reason
            return nil
        }
        guard let first = conditions.first?.condition.as(MatchingPatternConditionSyntax.self),
              conditions.dropFirst().allSatisfy({ $0.condition.is(ExprSyntax.self) }) else {
            return failure("A pattern test is one `case` pattern followed by Boolean conditions, as in "
                + "`if case .vote(let ins, _) = m, ins == i`.")
        }
        guard first.typeAnnotation == nil, let match = decodeVariantMatch(first, scope: scope) else { return nil }
        var decoded: [StateExpr] = []
        for element in conditions.dropFirst() {
            guard let syntax = element.condition.as(ExprSyntax.self),
                  let condition = decodeTypedFacadeValue(syntax, scope: match.scope) else { return nil }
            decoded.append(condition)
        }
        return (match, decoded)
    }

    /// `case .vote(_, i, let b) = m`: the subject's variant, the case the pattern names, its bindings and the values
    /// it compares payload values with.
    private func decodeVariantMatch(_ condition: MatchingPatternConditionSyntax, scope: TypedFacadeScope) -> VariantMatch? {
        let subjectSyntax = condition.initializer.value
        guard case .named(let typeName)? = typedFacadeValueType(subjectSyntax, scope: scope),
              let variant = sourceTypeResolver.enums.variants[typeName] else {
            algorithmParseFailure = algorithmParseFailure ?? "A `case` pattern matches a value of an enum whose cases carry payloads."
            return nil
        }
        guard let pattern = variantPattern(condition.pattern) else {
            algorithmParseFailure = algorithmParseFailure ?? "A `case` pattern over \(typeName) names one case and binds (`let x`), "
                + "ignores (`_`) or compares (`i`, `.prepared`) each payload value, as in `case .vote(_, i, let b)`."
            return nil
        }
        guard let declared = matchedVariantCase(pattern, of: variant),
              let subject = decodeTypedFacadeValue(subjectSyntax, scope: scope) else { return nil }
        let bindings = pattern.bindings(declared)
        var comparisons: [(position: Int, value: StateExpr)] = []
        for (position, subpattern) in pattern.payload.enumerated() {
            guard case .compared(let syntax) = subpattern else { continue }
            guard let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: declared.payload[position]) else {
                return nil
            }
            comparisons.append((position, value))
        }
        var matchScope = scope
        for (name, type) in zip(bindings, declared.payload) {
            guard let name else { continue }
            matchScope = matchScope.extending(binding: name, to: .variable(name), shape: type)
        }
        return .init(subject: subject, variant: variant, declared: declared, bindings: bindings,
            comparisons: comparisons, scope: matchScope)
    }

    /// Whether the subject holds the matched case, its compared payload values equal their values and `conditions`
    /// hold: the matching arm tests them, and every other case is false.
    private func variantTest(_ match: VariantMatch, conditions: [StateExpr]) -> StateExpr {
        // A compared payload value is read under a name of its own, which no value of the test reads.
        var occupied = Set(match.bindings.compactMap { $0 })
        for value in match.comparisons.map(\.value) + conditions { occupied.formUnion(value.freeVariableNames) }
        var bindings = match.bindings
        var tests: [StateExpr] = []
        for (position, value) in match.comparisons {
            let name = StateExpr.freshBoundName(match.declared.labels?[position] ?? "value\(position + 1)", avoiding: occupied)
            occupied.insert(name)
            bindings[position] = name
            tests.append(.equal(.variable(name), value))
        }
        let body = (tests + conditions).reduce(nil as StateExpr?) { result, next in result.map { .and($0, next) } ?? next }
        bindings = Self.used(bindings, by: body)
        let arms = match.variant.cases.map { declared in
            declared.name == match.declared.name
                ? StateVariantArm(caseName: declared.name, labels: declared.labels, bindings: bindings,
                    body: body ?? .value(.bool(true)), tag: declared.tag, tagField: declared.tagField)
                : StateVariantArm(caseName: declared.name, labels: declared.labels,
                    bindings: Array(repeating: nil, count: declared.payload.count), body: .value(.bool(false)),
                    tag: declared.tag, tagField: declared.tagField)
        }
        return .variantSwitch(match.subject, arms)
    }

    /// `value`, read from the matched payload where the subject is known to hold the matched case: a `switch` with
    /// the matching arm alone.
    private func variantProjection(_ match: VariantMatch, _ value: StateExpr) -> StateExpr {
        .variantSwitch(match.subject, [.init(caseName: match.declared.name, labels: match.declared.labels,
            bindings: Self.used(match.bindings, by: value), body: value, tag: match.declared.tag,
            tagField: match.declared.tagField)])
    }

    /// The bindings `value` reads; a payload value it does not read is not bound.
    private static func used(_ bindings: [String?], by value: StateExpr?) -> [String?] {
        let read = value?.freeVariableNames ?? []
        return bindings.map { name in name.flatMap { read.contains($0) ? $0 : nil } }
    }
}
