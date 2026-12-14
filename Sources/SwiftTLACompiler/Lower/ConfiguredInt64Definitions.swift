import TLAPlusSyntax
import TLAPlusSyntaxBuilder
import SwiftTLA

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

        // A low limb's floor quotient is its carry (or borrow). Leave the
        // high limb signed and unsliced until the caller checks overflow.
        func combine(_ operation: ExprSyntax.Operator) throws -> ExprSyntax {
            let positions: [(IdentifierSyntax, UInt)] = [(low, 5), (second, 4), (first, 3), (high, 2)]
            let declarations = try positions.enumerated().map { index, entry in
                let (name, position) = entry
                let raw = try arithmetic(operation, limb(a, position), limb(b, position))
                let value = try index == 0 ? raw
                    : arithmetic(.add, raw, arithmetic(.div, .reference(positions[index - 1].0), radix))
                return try DeclSyntax.definition(OperatorDeclSyntax(name.text, body: value))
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

        func signedResultBound(_ name: String) throws -> ExprSyntax {
            let result = try call(.reference(IdentifierSyntax(validating: name)), [.reference(a), .reference(b)])
            let top = try OperatorDeclSyntax(high.text, body: at(result, .integer(2)))
            return try LetInExprSyntax(declarations: [.definition(top)], body: signedBounds(.reference(high)),
                declarationTrivia: [.space], inTrivia: indented(4)).expression
        }

        func product() throws -> ExprSyntax {
            let byteRadix = ExprSyntax.integer(256)
            let left = try (0..<8).map { try IdentifierSyntax(validating: prefix + "LeftByte" + String($0)) }
            let right = try (0..<8).map { try IdentifierSyntax(validating: prefix + "RightByte" + String($0)) }
            let columns = try (0..<15).map { try IdentifierSyntax(validating: prefix + "ProductColumn" + String($0)) }

            func bytes(_ word: IdentifierSyntax, names: [IdentifierSyntax]) throws -> [DeclSyntax] {
                try names.enumerated().map { index, name in
                    let field = try limb(word, UInt(5 - index / 2))
                    let value = try arithmetic(index.isMultiple(of: 2) ? .percent : .div, field, byteRadix)
                    return try .definition(OperatorDeclSyntax(name.text, body: value))
                }
            }

            func column(_ index: Int) throws -> ExprSyntax {
                // A column has at most eight products of signed or unsigned bytes.
                let partials = try (max(0, index - 7)...min(index, 7)).map { offset in
                    try arithmetic(.multiply, .reference(left[offset]), .reference(right[index - offset]))
                }
                let sum = try partials.dropFirst().reduce(partials[0]) { try arithmetic(.add, $0, $1) }
                if index == 0 { return sum }
                let carry = try arithmetic(.div, .reference(columns[index - 1]), byteRadix)
                return try arithmetic(.add, sum, carry)
            }

            func byte(_ index: Int) throws -> ExprSyntax {
                try arithmetic(.percent, .reference(columns[index]), byteRadix)
            }

            func pair(_ index: Int, highByte: ExprSyntax) throws -> ExprSyntax {
                try arithmetic(.add, arithmetic(.multiply, highByte, byteRadix), byte(index))
            }

            let topByte = try byte(7)
            let signedByte = try IfThenElseExprSyntax(condition: arithmetic(.lessThan, topByte, .integer(128)),
                thenExpression: topByte, elseExpression: arithmetic(.subtract, topByte, byteRadix)).expression
            let fitsSign = try IdentifierSyntax(validating: prefix + "ProductSign")
            let sign = try IfThenElseExprSyntax(condition: arithmetic(.lessThan, topByte, .integer(128)),
                thenExpression: .integer(0), elseExpression: TLAValue.integerSyntax(-1)).expression
            let signByte = try arithmetic(.percent, .reference(fitsSign), byteRadix)
            // The product fits precisely when its upper columns are sign extension of the low word.
            var fits = ExprSyntax.equal(.reference(columns[14]), .reference(fitsSign))
            for index in 8..<14 {
                fits = try .binary(fits, .and, .equal(byte(index), signByte))
            }
            let word = try ExprSyntax.tuple([tag, pair(6, highByte: .parentheses(signedByte)),
                pair(4, highByte: byte(5)), pair(2, highByte: byte(3)), pair(0, highByte: byte(1))])
            let coefficients = try columns.enumerated().map { index, name in
                try DeclSyntax.definition(OperatorDeclSyntax(name.text, body: column(index)))
            }
            let declarations = try bytes(a, names: left) + bytes(b, names: right) + coefficients
                + [.definition(OperatorDeclSyntax(fitsSign.text, body: sign))]
            return try LetInExprSyntax(declarations: declarations, body: .tuple([word, fits]),
                declarationTrivia: [.space] + Array(repeating: indented(8), count: declarations.count - 1),
                inTrivia: indented(4)).expression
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
        var declarations = try [
            instance(math, of: "Integers"), instance(sequence, of: "Sequences"),
            definition(add, parameters, body: combine(.add), multiline: true),
            definition(canAdd, parameters, body: signedResultBound(add), multiline: true)
        ]
        if extendedArithmetic.contains(.subtract) {
            declarations += try [
                definition(subtract, parameters, body: combine(.subtract), multiline: true),
                definition(canSubtract, parameters, body: signedResultBound(subtract), multiline: true)
            ]
        }
        if extendedArithmetic.contains(.multiply) {
            let outcome = try call(.reference(IdentifierSyntax(validating: multiplyOutcome)), [.reference(a), .reference(b)])
            declarations += try [
                definition(multiplyOutcome, parameters, body: product(), multiline: true),
                definition(multiply, parameters, body: at(outcome, .integer(1))),
                definition(canMultiply, parameters, body: at(outcome, .integer(2)))
            ]
        }
        declarations += try [
            definition(less, parameters, body: comparison(), multiline: true),
            definition(lessEqual, parameters, body: PrefixOperatorExprSyntax(operator: .not, operand: lessBA).expression),
            definition(greater, parameters, body: lessBA),
            definition(greaterEqual, parameters, body: PrefixOperatorExprSyntax(operator: .not, operand: lessAB).expression),
            definition(inRange, [a], body: rangeCheck(), multiline: true)
        ]
        return DeclListSyntax(declarations)
    }
}
