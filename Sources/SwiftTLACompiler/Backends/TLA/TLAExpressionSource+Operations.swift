import TLAPlusSyntax
import Foundation
import SwiftTLA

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
