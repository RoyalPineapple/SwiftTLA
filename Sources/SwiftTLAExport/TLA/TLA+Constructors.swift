import TLAPlusSyntax
import TLAPlusSyntaxBuilder

// One constructor per TLA+ expression form the export writes. Each takes finished `TLA` values
// and decides the brackets of its own operands; no caller ever adds one.

extension TLA {
    // MARK: Atoms

    /// A reference to a variable, constant, parameter or nullary operator.
    public static func name(_ name: TLAName) -> TLA {
        TLA(GeneralIdentifierExprSyntax(name: .identifier(name.text)), .closed)
    }

    public static func bool(_ value: Bool) -> TLA {
        TLA(GeneralIdentifierExprSyntax(value), .closed)
    }

    public static func int(_ value: Int) -> TLA {
        if value >= 0 { return TLA(NumberLiteralExprSyntax(value), .closed) }
        // `Int.min` has no positive counterpart; it is written as a difference.
        guard value != .min else { return .infix(.minus, .int(value + 1), .int(1)) }
        return .prefix(.negate, .int(-value))
    }

    public static func string(_ value: String) -> TLA {
        TLA(StringLiteralExprSyntax(content: value), .closed)
    }

    // MARK: Operators

    public static func infix(_ op: TLAInfixOperator, _ left: TLA, _ right: TLA) -> TLA {
        let precedence = op.precedence
        return TLA(
            InfixOperatorExprSyntax(
                leftOperand: left.operand(of: precedence, spelling: op.rawValue, side: .left),
                operator: .infixOperator(op.rawValue, leadingTrivia: op.isSpaced ? .space : [], trailingTrivia: op.isSpaced ? .space : []),
                rightOperand: right.operand(of: precedence, spelling: op.rawValue, side: .right)),
            .applied(precedence, spelling: op.rawValue))
    }

    public static func prefix(_ op: TLAPrefixOperator, _ operand: TLA) -> TLA {
        let precedence = op.precedence
        let inner: ExprSyntax
        switch operand.binding {
        case .applied(_, let spelling) where operand.isPrefixApplication:
            // Prefix operators nest without brackets, except `- -x`, which would lex as `--`.
            inner = op == .negate && spelling == op.rawValue ? operand.bracketed : operand.syntax
        default:
            inner = operand.operand(of: precedence, spelling: op.rawValue, side: .right)
        }
        return TLA(
            PrefixOperatorExprSyntax(
                operator: .prefixOperator(op.rawValue, trailingTrivia: op.isKeyword ? .space : []),
                operand: inner),
            .applied(precedence, spelling: op.rawValue))
    }

    /// `x'`: the value of `x` in the next state.
    public static func prime(_ operand: TLA) -> TLA {
        TLA(
            PostfixOperatorExprSyntax(
                operand: operand.operand(of: .prime, spelling: "'", side: .left),
                operator: .postfixOperator("'")),
            .applied(.prime, spelling: "'"))
    }

    // MARK: Application

    /// `f[a, b]`.
    public static func apply(_ function: TLA, _ arguments: [TLA]) -> TLA {
        precondition(!arguments.isEmpty, "A function application has at least one argument")
        return TLA(
            FunctionApplicationExprSyntax(
                function: function.operand(of: .functionApplication, spelling: "[", side: .left),
                arguments: exprList(arguments)),
            .closed)
    }

    /// `Op(a, b)`.
    public static func call(_ name: TLAName, _ arguments: [TLA]) -> TLA {
        guard !arguments.isEmpty else { return .name(name) }
        let last = arguments.count - 1
        let list = ArgumentListSyntax(arguments.enumerated().map { index, argument in
            ArgumentSyntax(
                value: .expression(argument.syntax),
                trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLA(
            OperatorApplicationExprSyntax(
                callee: GeneralIdentifierExprSyntax(name: .identifier(name.text)),
                arguments: ArgumentClauseSyntax(arguments: list)),
            .closed)
    }

    // MARK: Collections

    /// `{a, b}`.
    public static func set(_ elements: [TLA]) -> TLA {
        TLA(SetEnumerationExprSyntax(elements: exprList(elements)), .closed)
    }

    /// `<<a, b>>`.
    public static func tuple(_ elements: [TLA]) -> TLA {
        TLA(TupleExprSyntax(leftAngle: .leftAngle("<<"), elements: exprList(elements), rightAngle: .rightAngle(">>")), .closed)
    }

    // MARK: Open forms

    /// `IF c THEN a ELSE b`.
    public static func ifThenElse(_ condition: TLA, _ yes: TLA, _ no: TLA) -> TLA {
        TLA(
            IfExprSyntax(
                ifKeyword: .keyword(.IF, trailingTrivia: .space),
                condition: condition.syntax,
                thenKeyword: .keyword(.THEN, leadingTrivia: .space, trailingTrivia: .space),
                thenBody: yes.syntax,
                elseKeyword: .keyword(.ELSE, leadingTrivia: .space, trailingTrivia: .space),
                elseBody: no.syntax),
            .open)
    }

    // MARK: Helpers

    var isPrefixApplication: Bool { syntax.is(PrefixOperatorExprSyntax.self) }

    private static func exprList(_ elements: [TLA]) -> ExprListSyntax {
        let last = elements.count - 1
        return ExprListSyntax(elements.enumerated().map { index, element in
            ExpressionElementSyntax(
                expression: element.syntax,
                trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
    }
}
