import TLAPlusSyntax
import TLAPlusSyntaxBuilder

extension ConfiguredInt64 {
    func definitionSyntax() throws -> DeclListSyntax {
        let math = try IdentifierSyntax(validating: prefix + "Math")
        let sequence = try IdentifierSyntax(validating: prefix + "Seq")
        let a = try IdentifierSyntax(validating: prefix + "A")
        let b = try IdentifierSyntax(validating: prefix + "B")
        let low = try IdentifierSyntax(validating: prefix + "Low")
        let second = try IdentifierSyntax(validating: prefix + "Second")
        let first = try IdentifierSyntax(validating: prefix + "First")
        let high = try IdentifierSyntax(validating: prefix + "High")
        let radix = ExprSyntax.integer(65_536)
        let tag = StringLiteralExprSyntax(content: Self.tag).expression
        let signedMinimum = TLAValue.integerSyntax(-32_768)
        let signedMaximum = ExprSyntax.integer(32_767)

        func indented(_ spaces: Int) -> Trivia { .newline + .spaces(spaces) }

        func instance(_ name: IdentifierSyntax, of module: String) throws -> DeclSyntax {
            let declaration = try InstanceDeclSyntax(name.text, module: ModuleNameSyntax(validating: module), substitutions: [])
            return try .local(LocalDeclSyntax(declaration: .instance(declaration)))
        }

        func call(_ reference: ExprSyntax, _ arguments: [ExprSyntax]) throws -> ExprSyntax {
            try OperatorApplicationExprSyntax(base: reference, arguments: arguments).expression
        }

        func arithmetic(_ operation: ExprSyntax.Operator, _ lhs: ExprSyntax, _ rhs: ExprSyntax) throws -> ExprSyntax {
            let member = QualifiedReferenceExprSyntax(qualifier: math, member: OperatorReferenceExprSyntax(operator: operation))
            return try call(member.expression, [lhs, rhs])
        }

        func at(_ word: ExprSyntax, _ position: ExprSyntax) throws -> ExprSyntax {
            try FunctionEvaluationExprSyntax(base: word, arguments: [position]).expression
        }

        func limb(_ word: IdentifierSyntax, _ position: UInt) throws -> ExprSyntax {
            try at(.reference(word), .integer(position))
        }

        func different(_ lhs: ExprSyntax, _ rhs: ExprSyntax) throws -> ExprSyntax {
            try InfixOperatorExprSyntax(leftOperand: lhs, operator: OperatorReferenceExprSyntax(validatingSpelling: "#"),
                rightOperand: rhs).expression
        }

        func definition(_ name: String, _ parameters: [IdentifierSyntax], body: ExprSyntax,
                        multiline: Bool = false) throws -> DeclSyntax {
            let declaration = try multiline
                ? OperatorDeclSyntax(name, parameters: parameters, body: body, bodyTrivia: indented(4))
                : OperatorDeclSyntax(name, parameters: parameters, body: body)
            return try .local(LocalDeclSyntax(declaration: .definition(declaration)))
        }

        // Low limbs are unsigned. Their sums, including carry, fit in a TLC IntValue.
        // The signed high limb retains any overflow until CanAdd checks its bounds.
        func sum(_ position: UInt) throws -> ExprSyntax {
            try arithmetic(.add, limb(a, position), limb(b, position))
        }

        func sum(_ position: UInt, carrying prior: IdentifierSyntax) throws -> ExprSyntax {
            try arithmetic(.add, sum(position), arithmetic(.div, .reference(prior), radix))
        }

        func addition() throws -> ExprSyntax {
            let limbs = try [(low, sum(5)), (second, sum(4, carrying: low)),
                             (first, sum(3, carrying: second)), (high, sum(2, carrying: first))]
            let declarations = try limbs.map { limb, body in
                try DeclSyntax.definition(OperatorDeclSyntax(limb.text, body: body))
            }
            let word = try ExprSyntax.tuple([tag, .reference(high)] + [first, second, low].map {
                try arithmetic(.percent, .reference($0), radix)
            })
            return try LetInExprSyntax(declarations: declarations, body: word,
                declarationTrivia: [.space, indented(8), indented(8), indented(8)], inTrivia: indented(4)).expression
        }

        func signedBounds(_ value: ExprSyntax) throws -> ExprSyntax {
            try .binary(arithmetic(.lessThanOrEqual, signedMinimum, value), .and,
                arithmetic(.lessThanOrEqual, value, signedMaximum))
        }

        func additionBound() throws -> ExprSyntax {
            let addition = try call(.reference(IdentifierSyntax(validating: add)), [.reference(a), .reference(b)])
            let top = try OperatorDeclSyntax(high.text, body: at(addition, .integer(2)))
            return try LetInExprSyntax(declarations: [.definition(top)], body: signedBounds(.reference(high)),
                declarationTrivia: [.space], inTrivia: indented(4)).expression
        }

        func comparison() throws -> ExprSyntax {
            var tail = try arithmetic(.lessThan, limb(a, 5), limb(b, 5))
            for position in [UInt(4), 3, 2] {
                let lhs = try limb(a, position)
                let rhs = try limb(b, position)
                tail = try IfThenElseExprSyntax(condition: different(lhs, rhs), thenExpression: arithmetic(.lessThan, lhs, rhs),
                    elseExpression: tail, thenTrivia: .space, elseTrivia: indented(4)).expression
            }
            return tail
        }

        func rangeCheck() throws -> ExprSyntax {
            let len = try QualifiedReferenceExprSyntax(qualifier: sequence, member: IdentifierSyntax(validating: "Len")).expression
            let wrongLength = try different(call(len, [.reference(a)]), .integer(5))
            let hasTag = try ExprSyntax.equal(limb(a, 1), tag)
            let highBounds = try signedBounds(limb(a, 2))
            let selected = try at(.reference(a), .reference(low))
            let unsignedBounds = try ExprSyntax.binary(arithmetic(.lessThanOrEqual, .integer(0), selected), .and,
                arithmetic(.lessThanOrEqual, selected, .integer(65_535)))
            let indices = try QuantifierBindingSyntax(names: [low], domain: arithmetic(.range, .integer(3), .integer(5)))
            let lowerLimbs = try QuantifiedExprSyntax(.universal, bindings: [indices], body: unsignedBounds,
                colonTrivia: .space, bodyTrivia: indented(15)).expression
            // The first conjunction bullet follows "    ELSE " at column nine.
            let shaped = try JunctionListExprSyntax(junction: .and, authoredItems: [
                .init(hasTag, bulletTrivia: [], elementTrivia: .space),
                .init(highBounds, bulletTrivia: indented(9), elementTrivia: .space),
                .init(lowerLimbs, bulletTrivia: indented(9), elementTrivia: .space)
            ], startingColumn: 9).expression
            return try IfThenElseExprSyntax(condition: wrongLength, thenExpression: .boolean(false), elseExpression: shaped,
                thenTrivia: .space, elseTrivia: indented(4)).expression
        }

        let parameters = [a, b]
        let lessReference = try ExprSyntax.reference(IdentifierSyntax(validating: less))
        let lessAB = try call(lessReference, [.reference(a), .reference(b)])
        let lessBA = try call(lessReference, [.reference(b), .reference(a)])
        return try DeclListSyntax([
            instance(math, of: "Integers"), instance(sequence, of: "Sequences"),
            definition(add, parameters, body: addition(), multiline: true),
            definition(canAdd, parameters, body: additionBound(), multiline: true),
            definition(less, parameters, body: comparison(), multiline: true),
            definition(lessEqual, parameters, body: PrefixOperatorExprSyntax(operator: .not, operand: lessBA).expression),
            definition(greater, parameters, body: lessBA),
            definition(greaterEqual, parameters, body: PrefixOperatorExprSyntax(operator: .not, operand: lessAB).expression),
            definition(inRange, [a], body: rangeCheck(), multiline: true)
        ])
    }
}
