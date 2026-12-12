import TLAPlusSyntax

// The pinned syntax library cannot construct every valid identifier or literal.
enum TLAExpressionSource: CustomStringConvertible {
    case syntax(ExprSyntax)
    case text(String)

    var expression: ExprSyntax? {
        if case .syntax(let expression) = self { return expression }
        return nil
    }

    var description: String {
        switch self {
        case .syntax(let expression): return expression.description
        case .text(let text): return text
        }
    }

    static func reference(_ name: String) -> Self {
        guard let identifier = try? IdentifierSyntax(validating: name) else { return .text(name) }
        return .syntax(.reference(identifier))
    }

    static func literal(_ value: TLAValue) -> Self {
        value._tlaForm()
    }

    /// Match TLC export order, including punctuation and trivia, without printing typed subtrees.
    static func orderedSet(_ elements: [Self]) -> Self {
        let keyed = elements.map { element -> (element: Self, chunks: [[UInt8]]) in
            switch element {
            case .syntax(let value):
                return (element, value.tokens().flatMap { [$0.leadingTrivia, $0.spelling] })
            case .text(let value): return (element, [Array(value.utf8)])
            }
        }
        let sorted = keyed.sorted { $0.chunks.joined().lexicographicallyPrecedes($1.chunks.joined()) }
        return .set(sorted.map(\.element))
    }

    static func set(_ elements: [Self]) -> Self {
        let typed = elements.compactMap(\.expression)
        guard typed.count == elements.count else {
            return .text("{\(elements.map(\.description).joined(separator: ", "))}")
        }
        return .syntax(SetEnumerationExprSyntax(elements: typed).expression)
    }

    var domain: Self {
        guard let expression else { return .text("DOMAIN \(self)") }
        return .syntax(PrefixOperatorExprSyntax(operator: .domain, operand: expression).expression)
    }

    var rangeFromOne: Self {
        guard let expression else { return .text("1..\(self)") }
        return .syntax(.range(.integer(1), expression))
    }

    subscript(index: Self) -> Self {
        if let expression, let argument = index.expression,
           let evaluation = try? FunctionEvaluationExprSyntax(base: expression, arguments: [argument]) {
            return .syntax(evaluation.expression)
        }
        return .text("\(self)[\(index)]")
    }

    func applied(to argument: Self) -> Self {
        if let expression, let operand = argument.expression,
           let application = try? OperatorApplicationExprSyntax(base: expression, arguments: [operand]) {
            return .syntax(application.expression)
        }
        return .text("\(self)(\(argument))")
    }

    func membership(in set: Self) -> String {
        if let expression, let domain = set.expression {
            return ExprSyntax.member(expression, domain).description
        }
        return "\(self) \\in \(set)"
    }

    func equal(to other: Self) -> String {
        // The infix builder adds parentheses to a DOMAIN operand.
        if let expression, expression.expressionKind != .prefix(.domain), let rhs = other.expression {
            return ExprSyntax.equal(expression, rhs).description
        }
        return "\(self) = \(other)"
    }
}

extension TLAExpressionSource {
    func containsBinderSpelling(_ name: String) -> Bool {
        switch self {
        case .syntax(let syntax):
            // Constructed tokens are separated by punctuation or whitespace wherever a binder name could occur.
            return syntax.tokens().contains { $0.text.contains(name) }
        case .text(let spelling): return spelling.contains(name)
        }
    }
}
