import TLAPlusSyntax

// The pinned syntax library cannot construct every valid identifier or literal.
enum TLAExpressionSource: CustomStringConvertible, Equatable, Sendable {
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

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.description.utf8.elementsEqual(rhs.description.utf8)
    }

    static func reference(_ name: String) -> Self {
        guard let identifier = try? IdentifierSyntax(validating: name) else { return .text(name) }
        return .syntax(.reference(identifier))
    }

    static func literal(_ value: TLAValue) -> Self {
        value._tlaForm()
    }

    /// Field selection admits names that a record constructor in the same position
    /// rejects. Ask the constructor about the whole ordered list before choosing
    /// between a record and the equivalent function over string keys.
    static func record(_ kind: RecordExprSyntax.Kind, names: [String], values: [ExprSyntax]) -> ExprSyntax? {
        guard names.count == values.count, !names.isEmpty, names.allSatisfy(isTLARecordFieldName),
              let fields = try? names.map(RecordFieldNameSyntax.init(validating:)) else { return nil }
        return try? RecordExprSyntax(kind, namedFields: Array(zip(fields, values))).expression
    }

    static func supportsRecord(_ kind: RecordExprSyntax.Kind, names: [String]) -> Bool {
        record(kind, names: names, values: Array(repeating: .boolean(true), count: names.count)) != nil
    }

    static func tuple(_ elements: [Self]) -> Self {
        assembling(elements, spelling: { "<<\(elements.map(\.description).joined(separator: ", "))>>" }, construct: ExprSyntax.tuple)
    }

    /// Combine typed children when the pinned library can retain the existing layout.
    /// Use the spelling closure for unsupported children or grouping.
    static func assembling(
        _ children: [Self], spelling: () -> String, construct: ([ExprSyntax]) throws -> ExprSyntax?
    ) rethrows -> Self {
        let nodes = children.compactMap(\.expression)
        if nodes.count == children.count, let result = try construct(nodes) { return .syntax(result) }
        return .text(spelling())
    }

    func applying(_ arguments: [Self], explicitEmptyList: Bool = false) throws -> Self {
        if arguments.isEmpty, !explicitEmptyList { return self }
        return try Self.assembling([self] + arguments, spelling: {
            "\(self)(\(arguments.map(\.description).joined(separator: ", ")))"
        }) { nodes in
            // Typed applications require a name and a nonempty argument list.
            guard nodes.count > 1, [.reference, .qualifiedReference].contains(nodes[0].expressionKind) else { return nil }
            return try OperatorApplicationExprSyntax(base: nodes[0], arguments: Array(nodes.dropFirst())).expression
        }
    }

    func parenthesized() -> Self {
        if let expression { return .syntax(.parentheses(expression)) }
        return .text("(\(self))")
    }

    func infix(_ operation: ExprSyntax.Operator, _ rhs: Self) -> Self {
        Self.assembling([self, rhs], spelling: { "\(self) \(operation.rawValue) \(rhs)" }) {
            ExprSyntax.retainingInfix($0[0], operation, $0[1])
        }
    }

    func multiplying(_ rhs: Self) -> Self {
        // SANY rejects a bare unary minus to the right of multiplication.
        let isNegative = switch rhs {
        case .syntax(let expression): expression.expressionKind == .prefix(.negative)
        case .text(let spelling): spelling.first == "-"
        }
        return infix(.multiply, isNegative ? rhs.parenthesized() : rhs)
    }

    func prefixed(_ operation: ExprSyntax.PrefixOperator, separator: String = "") -> Self {
        Self.assembling([self], spelling: { operation.rawValue + separator + description }) {
            ExprSyntax.retainingPrefix(operation, $0[0])
        }
    }

    func ifThen(_ yes: Self, otherwise no: Self) -> Self {
        Self.assembling([self, yes, no], spelling: { "(IF \(self) THEN \(yes) ELSE \(no))" }) {
            .parentheses(IfThenElseExprSyntax(condition: $0[0], thenExpression: $0[1], elseExpression: $0[2]).expression)
        }
    }

    func binding(_ name: String, to value: Self) throws -> Self {
        try Self.assembling([value, self], spelling: { "(LET \(name) == \(value) IN \(self))" }) {
            let definition = try OperatorDeclSyntax(name, body: $0[0])
            return try .parentheses(LetInExprSyntax(definitions: [definition], body: $0[1]).expression)
        }
    }

    func quantified(
        _ quantifier: QuantifiedExprSyntax.Quantifier, name: String, in domain: Self, spacedColon: Bool,
        parenthesized: Bool = true
    ) throws -> Self {
        try quantified(quantifier, bindings: [(name, domain)], spacedColon: spacedColon, parenthesized: parenthesized)
    }

    func quantified(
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

    static func joined(_ children: [Self], by operation: ExprSyntax.Operator) -> Self {
        assembling(children, spelling: { children.map(\.description).joined(separator: " \(operation.rawValue) ") }) {
            guard var result = $0.first else { return nil }
            for operand in $0.dropFirst() {
                guard let next = ExprSyntax.retainingInfix(result, operation, operand) else { return nil }
                result = next
            }
            return result
        }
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
        get throws {
            try Self.assembling([self, index], spelling: { "\(self)[\(index)]" }) {
                try FunctionEvaluationExprSyntax(base: $0[0], arguments: [$0[1]]).expression
            }
        }
    }

    func membership(in set: Self) -> Self {
        if let expression, let domain = set.expression {
            return .syntax(ExprSyntax.member(expression, domain))
        }
        return .text("\(self) \\in \(set)")
    }

    func equal(to other: Self) -> Self {
        if let expression, expression.expressionKind != .prefix(.domain), let rhs = other.expression {
            return .syntax(ExprSyntax.equal(expression, rhs))
        }
        return infix(.equal, other)
    }
}

