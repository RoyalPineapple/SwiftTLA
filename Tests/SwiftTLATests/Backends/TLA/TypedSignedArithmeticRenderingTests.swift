import SwiftTLAExport
import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedSignedArithmeticRenderingTests {
    @Test("The formal divide and modulo operations round toward minus infinity",
          arguments: [CompiledOperation.divide, .integerDivide])
    func nestedSignedDivision(operation: CompiledOperation) throws {
        let compiled = try TLASpec(name: "Signed", variables: [], actions: [], invariants: []).compile()
        let evaluator = IREvaluator(variableValues: [:], operators: compiled.semantics.operators)
        let three = IRExpr.value(.integer(3))
        let dividend = IRExpr(operation: .add, resultType: .int, children: [three, .value(.integer(2))])
        let division = IRExpr(operation: operation, resultType: .int, children: [dividend, .value(.integer(-2))])
        let modulo = IRExpr(operation: .modulo, resultType: .int, children: [division, three])
        #expect(try evaluator.evaluate(division) == .integer(-3))
        #expect(try evaluator.evaluate(modulo) == .integer(0))
    }

    @Test("The checked Swift quotient and remainder keep the original signs and operands")
    func checkedSwiftDivision() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Signed {
                private(set) var __Signed_dividend0 = 0
                @Action mutating func update() { __Signed_dividend0 = ((3 + 2) / -2) % 3 }
            }
            """, declaration: "Signed")
        let quotient = try turn.expression("SwiftDiv")
        #expect(quotient.is(IfExprSyntax.self))
        #expect(quotient.operands.map(\.operatorText) == ["=", "\\div", "-"])
        #expect(quotient.operands[1].operands.map(\.trimmedDescription) == ["SwiftAbs(a)", "SwiftAbs(b)"])
        #expect(quotient.operands[2].operands.first?.operatorText == "\\div")
        let operation = try turn.definition("update")
        #expect(operation.contains("__Signed_dividend0' = SwiftRem(SwiftDiv(3 + 2, -2), 3)"))
        #expect(try turn.definition(turn.safety("update")) == #"-2 /= 0 /\ 3 /= 0"#)
        #expect(try turn.definition("SwiftRem") == "a - b * SwiftDiv(a, b)")
    }

    @Test("Formal modulo rejects an invalid divisor before a failing dividend")
    func divisorFailurePrecedesDividend() throws {
        let compiled = try TLASpec(name: "Signed", variables: [], actions: [], invariants: []).compile()
        let evaluator = IREvaluator(variableValues: [:], operators: compiled.semantics.operators)
        let overflow = IRExpr(operation: .add, resultType: .int, children: [.value(.integer(.max)), .value(.integer(1))])
        for (number, expected) in [(0, EvalError.divisionByZero), (-2, .negativeModuloDivisor(-2)),
                                   (2, .integerOverflow(.addition, operands: [Int.max, 1]))] {
            let divisor = IRExpr(operation: .modulo, resultType: .int,
                children: [.value(.integer(5)), .value(.integer(number))])
            let division = IRExpr(operation: .divide, resultType: .int, children: [overflow, divisor])
            #expect(throws: expected) { try evaluator.evaluate(division) }
        }
        let extreme = IRExpr(operation: .integerDivide, resultType: .int,
            children: [.value(.integer(.min)), .value(.integer(-1))])
        #expect(throws: EvalError.integerOverflow(.division, operands: [Int.min, -1])) { try evaluator.evaluate(extreme) }
    }

    @Test("A failing Swift operand keeps its guard and both original words")
    func reportedOperands() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct Bound {
                private(set) var value = 0
                @Action mutating func overflow() { value = (Int.max + 1) / -1 }
                @Action mutating func divide() { value = Int.min / -1 }
            }
            """, declaration: "Bound")
        let word = ConfiguredInt64.literal
        let first = "__SwiftIntCanAdd(\(word(.max)), \(word(1)))"
        let sum = "__SwiftIntAdd(\(word(.max)), \(word(1)))"
        let second = "__SwiftIntCanSubtract(\(word(0)), \(sum))"
        #expect(try turn.definition(turn.safety("overflow")) == "\(first) /\\ \(second)")
        let addition = "<<\"integerOverflow.addition\", <<\(word(.max)), \(word(1))>>>>"
        let division = "<<\"integerOverflow.division\", <<\(sum), \(word(-1))>>>>"
        #expect(try turn.definition(turn.failure("overflow")) == "IF \(first) THEN \(division) ELSE \(addition)")
        #expect(try turn.definition(turn.safety("divide")) == "__SwiftIntCanSubtract(\(word(0)), \(word(.min)))")
        #expect(try turn.definition(turn.failure("divide")) == "<<\"integerOverflow.division\", <<\(word(.min)), \(word(-1))>>>>")
    }

    @Test("A qualified input keeps its source in the division syntax")
    func opaqueInput() throws {
        let input = TLA.name(TLAName("Dividend")!, in: TLAName("Numbers")!)
        let quotient = TLA.call(TLAName("SwiftDiv")!, [input, .int(-2)])
        #expect(quotient.syntax.is(OperatorApplicationExprSyntax.self))
        #expect(quotient.text == "SwiftDiv(Numbers!Dividend, -2)")
        #expect(quotient.syntax.operands.suffix(2).map(\.trimmedDescription) == ["Numbers!Dividend", "-2"])
    }
}
