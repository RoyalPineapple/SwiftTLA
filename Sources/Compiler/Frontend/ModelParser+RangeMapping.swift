import SwiftSyntax
import SwiftTLA

extension ParserSession {
    struct IntegerRangeParts {
        let lower: [ExprSyntax]
        let upper: [ExprSyntax]
        let closed: Bool
    }

    /// Keep a written Swift range distinct from an unordered set, including when
    /// either endpoint is an arithmetic expression in an unfurled operator sequence.
    static func integerRangeParts(_ syntax: ExprSyntax) -> IntegerRangeParts? {
        let elements: [ExprSyntax]
        if let infix = syntax.as(InfixOperatorExprSyntax.self) {
            elements = [infix.leftOperand, infix.operator, infix.rightOperand]
        } else if let sequence = syntax.as(SequenceExprSyntax.self) {
            elements = Array(sequence.elements)
        } else { return nil }
        var range: (index: Int, closed: Bool)?
        for index in stride(from: 1, to: elements.count, by: 2) {
            guard let op = elements[index].as(BinaryOperatorExprSyntax.self)?.operator.text else { return nil }
            switch op {
            case "...", "..<":
                guard range == nil else { return nil }
                range = (index, op == "...")
            case "+", "-", "*", "/", "%": break
            default: return nil
            }
        }
        guard let range else { return nil }
        return .init(lower: Array(elements.prefix(range.index)), upper: Array(elements.dropFirst(range.index + 1)), closed: range.closed)
    }

    /// Swift maps in ascending order. The element at one-based position i is
    /// start + (i - 1), including for a range starting at Int.min.
    func decodeRangeMap(_ range: IntegerRangeParts, scope: TypedFacadeScope, parameter: String, body: StateExpr) -> StateExpr? {
        guard let lower = decodeTypedInfix(range.lower, scope: scope), let upper = decodeTypedInfix(range.upper, scope: scope) else {
            return nil
        }
        let names = lower.freeVariableNames.union(upper.freeVariableNames).union(body.freeVariableNames).union([parameter])
        let first = StateExpr.freshBoundName("__rangeStart", avoiding: names)
        let last = StateExpr.freshBoundName("__rangeEnd", avoiding: names)
        let index = StateExpr.freshBoundName("__rangeIndex", avoiding: names)
        let difference = StateExpr.subtract(.variable(last), .variable(first))
        let count = range.closed ? StateExpr.add(difference, .int(1)) : difference
        let element = StateExpr.add(.variable(first), .subtract(.variable(index), .int(1)))
        let sequence = StateExpr.sequenceFromFunction(.functionLiteral(.integerRange(.int(1), count), index,
            .letValue(parameter, element, body)))
        return .letValue(first, lower, .letValue(last, upper, sequence))
    }
}
