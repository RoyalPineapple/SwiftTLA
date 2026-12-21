import SwiftTLAFormalStrings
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

    /// `instance!name`: a definition of a module seen through an `INSTANCE`.
    public static func name(_ name: TLAName, in instance: TLAName) -> TLA {
        TLA(GeneralIdentifierExprSyntax(prefixElements: [IdPrefixElementSyntax(name: .identifier(instance.text))],
            name: .identifier(name.text)), .closed)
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
        TLA(StringLiteralExprSyntax(content: FormalStringEncoding.encode(value)), .closed)
    }

    /// The decoder compares the on-wire prefix itself. Passing this marker through
    /// string(_:) would escape it as a user value beginning with that prefix.
    static var formalStringPrefix: TLA {
        TLA(StringLiteralExprSyntax(content: FormalStringEncoding.prefix), .closed)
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

    /// `LAMBDA x, y : e`: an operator written where an operator is wanted as an argument.
    public static func lambda(_ parameters: [TLAName], _ body: TLA) -> TLA {
        precondition(!parameters.isEmpty, "A LAMBDA takes at least one parameter")
        let last = parameters.count - 1
        let list = NameListSyntax(parameters.enumerated().map { index, name in
            NameElementSyntax(name: .identifier(name.text), trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLA(
            LambdaExprSyntax(
                lambdaKeyword: .keyword(.LAMBDA, trailingTrivia: .space), parameters: list,
                colon: .colonToken(leadingTrivia: .space, trailingTrivia: .space), body: body.syntax),
            .open)
    }

    // MARK: Collections

    /// `{a, b}`.
    public static func set(_ elements: [TLA]) -> TLA {
        TLA(SetEnumerationExprSyntax(elements: exprList(elements)), .closed)
    }

    /// `[x \in S |-> e]`: the function that gives `e` for every member of `S`.
    public static func function(_ variable: TLAName, in domain: TLA, _ value: TLA) -> TLA {
        let bound = QuantifierBoundSyntax(
            binder: .names(NameListSyntax([NameElementSyntax(name: .identifier(variable.text))])),
            inOperator: .infixOperator("\\in", leadingTrivia: .space, trailingTrivia: .space),
            domain: domain.binding == .open ? domain.bracketed : domain.syntax)
        return TLA(
            FunctionConstructorExprSyntax(
                bounds: QuantifierBoundListSyntax([bound]), mapsTo: .mapsTo("|->", leadingTrivia: .space, trailingTrivia: .space),
                body: value.syntax),
            .closed)
    }

    /// `[S -> T]`: every function from `S` to `T`.
    public static func functionSet(_ domain: TLA, _ codomain: TLA) -> TLA {
        TLA(
            FunctionSetExprSyntax(
                domain: domain.binding == .closed ? domain.syntax : domain.bracketed,
                arrow: .arrow("->", leadingTrivia: .space, trailingTrivia: .space),
                codomain: codomain.binding == .closed ? codomain.syntax : codomain.bracketed),
            .closed)
    }

    /// `[a |-> x, b |-> y]`.
    public static func record(_ fields: [(TLAName, TLA)]) -> TLA {
        guard !fields.isEmpty else { return .tuple([]) }
        let last = fields.count - 1
        let list = RecordFieldListSyntax(fields.enumerated().map { index, field in
            RecordFieldSyntax(
                name: .identifier(field.0.text), mapsTo: .mapsTo("|->", leadingTrivia: .space, trailingTrivia: .space),
                value: field.1.syntax, trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLA(RecordConstructorExprSyntax(fields: list), .closed)
    }

    /// `[a: S, b: T]`: every record with those parts.
    public static func recordSet(_ fields: [(TLAName, TLA)]) -> TLA {
        // [] is the temporal operator. The empty record is the empty function.
        guard !fields.isEmpty else { return .set([.record([])]) }
        let last = fields.count - 1
        let list = RecordFieldSetListSyntax(fields.enumerated().map { index, field in
            RecordFieldSetSyntax(
                name: .identifier(field.0.text), colon: .colonToken(trailingTrivia: .space),
                domain: field.1.syntax, trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLA(RecordSetExprSyntax(fields: list), .closed)
    }

    /// `r.a`.
    public static func field(_ base: TLA, _ name: TLAName) -> TLA {
        TLA(
            RecordFieldAccessExprSyntax(
                base: base.operand(of: .functionApplication, spelling: ".", side: .left), field: .identifier(name.text)),
            .closed)
    }

    /// `[r EXCEPT !.a = x]`.
    public static func except(_ base: TLA, field name: TLAName, _ value: TLA) -> TLA {
        except(base, path: [.exceptFieldComponent(ExceptFieldComponentSyntax(field: .identifier(name.text)))], value)
    }

    /// `[f EXCEPT ![k] = x]`.
    public static func except(_ base: TLA, index: TLA, _ value: TLA) -> TLA {
        except(base, path: [.exceptIndexComponent(ExceptIndexComponentSyntax(indices: exprList([index])))], value)
    }

    private static func except(_ base: TLA, path: ExceptComponentListSyntax, _ value: TLA) -> TLA {
        let spec = ExceptSpecSyntax(
            components: path, equal: .infixOperator("=", leadingTrivia: .space, trailingTrivia: .space), value: value.syntax)
        return TLA(
            ExceptExprSyntax(
                base: base.syntax, exceptKeyword: .keyword(.EXCEPT, leadingTrivia: .space, trailingTrivia: .space),
                updates: ExceptSpecListSyntax([spec])),
            .closed)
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

// MARK: - Lists, quantifiers and temporal forms

extension TLA {
    public enum Quantifier: Sendable { case forAll, exists }

    /// A bulleted `/\` list, one conjunct per line. One conjunct is written bare; none is `TRUE`.
    public static func conjunction(_ conjuncts: [TLA]) -> TLA {
        guard conjuncts.count > 1 else { return conjuncts.first ?? .bool(true) }
        let items = conjuncts.map { conjunct in
            ConjunctionItemSyntax(
                leadingTrivia: .newline + .spaces(4),
                conjunctionBullet: .conjunctionBullet("/\\", trailingTrivia: .space),
                expression: conjunct.listItem)
        }
        return TLA(ConjunctionExprSyntax(items: ConjunctionItemListSyntax(items)), .open)
    }

    /// A bulleted `\/` list, one disjunct per line. One disjunct is written bare; none is `FALSE`.
    public static func disjunction(_ disjuncts: [TLA]) -> TLA {
        guard disjuncts.count > 1 else { return disjuncts.first ?? .bool(false) }
        let items = disjuncts.map { disjunct in
            DisjunctionItemSyntax(
                leadingTrivia: .newline + .spaces(4),
                disjunctionBullet: .disjunctionBullet("\\/", trailingTrivia: .space),
                expression: disjunct.listItem)
        }
        return TLA(DisjunctionExprSyntax(items: DisjunctionItemListSyntax(items)), .open)
    }

    /// `\A x \in S : p` or `\E x \in S : p`.
    public static func quantified(_ quantifier: Quantifier, _ variable: TLAName, in domain: TLA, _ body: TLA) -> TLA {
        let token: TokenSyntax =
            switch quantifier {
            case .forAll: .universalQuantifier("\\A", trailingTrivia: .space)
            case .exists: .existentialQuantifier("\\E", trailingTrivia: .space)
            }
        let bound = QuantifierBoundSyntax(
            binder: .names(NameListSyntax([NameElementSyntax(name: .identifier(variable.text))])),
            inOperator: .infixOperator("\\in", leadingTrivia: .space, trailingTrivia: .space),
            // The domain ends at the colon, so only another open form inside it needs brackets.
            domain: domain.binding == .open ? domain.bracketed : domain.syntax)
        return TLA(
            BoundQuantifierExprSyntax(
                quantifier: token,
                bounds: QuantifierBoundListSyntax([bound]),
                colon: .colonToken(leadingTrivia: .space, trailingTrivia: .space),
                body: body.syntax),
            .open)
    }

    /// `{x \in S : p}`: the members of `S` that satisfy `p`.
    public static func filter(_ variable: TLAName, in domain: TLA, _ predicate: TLA) -> TLA {
        TLA(
            SubsetOfExprSyntax(
                leftBrace: .leftBraceToken(),
                binder: .name(.identifier(variable.text)),
                inOperator: .infixOperator("\\in", leadingTrivia: .space, trailingTrivia: .space),
                domain: domain.binding == .open ? domain.bracketed : domain.syntax,
                colon: .colonToken(leadingTrivia: .space, trailingTrivia: .space),
                predicate: predicate.syntax,
                rightBrace: .rightBraceToken()),
            .closed)
    }

    /// `{e : x \in S}`: `e` for every member of `S`.
    public static func map(_ element: TLA, _ variable: TLAName, in domain: TLA) -> TLA {
        let bound = QuantifierBoundSyntax(
            binder: .names(NameListSyntax([NameElementSyntax(name: .identifier(variable.text))])),
            inOperator: .infixOperator("\\in", leadingTrivia: .space, trailingTrivia: .space),
            domain: domain.binding == .open ? domain.bracketed : domain.syntax)
        return TLA(
            SetOfAllExprSyntax(
                element: element.binding == .open ? element.bracketed : element.syntax,
                colon: .colonToken(leadingTrivia: .space, trailingTrivia: .space),
                bounds: QuantifierBoundListSyntax([bound])),
            .closed)
    }

    /// `CHOOSE x \in S : p`.
    public static func choose(_ variable: TLAName, in domain: TLA, _ predicate: TLA) -> TLA {
        TLA(
            ChooseExprSyntax(
                chooseKeyword: .keyword(.CHOOSE, trailingTrivia: .space),
                binder: .name(.identifier(variable.text)),
                bound: BoundClauseSyntax(
                    inOperator: .infixOperator("\\in", leadingTrivia: .space, trailingTrivia: .space),
                    domain: domain.binding == .open ? domain.bracketed : domain.syntax),
                colon: .colonToken(leadingTrivia: .space, trailingTrivia: .space),
                predicate: predicate.syntax),
            .open)
    }

    /// `LET name == value IN body`.
    public static func letIn(_ name: TLAName, _ value: TLA, _ body: TLA) -> TLA {
        let definition = OperatorDeclSyntax(
            signature: .identifier(IdentifierLHSSyntax(name: .identifier(name.text))),
            defineEquals: .defineEquals("==", leadingTrivia: .space, trailingTrivia: .space),
            body: value.syntax)
        return TLA(
            LetExprSyntax(
                letKeyword: .keyword(.LET, trailingTrivia: .space),
                definitions: LetDefinitionListSyntax([.operatorDecl(definition)]),
                inKeyword: .keyword(.IN, leadingTrivia: .space, trailingTrivia: .space),
                body: body.syntax),
            .open)
    }

    /// `[A]_v`: a step that is an `A` step or leaves `v` unchanged.
    public static func stepOrStutter(_ action: TLA, _ subscript: TLAName) -> TLA {
        TLA(
            ActionExprSyntax(
                leftDelimiter: .leftSquareToken(),
                actions: exprList([action]),
                rightDelimiter: .rightSquareUnderscoreToken(),
                subscript: GeneralIdentifierExprSyntax(name: .identifier(`subscript`.text))),
            .closed)
    }

    public enum FairnessKind: Sendable { case weak, strong }

    /// `WF_v(A)` or `SF_v(A)`.
    public static func fairness(_ kind: FairnessKind, _ subscript: TLAName, _ action: TLA) -> TLA {
        fairness(kind, frame: .name(`subscript`), action)
    }

    static func fairness(_ kind: FairnessKind, frame: TLA, _ action: TLA) -> TLA {
        TLA(
            FairnessExprSyntax(
                fairnessSpecifier: .keyword(kind == .weak ? .WF_ : .SF_),
                subscript: frame.syntax.is(GeneralIdentifierExprSyntax.self) ? frame.syntax : frame.bracketed,
                leftParen: .leftParenToken(),
                action: action.syntax,
                rightParen: .rightParenToken()),
            .closed)
    }

    /// As an item of a bulleted list. A nested bulleted list would need its own column, so it is
    /// bracketed; everything else ends at the next bullet.
    private var listItem: ExprSyntax {
        syntax.is(ConjunctionExprSyntax.self) || syntax.is(DisjunctionExprSyntax.self) ? bracketed : syntax
    }
}
