import SwiftTLACompilerSupport
import Foundation
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftParser
import SwiftSyntax
import Testing

@Suite struct SignedIntegerSemanticsTests {
    @Test("large machine integers use small TLA literals in scalar and nested values")
    func largeIntegerRendering() throws {
        let minimum = "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)"
        let maximum = "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)"
        #expect(TLAValue.int(.min).description == minimum)
        #expect(TLAValue.int(.max).description == maximum)
        #expect(TLAValue.int(2_147_483_648).description == "(2 * 1000000000 + 147483648)")
        #expect(TLAValue.int(-2_147_483_648).description == "(-2 * 1000000000 - 147483648)")
        #expect(TLAValue.tuple([.int(.min), .int(Int.max)]).description == "<<\(minimum), \(maximum)>>")
        #expect(TLAValue.set([.int(.min)]).description == "{\(minimum)}")
        let radixBoundaries: [(Int, String)] = [
            (.min, minimum),
            (.max, maximum),
            (0, "0"),
            (1_000_000_000, "1000000000"),
            (-1_000_000_000, "-1000000000"),
            (-2_000_000_000, "(-2 * 1000000000 + 0)"),
            (-2_000_000_001, "(-2 * 1000000000 - 1)"),
            (1_000_000_000_000_000_000, "(1000000000 * 1000000000 + 0)"),
            (1_000_000_000_000_000_001, "(1000000000 * 1000000000 + 1)"),
            (1_000_000_000_999_999_999, "(1000000000 * 1000000000 + 999999999)"),
            (1_000_000_001_000_000_000, "((1 * 1000000000 + 1) * 1000000000 + 0)"),
            (-1_000_000_000_000_000_000, "(-1000000000 * 1000000000 + 0)"),
            (-1_000_000_000_000_000_001, "(-1000000000 * 1000000000 - 1)"),
        ]
        func expectedConfiguredWord(_ value: Int) -> String {
            var high = value
            var low: [Int] = []
            for _ in 0..<3 {
                let (quotient, remainder) = high.quotientAndRemainder(dividingBy: 65_536)
                low.append(remainder < 0 ? remainder + 65_536 : remainder)
                high = remainder < 0 ? quotient - 1 : quotient
            }
            let limbs = ([high] + low.reversed()).map(String.init).joined(separator: ", ")
            return "<<\"__SwiftTLA_UTF8_V1__INT64\", \(limbs)>>"
        }
        for (value, expected) in radixBoundaries {
            #expect(TLAValue.int(value).description == expected)
            let specification = TLASpec(name: "MinimumIntegerLiteral", variables: [NamedVar(
                name: "minimum", initialization: .value(.int(value)), generatedSwiftType: "Int", origin: .source)],
                actions: [], invariants: [])
            let compilation = try specification.compile()
            do {
                let rendered = try compilation.productExport().tlaBundle.tla
                let scalar = (-2_147_483_648...2_147_483_647).contains(value)
                    ? expected : expectedConfiguredWord(value)
                let assignment = "  /\\ minimum = \(scalar)"
                #expect(rendered.split(separator: "\n").contains(Substring(assignment)))
            } catch {
                Issue.record("A valid signed literal \(value) failed its emitted-output check: \(error)")
            }
            if value < 0, value != .min {
                // The generated machine of an authored struct whose stored state starts at the literal.
                let model = try CompiledModel(fixtureSource: """
                @TLAModel
                struct MinimumIntegerLiteral {
                    private(set) var minimum: Int = \(value)
                }
                """, declarationNamed: "MinimumIntegerLiteral")
                let authoredField = try #require(model.program.layout.testVariableID(named: "minimum"))
                let slot = try #require(nativeVariableSlots(model.program.layout)[authoredField])
                func initialStates(in node: Syntax) -> FunctionDeclSyntax? {
                    if let function = node.as(FunctionDeclSyntax.self), function.name.text == "_initialStates" {
                        return function
                    }
                    for child in node.children(viewMode: .sourceAccurate) {
                        if let found = initialStates(in: child) { return found }
                    }
                    return nil
                }
                let declaration = try #require(try model.nativeMembers().compactMap { initialStates(in: Syntax($0)) }.first)
                try #require(!declaration.hasError)
                let binding = "let \(slot): \(nativeIntType) = \(value)"
                try #require(declaration.description.components(separatedBy: binding).count == 2)
            }
        }
    }

    @Test("Right-first operations preserve the first operand failure")
    func rightOperandFailurePrecedesLeft() {
        let overflow = StateExpr.add(.int(Int.max), .int(1))
        let divisionByZero = StateExpr.divide(.int(1), .int(0))
        let expressions: [StateExpr] = [
            .divide(overflow, divisionByZero),
            .integerDivide(overflow, divisionByZero),
            .modulo(overflow, divisionByZero),
            .in(overflow, .setLiteral([divisionByZero]))
        ]
        for expression in expressions {
            #expect(throws: EvalError.divisionByZero) {
                try compiledValue(expression)
            }
        }
        #expect(throws: EvalError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try compiledValue(.add(overflow, divisionByZero))
        }
    }

    @Test("integer division rounds toward negative infinity")
    func floorDivision() throws {
        let cases: [(Int, Int, Int)] = [
            (5, 2, 2), (-5, 2, -3), (5, -2, -3), (-5, -2, 2),
            (-6, 2, -3), (6, -2, -3), (1, -2, -1), (-1, 2, -1),
            (0, -2, 0), (Int.min, 1, Int.min), (Int.max, -1, -Int.max)
        ]
        for (dividend, divisor, expected) in cases {
            #expect(try compiledValue(.divide(.int(dividend), .int(divisor))) == .int(expected))
            #expect(try compiledValue(.integerDivide(.int(dividend), .int(divisor))) == .int(expected))
            for operation in [CompiledOperation.divide, .integerDivide] {
                var stack: [CompiledValue] = [.boolean(true), .integer(divisor), .integer(dividend)]
                try operation.apply(to: &stack, operandCount: 2)
                #expect(stack == [.boolean(true), .integer(expected)])
            }
        }
    }

    @Test("modulo has a nonnegative remainder for positive divisors")
    func nonnegativeRemainders() throws {
        let cases: [(Int, Int, Int)] = [
            (5, 2, 1), (-5, 2, 1), (-6, 2, 0), (0, 2, 0),
            (-1, Int.max, Int.max - 1), (Int.min, Int.max, Int.max - 1)
        ]
        for (dividend, divisor, expected) in cases {
            #expect(try compiledValue(.modulo(.int(dividend), .int(divisor))) == .int(expected))
            var stack: [CompiledValue] = [.boolean(true), .integer(divisor), .integer(dividend)]
            try CompiledOperation.modulo.apply(to: &stack, operandCount: 2)
            #expect(stack == [.boolean(true), .integer(expected)])
        }
    }

    @Test("modulo rejects negative divisors before machine-integer remainder")
    func rejectsNegativeDivisors() {
        for divisor in [-1, -2, Int.min] {
            #expect(throws: EvalError.negativeModuloDivisor(divisor)) {
                try compiledValue(.modulo(.int(Int.min), .int(divisor)))
            }
        }
        #expect(throws: EvalError.divisionByZero) {
            try compiledValue(.modulo(.int(1), .int(0)))
        }
    }
}