extension ExprSyntax {
    /// Keep a typed operator only when its precedence rule needs no extra groups.
    static func retainingInfix(_ lhs: Self, _ operation: Operator, _ rhs: Self) -> Self? {
        let node = Self.binary(lhs, operation, rhs, grouping: .byPrecedence)
        let operands = node.operands
        guard operands[0].expressionKind == lhs.expressionKind, operands[1].expressionKind == rhs.expressionKind else { return nil }
        return node
    }

    static func retainingPrefix(_ operation: PrefixOperator, _ operand: Self) -> Self? {
        let node = PrefixOperatorExprSyntax(operator: operation, operand: operand, grouping: .byPrecedence)
        return node.operand.expressionKind == operand.expressionKind ? node.expression : nil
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
        case .and, .or, .ifThenElse, .nextState, .stutteringStep, .tupleLiteral, .letValue, .tupleDynamicAccess,
             .functionApply, .functionSet, .functionLiteral, .recordLiteral, .recordAccess, .except, .tupleReplacing,
             .tupleSwapping, .tupleAccess, .tupleRemoving, .tuplePrefix, .sequenceSelect,
             .setFilter, .setMap, .forAll, .exists, .choose, .caseExpr,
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
            guard let expression = ExprSyntax.retainingInfix(args[0], op, args[1]) else { return nil }
            return op == .range ? expression : .parentheses(expression)
        }
        if let name = tlaApplicationName, !args.isEmpty {
            return try Self.application(name, args)
        }
        switch self {
        case .tupleLiteral: return .tuple(args)
        case .ifThenElse, .and, .or:
            guard args.count == (self == .ifThenElse ? 3 : 2) else { return nil }
            let yes: ExprSyntax = self == .or ? .boolean(true) : args[1]
            let no: ExprSyntax = self == .and ? .boolean(false) : args[args.count - 1]
            return .parentheses(IfThenElseExprSyntax(condition: args[0], thenExpression: yes, elseExpression: no).expression)
        case .nextState where args.count == 1: return .prime(.parentheses(args[0]))
        case .stutteringStep where args.count == 2:
            guard let equal = ExprSyntax.retainingInfix(args[0], .equal, .prime(.parentheses(args[0]))) else { return nil }
            return .parentheses(IfThenElseExprSyntax(condition: .parentheses(equal),
                thenExpression: .boolean(true), elseExpression: args[1]).expression)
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
        case .letValue(let binder, _) where args.count == 2:
            let definition = try OperatorDeclSyntax(binderName(binder), body: args[0])
            return try .parentheses(LetInExprSyntax(definitions: [definition], body: args[1]).expression)
        case .functionSet where args.count == 2:
            return FunctionSetExprSyntax(domain: args[0], range: args[1]).expression
        case .functionLiteral(let binder) where args.count == 2:
            let identifier = try IdentifierSyntax(validating: binderName(binder))
            return try FunctionConstructorExprSyntax(name: identifier, domain: args[0], body: args[1]).expression
        case .tupleDynamicAccess, .functionApply:
            guard args.count == 2 else { return nil }
            return try Self.indexed(args[0], by: args[1])
        case .tupleAccess(let index) where args.count == 1:
            return try Self.indexed(args[0], by: TLAValue.integerSyntax(index))
        case .tuplePrefix where args.count == 2:
            return try Self.application("SubSeq", [args[0], .integer(1), args[1]])
        case .tupleRemoving where args.count == 2:
            guard let before = ExprSyntax.retainingInfix(args[1], .subtract, .integer(1)),
                  let after = ExprSyntax.retainingInfix(args[1], .add, .integer(1)) else { return nil }
            let prefix = try Self.application("SubSeq", [args[0], .integer(1), .parentheses(before)])
            let length = try Self.application("Len", [args[0]])
            let suffix = try Self.application("SubSeq", [args[0], .parentheses(after), length])
            return .parentheses(.binary(prefix, .o, suffix))
        case .sequenceSelect(let binder) where args.count == 2:
            let parameter = try IdentifierSyntax(validating: binderName(binder))
            let lambda = try LambdaExprSyntax(parameters: [parameter], body: args[1]).expression
            return try Self.application("SelectSeq", [args[0], lambda])
        case .setFilter(let binder) where args.count == 2:
            let name = try IdentifierSyntax(validating: binderName(binder))
            return try SetFilterExprSyntax(name: name, domain: args[0], predicate: args[1]).expression
        case .setMap(let binder) where args.count == 2:
            let name = try IdentifierSyntax(validating: binderName(binder))
            let binding = try QuantifierBindingSyntax(names: [name], domain: args[1])
            return try SetMapExprSyntax(element: args[0], bindings: [binding]).expression
        case .forAll(let binder), .exists(let binder), .choose(let binder):
            guard args.count == 2 else { return nil }
            let quantifier: QuantifiedExprSyntax.Quantifier = switch self {
            case .forAll: .universal
            case .exists: .existential
            default: .choose
            }
            let name = try IdentifierSyntax(validating: binderName(binder))
            let binding = try QuantifierBindingSyntax(names: [name], domain: args[0])
            return try .parentheses(QuantifiedExprSyntax(quantifier, bindings: [binding], body: args[1],
                colonTrivia: .space).expression)
        case .recordLiteral(let names):
            return TLAExpressionSource.record(.literal, names: names, values: args)
        case .recordAccess(let field) where args.count == 1:
            let base = ExprSyntax.parentheses(args[0])
            if isTLARecordFieldName(field) {
                let name = try RecordFieldNameSyntax(validating: field)
                return MemberAccessExprSyntax(base: base, fieldName: name).expression
            }
            return try Self.indexed(base, by: TLAValue.stringSyntax(field))
        case .except, .tupleReplacing:
            guard args.count == 3 else { return nil }
            let update = try Self.update(index: args[1], value: args[2])
            return try ExceptExprSyntax(base: args[0], updates: [update]).expression
        case .tupleSwapping where args.count == 3:
            guard let left = try Self.indexed(args[0], by: args[1]),
                  let right = try Self.indexed(args[0], by: args[2]) else { return nil }
            let updates = try [Self.update(index: args[1], value: right), Self.update(index: args[2], value: left)]
            return try ExceptExprSyntax(base: args[0], updates: updates).expression
        case .caseExpr(let hasOtherwise):
            return try Self.orderedCase(args, hasOtherwise: hasOtherwise)
        default: return nil
        }
    }

    private static func application(_ name: String, _ arguments: [ExprSyntax]) throws -> ExprSyntax {
        let callee = try ExprSyntax.reference(IdentifierSyntax(validating: name))
        return try OperatorApplicationExprSyntax(base: callee, arguments: arguments).expression
    }

    private static func indexed(_ base: ExprSyntax, by index: ExprSyntax) throws -> ExprSyntax? {
        let node = try FunctionEvaluationExprSyntax(base: base, arguments: [index], grouping: .byPrecedence)
        // The builder may add parentheses around the callee to enforce precedence.
        return node.base.expressionKind == base.expressionKind ? node.expression : nil
    }

    private static func update(index: ExprSyntax, value: ExprSyntax) throws -> ExceptUpdateSyntax {
        try ExceptUpdateSyntax(path: ExceptPathSyntax([.index(index)]), value: value)
    }

    private static func orderedCase(_ args: [ExprSyntax], hasOtherwise: Bool) throws -> ExprSyntax? {
        let branches = args.count - (hasOtherwise ? 1 : 0)
        guard branches >= 2, branches.isMultiple(of: 2) else { return nil }
        let condition = args[branches - 2], value = args[branches - 1]
        // The CASE constructor groups adjacent CASE children. Keep those existing
        // spellings separate until exact grouping is available.
        guard condition.expressionKind != .caseExpression, value.expressionKind != .caseExpression,
              !hasOtherwise || args[branches].expressionKind != .caseExpression else { return nil }
        var arms = [CaseArmSyntax(condition: condition, value: value)]
        if hasOtherwise { arms.append(.init(condition: nil, value: args[branches])) }
        var result = try CaseExprSyntax(arms: arms).expression
        // Mutually overlapping conditions use ordered IF arms before the final CASE.
        for index in stride(from: branches - 4, through: 0, by: -2) {
            result = .parentheses(IfThenElseExprSyntax(condition: args[index], thenExpression: args[index + 1],
                elseExpression: result).expression)
        }
        return result
    }
}

/// Match the lexical order of complete ASCII spellings across token boundaries in TLA+ and CFG sets.
func orderedLiteralElements<Node: SyntaxProtocol>(_ elements: [Node]) -> [Node] {
    let keyed = elements.map { value in
        (value, value.tokens().flatMap { [$0.leadingTrivia, $0.spelling] })
    }
    return keyed.sorted { $0.1.joined().lexicographicallyPrecedes($1.1.joined()) }.map(\.0)
}
