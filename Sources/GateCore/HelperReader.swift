import SwiftSyntax
import SwiftTLACheckedModel

/// The body of a helper to one checked expression.
///
/// A helper gives a value and changes nothing, so its statements are only ways to say which
/// value: `let`, `if`, `guard`, `switch` and `return`. Each reads as the expression it means.
struct HelperReader {
    let expressions: ExprReader

    static let shape = Refusal.Reason.helperBodyShape

    func value(
        of body: CodeBlockItemListSyntax, _ scope: inout Scope, giving result: ModelType?, at node: some SyntaxProtocol, skipping: Int = 0
    ) throws(Refusal) -> Expr {
        let read = try scope.block { (inner: inout Scope) throws(Refusal) -> Expr? in
            try value(Array(body).dropFirst(skipping), &inner, result)
        }
        guard let read else { throw expressions.refuse(node, Self.shape) }
        return read
    }

    /// The value the statements give, or nil when they end without one.
    private func value(_ items: ArraySlice<CodeBlockItemSyntax>, _ scope: inout Scope, _ result: ModelType?) throws(Refusal) -> Expr? {
        guard let first = items.first else { return nil }
        let rest = items.dropFirst()
        let at = expressions.span(first.item)
        if let returned = first.item.as(ReturnStmtSyntax.self) {
            guard let value = returned.expression else { throw expressions.refuse(first.item, Self.shape) }
            return try final(value, &scope, result)
        }
        if let declaration = first.item.as(VariableDeclSyntax.self) {
            guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.bindings.count == 1, let binding = declaration.bindings.first,
                let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text, let value = binding.initializer?.value
            else { throw expressions.refuse(first.item, .localShape) }
            var expected: ModelType?
            if let annotation = binding.typeAnnotation { expected = try TypeReader(expressions: expressions).read(annotation.type) }
            let held = try expressions.read(value, &scope, expecting: expected)
            let id = scope.bind(name, held.type, at: at)
            guard let body = try self.value(rest, &scope, result) else { return nil }
            return .binding(id, value: held, body: body, at: at)
        }
        if let check = first.item.as(GuardStmtSyntax.self) {
            let match = try conditions(check.conditions, &scope)
            guard let otherwise = try block(check.body.statements, &scope, result) else {
                throw expressions.refuse(check.body, Self.shape)
            }
            guard let then = try arm(match, rest, &scope, result) else { return nil }
            return try checked(first) { () throws(Expr.Malformed) in try .conditional(match.test, then, otherwise, at: at) }
        }
        var expression = first.item.as(ExprSyntax.self)
        if let wrapped = first.item.as(ExpressionStmtSyntax.self) { expression = wrapped.expression }
        guard let expression else { throw expressions.refuse(first.item, Self.shape) }
        if let branch = expression.as(IfExprSyntax.self) { return try self.branch(branch, rest, &scope, result) }
        if let choice = expression.as(SwitchExprSyntax.self) { return try self.choice(choice, rest, &scope, result) }
        // A bare expression is the value only as the last statement.
        guard rest.isEmpty else { throw expressions.refuse(first.item, Self.shape) }
        return try final(expression, &scope, result)
    }

    /// Swift also permits an if or switch as an initializer or return value.
    func conditional(_ node: ExprSyntax, _ scope: inout Scope, _ type: ModelType?) throws(Refusal) -> Expr {
        if let test = node.as(IfExprSyntax.self), let value = try branch(test, [], &scope, type) { return value }
        if let test = node.as(SwitchExprSyntax.self), let value = try choice(test, [], &scope, type) { return value }
        throw expressions.refuse(node, Self.shape)
    }

    private func final(_ value: ExprSyntax, _ scope: inout Scope, _ result: ModelType?) throws(Refusal) -> Expr {
        let read = try expressions.read(value, &scope, expecting: result)
        if let result, read.type != result { throw expressions.refuse(value, .resultType(expected: "\(result)", found: "\(read.type)")) }
        return read
    }

    private func block(_ statements: CodeBlockItemListSyntax, _ scope: inout Scope, _ result: ModelType?) throws(Refusal) -> Expr? {
        try scope.block { (inner: inout Scope) throws(Refusal) -> Expr? in try value(Array(statements)[...], &inner, result) }
    }

    private func checked(_ node: some SyntaxProtocol, _ build: () throws(Expr.Malformed) -> Expr) throws(Refusal) -> Expr {
        do { return try build() } catch { throw expressions.refuse(node, .typeMismatch(error.description)) }
    }

    /// `if c { a } else { b }`, or `if c { return a }` in front of the rest.
    private func branch(
        _ node: IfExprSyntax, _ rest: ArraySlice<CodeBlockItemSyntax>, _ scope: inout Scope, _ result: ModelType?
    ) throws(Refusal) -> Expr? {
        let match = try conditions(node.conditions, &scope)
        guard let then = try arm(match, Array(node.body.statements)[...], &scope, result) else {
            throw expressions.refuse(node.body, Self.shape)
        }
        let otherwise: Expr?
        switch node.elseBody {
        case .none: otherwise = try value(rest, &scope, result)
        case .codeBlock(let other):
            guard rest.isEmpty else { throw expressions.refuse(node, Self.shape) }
            otherwise = try block(other.statements, &scope, result)
        case .ifExpr(let chained):
            guard rest.isEmpty else { throw expressions.refuse(node, Self.shape) }
            otherwise = try branch(chained, [], &scope, result)
        }
        guard let otherwise else { return nil }
        return try checked(node) { () throws(Expr.Malformed) in try .conditional(match.test, then, otherwise, at: expressions.span(node)) }
    }

