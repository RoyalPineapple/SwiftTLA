import TLAPlusSyntax

// The pinned syntax library cannot construct every valid identifier or literal.
package enum TLAExpressionSource: CustomStringConvertible, Equatable, Sendable {
    case syntax(ExprSyntax)
    case text(String)

    package var expression: ExprSyntax? {
        if case .syntax(let expression) = self { return expression }
        return nil
    }

    package var description: String {
        switch self {
        case .syntax(let expression): return expression.description
        case .text(let text): return text
        }
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.description.utf8.elementsEqual(rhs.description.utf8)
    }

    package static func reference(_ name: String) -> Self {
        guard let identifier = try? IdentifierSyntax(validating: name) else { return .text(name) }
        return .syntax(.reference(identifier))
    }

    package static func literal(_ value: TLAValue) -> Self {
        value._tlaForm()
    }

    /// Field selection admits names that a record constructor in the same position
    /// rejects. Ask the constructor about the whole ordered list before choosing
    /// between a record and the equivalent function over string keys.
    package static func record(_ kind: RecordExprSyntax.Kind, names: [String], values: [ExprSyntax]) -> ExprSyntax? {
        guard names.count == values.count, !names.isEmpty, names.allSatisfy(isTLARecordFieldName),
              let fields = try? names.map(RecordFieldNameSyntax.init(validating:)) else { return nil }
        return try? RecordExprSyntax(kind, namedFields: Array(zip(fields, values))).expression
    }

    package static func supportsRecord(_ kind: RecordExprSyntax.Kind, names: [String]) -> Bool {
        record(kind, names: names, values: Array(repeating: .boolean(true), count: names.count)) != nil
    }

    package static func tuple(_ elements: [Self]) -> Self {
        assembling(elements, spelling: { "<<\(elements.map(\.description).joined(separator: ", "))>>" }, construct: ExprSyntax.tuple)
    }

    /// Combine typed children when the pinned library can retain the existing layout.
    /// Use the spelling closure for unsupported children or grouping.
    package static func assembling(
        _ children: [Self], spelling: () -> String, construct: ([ExprSyntax]) throws -> ExprSyntax?
    ) rethrows -> Self {
        let nodes = children.compactMap(\.expression)
        if nodes.count == children.count, let result = try construct(nodes) { return .syntax(result) }
        return .text(spelling())
    }

    package func applying(_ arguments: [Self], explicitEmptyList: Bool = false) throws -> Self {
        if arguments.isEmpty, !explicitEmptyList { return self }
        return try Self.assembling([self] + arguments, spelling: {
            "\(self)(\(arguments.map(\.description).joined(separator: ", ")))"
        }) { nodes in
            // Typed applications require a name and a nonempty argument list.
            guard nodes.count > 1, [.reference, .qualifiedReference].contains(nodes[0].expressionKind) else { return nil }
            return try OperatorApplicationExprSyntax(base: nodes[0], arguments: Array(nodes.dropFirst())).expression
        }
    }

    package func parenthesized() -> Self {
        if let expression { return .syntax(.parentheses(expression)) }
        return .text("(\(self))")
    }

    package func infix(_ operation: ExprSyntax.Operator, _ rhs: Self) -> Self {
        Self.assembling([self, rhs], spelling: { "\(self) \(operation.rawValue) \(rhs)" }) {
            ExprSyntax.retainingInfix($0[0], operation, $0[1])
        }
    }

    package func multiplying(_ rhs: Self) -> Self {
        // SANY rejects a bare unary minus to the right of multiplication.
        let isNegative = switch rhs {
        case .syntax(let expression): expression.expressionKind == .prefix(.negative)
        case .text(let spelling): spelling.first == "-"
        }
        return infix(.multiply, isNegative ? rhs.parenthesized() : rhs)
    }

    package func prefixed(_ operation: ExprSyntax.PrefixOperator, separator: String = "") -> Self {
        Self.assembling([self], spelling: { operation.rawValue + separator + description }) {
            ExprSyntax.retainingPrefix(operation, $0[0])
        }
    }

    package func ifThen(_ yes: Self, otherwise no: Self) -> Self {
        Self.assembling([self, yes, no], spelling: { "(IF \(self) THEN \(yes) ELSE \(no))" }) {
            .parentheses(IfThenElseExprSyntax(condition: $0[0], thenExpression: $0[1], elseExpression: $0[2]).expression)
        }
    }

    package func binding(_ name: String, to value: Self) throws -> Self {
        try Self.assembling([value, self], spelling: { "(LET \(name) == \(value) IN \(self))" }) {
            let definition = try OperatorDeclSyntax(name, body: $0[0])
            return try .parentheses(LetInExprSyntax(definitions: [definition], body: $0[1]).expression)
        }
    }

    package func quantified(
        _ quantifier: QuantifiedExprSyntax.Quantifier, name: String, in domain: Self, spacedColon: Bool,
        parenthesized: Bool = true
    ) throws -> Self {
        try quantified(quantifier, bindings: [(name, domain)], spacedColon: spacedColon, parenthesized: parenthesized)
    }

    package func quantified(
        _ quantifier: QuantifiedExprSyntax.Quantifier, bindings: [(String, Self)], spacedColon: Bool,
        parenthesized: Bool = true
    ) throws -> Self {
        let colon = spacedColon ? " :" : ":"
        let body = try Self.assembling([self] + bindings.map(\.1), spelling: {
            let domains = bindings.map { name, domain in "\(name) \\in \(domain)" }.joined(separator: ", ")
            return "\(quantifier.rawValue) \(domains)\(colon) \(self)"
        }) { nodes in
            let declarations = try zip(bindings, nodes.dropFirst()).map { binding, domain in
                try QuantifierBindingSyntax(names: [IdentifierSyntax(validating: binding.0)], domain: domain)
            }
            return try QuantifiedExprSyntax(quantifier, bindings: declarations, body: nodes[0],
                colonTrivia: spacedColon ? .space : []).expression
        }
        return parenthesized ? body.parenthesized() : body
    }

    package static func joined(_ children: [Self], by operation: ExprSyntax.Operator) -> Self {
        assembling(children, spelling: { children.map(\.description).joined(separator: " \(operation.rawValue) ") }) {
            guard var result = $0.first else { return nil }
            for operand in $0.dropFirst() {
                guard let next = ExprSyntax.retainingInfix(result, operation, operand) else { return nil }
                result = next
            }
            return result
        }
    }

    package static func orderedSet(_ elements: [Self]) -> Self {
        let typed = elements.compactMap(\.expression)
        guard typed.count == elements.count else {
            // Raw symbols can contain non-ASCII text. Preserve Swift String ordering for those sets.
            return .text("{\(elements.map(\.description).sorted().joined(separator: ", "))}")
        }
        return .syntax(SetEnumerationExprSyntax(elements: orderedLiteralElements(typed)).expression)
    }

    package static func set(_ elements: [Self]) -> Self {
        let typed = elements.compactMap(\.expression)
        guard typed.count == elements.count else {
            return .text("{\(elements.map(\.description).joined(separator: ", "))}")
        }
        return .syntax(SetEnumerationExprSyntax(elements: typed).expression)
    }

    package var domain: Self {
        guard let expression else { return .text("DOMAIN \(self)") }
        return .syntax(PrefixOperatorExprSyntax(operator: .domain, operand: expression).expression)
    }

    package var rangeFromOne: Self {
        guard let expression else { return .text("1..\(self)") }
        return .syntax(.range(.integer(1), expression))
    }

    package subscript(index: Self) -> Self {
        get throws {
            try Self.assembling([self, index], spelling: { "\(self)[\(index)]" }) {
                try FunctionEvaluationExprSyntax(base: $0[0], arguments: [$0[1]]).expression
            }
        }
    }

    package func membership(in set: Self) -> Self {
        if let expression, let domain = set.expression {
            return .syntax(ExprSyntax.member(expression, domain))
        }
        return .text("\(self) \\in \(set)")
    }

    package func equal(to other: Self) -> Self {
        if let expression, expression.expressionKind != .prefix(.domain), let rhs = other.expression {
            return .syntax(ExprSyntax.equal(expression, rhs))
        }
        return infix(.equal, other)
    }
}

