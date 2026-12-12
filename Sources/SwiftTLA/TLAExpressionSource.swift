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

    static func orderedSet(_ elements: [Self]) -> Self {
        let typed = elements.compactMap(\.expression)
        guard typed.count == elements.count else {
            // Raw symbols can contain non-ASCII text. Preserve Swift String ordering for those sets.
            return .text("{\(elements.map(\.description).sorted().joined(separator: ", "))}")
        }
        return .syntax(SetEnumerationExprSyntax(elements: orderedLiteralElements(typed)).expression)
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

extension CompiledOperation {
    var tlaApplicationName: String? {
        switch self {
        case .tupleAppend: "Append"
        case .randomSubset: "RandomSubset"
        case .randomElement: "RandomElement"
        case .setSum: "SumFunctionOnSet"
        case .printReturning: "Print"
        case .printT: "PrintT"
        case .cardinality: "Cardinality"
        case .sequenceSet: "Seq"
        case .tupleLength: "Len"
        case .tupleHead: "Head"
        case .tupleTail: "Tail"
        case .sequenceFromSet: "SeqFromSet"
        default: nil
        }
    }

    var constructsExpression: Bool {
        switch self {
        case .and, .or, .ifThenElse, .nextState, .tupleLiteral, .letValue, .tupleDynamicAccess,
             .functionApply, .functionSet, .functionLiteral, .recordLiteral, .recordAccess, .except, .tupleReplacing,
             .negate, .not, .powerSet, .domain, .unionAll:
            true
        default:
            tlaInfixOperator != nil || tlaApplicationName != nil
        }
    }

    /// The worklist has already selected checked arithmetic, outlined calls and scopes.
    /// Only assemble their operands here. Keep grouping explicit at the old precedence boundaries.
    func constructed(_ args: [ExprSyntax], binderName: (BinderID) throws -> String) throws -> ExprSyntax? {
        if let op = tlaInfixOperator, args.count == 2 {
            // The library groups prefix and nested range operands differently.
            for arg in args {
                switch arg.expressionKind {
                case .prefix, .infix: return nil
                default: break
                }
            }
            let expression = ExprSyntax.binary(args[0], op, args[1])
            return op == .range ? expression : .parentheses(expression)
        }
        if let name = tlaApplicationName, !args.isEmpty {
            let callee = try ExprSyntax.reference(IdentifierSyntax(validating: name))
            return try OperatorApplicationExprSyntax(base: callee, arguments: args).expression
        }
        switch self {
        case .tupleLiteral: return .tuple(args)
        case .ifThenElse, .and, .or:
            guard args.count == (self == .ifThenElse ? 3 : 2) else { return nil }
            let yes: ExprSyntax = self == .or ? .boolean(true) : args[1]
            let no: ExprSyntax = self == .and ? .boolean(false) : args[args.count - 1]
            return .parentheses(IfThenElseExprSyntax(condition: args[0], thenExpression: yes, elseExpression: no).expression)
        case .nextState where args.count == 1: return .prime(.parentheses(args[0]))
        case .powerSet where args.count == 1:
            return PrefixOperatorExprSyntax(operator: .subset, operand: .parentheses(args[0])).expression
        case .negate, .not, .domain, .unionAll:
            guard args.count == 1 else { return nil }
            switch args[0].expressionKind {
            case .prefix, .infix, .prime: return nil
            default: break
            }
            let op: ExprSyntax.PrefixOperator = switch self {
            case .negate: .negative
            case .not: .not
            case .domain: .domain
            default: .union
            }
            let expression = PrefixOperatorExprSyntax(operator: op, operand: args[0]).expression
            return self == .domain || self == .unionAll ? expression : .parentheses(expression)
        case .letValue(let binder) where args.count == 2:
            let name = try binderName(binder)
            guard let definition = try? OperatorDeclSyntax(name, body: args[0]) else { return nil }
            return try .parentheses(LetInExprSyntax(definitions: [definition], body: args[1]).expression)
        case .functionSet where args.count == 2:
            return FunctionSetExprSyntax(domain: args[0], range: args[1]).expression
        case .functionLiteral(let binder) where args.count == 2:
            let name = try binderName(binder)
            guard let identifier = try? IdentifierSyntax(validating: name) else { return nil }
            return try FunctionConstructorExprSyntax(name: identifier, domain: args[0], body: args[1]).expression
        case .tupleDynamicAccess, .functionApply:
            guard args.count == 2 else { return nil }
            switch args[0].expressionKind {
            case .prefix, .infix, .prime: return nil
            default: return try FunctionEvaluationExprSyntax(base: args[0], arguments: [args[1]]).expression
            }
        case .recordLiteral(let names):
            guard !names.isEmpty, names.count == args.count, names.allSatisfy(isTLARecordFieldName),
                  let fields = try? names.map(IdentifierSyntax.init(validating:)) else { return nil }
            return try? RecordExprSyntax(.literal, fields: Array(zip(fields, args))).expression
        case .recordAccess(let field) where args.count == 1:
            guard isTLARecordFieldName(field), let name = try? IdentifierSyntax(validating: field) else { return nil }
            return MemberAccessExprSyntax(base: .parentheses(args[0]), name: name).expression
        case .except, .tupleReplacing:
            guard args.count == 3 else { return nil }
            let update = try ExceptUpdateSyntax(path: ExceptPathSyntax([.index(args[1])]), value: args[2])
            return try ExceptExprSyntax(base: args[0], updates: [update]).expression
        default: return nil
        }
    }
}

/// Match the lexical order of complete ASCII spellings across token boundaries in TLA+ and CFG sets.
func orderedLiteralElements<Node: SyntaxProtocol>(_ elements: [Node]) -> [Node] {
    let keyed = elements.map { value in
        (value, value.tokens().flatMap { [$0.leadingTrivia, $0.spelling] })
    }
    return keyed.sorted { $0.1.joined().lexicographicallyPrecedes($1.1.joined()) }.map(\.0)
}