    private struct Match {
        let test: Expr
        var bindings: [(String, Expr)] = []
    }

    /// Keep each projection inside the matching arm, even if a field has the same name.
    private func arm(
        _ match: Match, _ items: ArraySlice<CodeBlockItemSyntax>, _ scope: inout Scope, _ result: ModelType?
    ) throws(Refusal) -> Expr? {
        try scope.block { (inner: inout Scope) throws(Refusal) -> Expr? in
            let at = match.test.span
            let bindings = match.bindings.map { (inner.bind($0.0, $0.1.type, at: at), $0.1) }
            guard let answer = try value(items, &inner, result) else { return nil }
            return bindings.reversed().reduce(answer) { .binding($1.0, value: $1.1, body: $0, at: at) }
        }
    }

    /// Boolean tests after a case see its payload only when the case matched.
    /// The right side of each conjunction is evaluated only if needed.
    private func conditions(_ list: ConditionElementListSyntax, _ scope: inout Scope) throws(Refusal) -> Match {
        guard let first = list.first else { throw expressions.refuse(list, "Give a condition.") }
        let match = try condition(first, &scope)
        guard list.count > 1 else { return match }
        let at = match.test.span
        let extra = try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
            let bindings = match.bindings.map { (inner.bind($0.0, $0.1.type, at: at), $0.1) }
            var tests: Expr?
            for item in list.dropFirst() {
                guard case .expression(let condition) = item.condition else {
                    throw expressions.refuse(item, .caseConditionShape)
                }
                let test = try expressions.read(condition, &inner, expecting: .bool)
                if let previous = tests {
                    tests = try expressions.apply(.and, [previous, test], item, expressions.span(item))
                } else { tests = test }
            }
            guard let tests, tests.type == .bool else { throw expressions.refuse(list, "A condition must give a Bool.") }
            return bindings.reversed().reduce(tests) { .binding($1.0, value: $1.1, body: $0, at: at) }
        }
        let test = try expressions.apply(.and, [match.test, extra], list, at)
        return Match(test: test, bindings: match.bindings)
    }

    private func condition(_ first: ConditionElementSyntax, _ scope: inout Scope) throws(Refusal) -> Match {
        switch first.condition {
        case .expression(let condition): return Match(test: try expressions.read(condition, &scope, expecting: .bool))
        case .matchingPattern(let pattern): return try matches(pattern, &scope)
        case .optionalBinding(let binding):
            // `if let x` / `guard let x = optional`: test for a value, then name it in the arm.
            guard binding.bindingSpecifier.tokenKind == .keyword(.let),
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else {
                throw expressions.refuse(binding, "Write `let name = optional`.")
            }
            let source = binding.initializer?.value ?? ExprSyntax(DeclReferenceExprSyntax(baseName: .identifier(name)))
            let optional = try expressions.read(source, &scope)
            let at = expressions.span(binding)
            let test = try checked(binding) { () throws(Expr.Malformed) in
                try .apply(.not, [try .apply(.optionalIsNil, [optional], at: at)], at: at)
            }
            let value = try checked(binding) { () throws(Expr.Malformed) in try .apply(.optionalUnwrap, [optional], at: at) }
            return Match(test: test, bindings: [(name, value)])
        default: throw expressions.refuse(first, "Use a Boolean condition or a case pattern.")
        }
    }

    private func matches(_ pattern: MatchingPatternConditionSyntax, _ scope: inout Scope) throws(Refusal) -> Match {
        let subject = try expressions.read(pattern.initializer.value, &scope)
        guard case .enumeration(let family) = subject.type else {
            throw expressions.refuse(pattern, "Match a case of an enum.")
        }
        let outer = pattern.pattern.as(ValueBindingPatternSyntax.self)
        if let outer, outer.bindingSpecifier.tokenKind != .keyword(.let) {
            throw expressions.refuse(outer, "Use `let` to bind a case payload.")
        }
        let (index, arguments) = try StmtReader(expressions: expressions).caseHead(outer?.pattern ?? pattern.pattern, family)
        var bindings: [(String, Expr)] = []
        let at = expressions.span(pattern)
        var test = try checked(pattern) { () throws(Expr.Malformed) in try Expr.isCase(subject, index, at: at) }
        for (offset, argument) in (arguments ?? []).enumerated() {
            if argument.expression.is(DiscardAssignmentExprSyntax.self) { continue }
            let field = try checked(argument) { () throws(Expr.Malformed) in try Expr.caseField(subject, index, offset, at: at) }
            if let nested = argument.expression.as(PatternExprSyntax.self)?.pattern {
                if outer != nil, let name = nested.as(IdentifierPatternSyntax.self) {
                    bindings.append((name.identifier.text, field))
                } else if outer == nil, let binding = nested.as(ValueBindingPatternSyntax.self),
                    binding.bindingSpecifier.tokenKind == .keyword(.let), let name = binding.pattern.as(IdentifierPatternSyntax.self) {
                    bindings.append((name.identifier.text, field))
                } else { throw expressions.refuse(argument, "Bind a case payload with `let`.") }
                continue
            }
            if outer != nil, let name = argument.expression.as(DeclReferenceExprSyntax.self) {
                bindings.append((name.baseName.text, field))
                continue
            }
            let expected = try expressions.read(argument.expression, &scope, expecting: field.type)
            let equal = try expressions.apply(.equal, [field, expected], argument, at)
            test = try expressions.apply(.and, [test, equal], argument, at)
        }
        return Match(test: test, bindings: bindings)
    }

    /// `switch subject { case a, b: ...; default: ... }` over values that can be compared.
    private func choice(
        _ node: SwitchExprSyntax, _ rest: ArraySlice<CodeBlockItemSyntax>, _ scope: inout Scope, _ result: ModelType?
    ) throws(Refusal) -> Expr? {
        guard rest.isEmpty else { throw expressions.refuse(node, Self.shape) }
        let subject = try expressions.read(node.subject, &scope)
        let at = expressions.span(node)
        if case .enumeration(let family) = subject.type, family.tagged {
            return try taggedChoice(node, subject, family, &scope, result)
        }
        var arms: [(test: Expr?, value: Expr)] = []
        for element in node.cases {
            guard case .switchCase(let one) = element else { throw expressions.refuse(element, "A conditional case is not in the subset.") }
            guard let value = try block(one.statements, &scope, result) else { throw expressions.refuse(one, Self.shape) }
            switch one.label {
            case .default: arms.append((nil, value))
            case .case(let label):
                var tests: [Expr] = []
                for item in label.caseItems {
                    guard item.whereClause == nil, let pattern = item.pattern.as(ExpressionPatternSyntax.self) else {
                        throw expressions.refuse(item, "A case in a helper names values to compare with, in the subset.")
                    }
                    let named = try expressions.read(pattern.expression, &scope, expecting: subject.type)
                    tests.append(try checked(item) { () throws(Expr.Malformed) in try .apply(.equal, [subject, named], at: at) })
                }
                var test = tests[0]
                for next in tests.dropFirst() {
                    let before = test
                    test = try checked(label) { () throws(Expr.Malformed) in try .apply(.or, [before, next], at: at) }
                }
                arms.append((test, value))
            }
        }
        // Swift has already made sure the cases cover every value, so the last one needs no test.
        guard var value = arms.last?.value else { throw expressions.refuse(node, Self.shape) }
        for arm in arms.dropLast().reversed() {
            guard let test = arm.test else { throw expressions.refuse(node, "`default` comes last.") }
            let other = value
            value = try checked(node) { () throws(Expr.Malformed) in try .conditional(test, arm.value, other, at: at) }
        }
        return value
    }
}