extension ExprSyntax {
    /// Keep a typed operator only when its precedence rule needs no extra groups.
    package static func retainingInfix(_ lhs: Self, _ operation: Operator, _ rhs: Self) -> Self? {
        let node = Self.binary(lhs, operation, rhs, grouping: .byPrecedence)
        let operands = node.operands
        guard operands[0].expressionKind == lhs.expressionKind, operands[1].expressionKind == rhs.expressionKind else { return nil }
        return node
    }

    package static func retainingPrefix(_ operation: PrefixOperator, _ operand: Self) -> Self? {
        let node = PrefixOperatorExprSyntax(operator: operation, operand: operand, grouping: .byPrecedence)
        return node.operand.expressionKind == operand.expressionKind ? node.expression : nil
    }
}

extension TLAExpressionSource {
    package func containsBinderSpelling(_ name: String) -> Bool {
        switch self {
        case .syntax(let syntax):
            // Constructed tokens are separated by punctuation or whitespace wherever a binder name could occur.
            return syntax.tokens().contains { $0.text.contains(name) }
        case .text(let spelling): return spelling.contains(name)
        }
    }
}

/// Match the lexical order of complete ASCII spellings across token boundaries in TLA+ and CFG sets.
package func orderedLiteralElements<Node: SyntaxProtocol>(_ elements: [Node]) -> [Node] {
    let keyed = elements.map { value in
        (value, value.tokens().flatMap { [$0.leadingTrivia, $0.spelling] })
    }
    return keyed.sorted { $0.1.joined().lexicographicallyPrecedes($1.1.joined()) }.map(\.0)
}
