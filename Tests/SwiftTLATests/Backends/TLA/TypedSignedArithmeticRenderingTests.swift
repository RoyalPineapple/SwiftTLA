import SwiftTLAExport
import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedSignedArithmeticRenderingTests {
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