extension HelperReader {
    /// Each arm binds only its own payload. Reading it before testing the tag would
    /// evaluate a projection that is undefined in all the other cases.
    private func taggedChoice(
        _ node: SwitchExprSyntax, _ subject: Expr, _ family: ModelType.Enumeration,
        _ scope: inout Scope, _ result: ModelType?
    ) throws(Refusal) -> Expr {
        let patterns = StmtReader(expressions: expressions)
        var rest: Expr?
        var covered: Set<Int> = []
        for element in node.cases.reversed() {
            guard let clause = element.as(SwitchCaseSyntax.self) else { throw expressions.refuse(element, Self.shape) }
            let at = expressions.span(clause)
            switch clause.label {
            case .default:
                guard rest == nil else { throw expressions.refuse(clause, "`default` comes last.") }
                covered = Set(family.cases.indices)
                rest = try value(of: clause.statements, &scope, giving: result, at: clause)
            case .case(let label):
                for item in label.caseItems.reversed() {
                    guard item.whereClause == nil else { throw expressions.refuse(item, "A `where` on a case is not in the subset.") }
                    let (index, names) = try patterns.casePattern(item.pattern, family, of: subject)
                    covered.insert(index)
                    let arm = try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
                        var bindings: [(LocalID, Expr)] = []
                        for (field, name) in names {
                            bindings.append((inner.bind(name, field.type, at: at), field))
                        }
                        let answer = try value(of: clause.statements, &inner, giving: result, at: clause)
                        return bindings.reversed().reduce(answer) { .binding($1.0, value: $1.1, body: $0, at: at) }
                    }
                    if let other = rest {
                        rest = try checked(item) { () throws(Expr.Malformed) in
                            try .conditional(.isCase(subject, index, at: at), arm, other, at: at)
                        }
                    } else { rest = arm }
                }
            }
        }
        guard let rest, covered.count == family.cases.count else {
            throw expressions.refuse(node, "Give a value for every case of `\(family.name)`.")
        }
        return rest
    }
}
