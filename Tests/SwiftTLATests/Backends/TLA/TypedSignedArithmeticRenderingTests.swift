import Testing
import TLAPlusSyntax
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TypedSignedArithmeticRenderingTests {
    @Test("Signed division retains both typed bindings and the exact normalized quotient under modulo",
          arguments: [CompiledOperation.divide, .integerDivide])
    func nestedSignedDivision(operation: CompiledOperation) throws {
        let compiled = try TLASpec(name: "Signed", variables: [], actions: [], invariants: []).compile()
        let renderer = TLAEmitter(moduleName: "Signed", reservedNames: ["__Signed_dividend0"],
            layout: compiled.layout, bindings: .init(), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let three = IRExpr.value(.integer(3))
        let dividend = IRExpr(operation: .add, resultType: .int, children: [three, .value(.integer(2))])
        let division = IRExpr(operation: operation, resultType: .int, children: [dividend, .value(.integer(-2))])
        let modulo = IRExpr(operation: .modulo, resultType: .int, children: [division, three])

        let source = try #require(try renderer.stateSource(modulo).expression)
        let remainder = try #require(source.operands.first)
        let dividendBinding = try #require(remainder.operands.first?.operands.first)
        let divisorBinding = try #require(dividendBinding.operands.last?.operands.first)
        let normalized = try #require(divisorBinding.operands.last?.operands.first)
        #expect(remainder.operatorText == "%")
        #expect(dividendBinding.is(LetExprSyntax.self))
        #expect(divisorBinding.is(LetExprSyntax.self))
        #expect(normalized.is(IfExprSyntax.self))
        #expect(normalized.operands.map(\.operatorText) == ["<", "\\div", "\\div"])
        #expect(normalized.operands[1].operands.allSatisfy { $0.is(ParenExprSyntax.self) })
        #expect(source.description ==
            #"((LET __Signed_dividend0_ == (3 + 2) IN (LET __Signed_divisor1 == -2 IN (IF __Signed_divisor1 < 0 THEN (-__Signed_dividend0_) \div (-__Signed_divisor1) ELSE __Signed_dividend0_ \div __Signed_divisor1))) % 3)"#)
    }

    @Test("The rendered divisor failures precede a failing dividend and keep their original guard spelling")
    func divisorFailurePrecedesDividend() throws {
        let compiled = try TLASpec(name: "Signed", variables: [.init(name: "result", initial: .int(0))],
            actions: [], invariants: []).compile()
        let target = try #require(compiled.layout.variables.first?.id)
        let renderer = TLAEmitter(moduleName: "Signed", reservedNames: [],
            layout: compiled.layout, bindings: .init(), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let overflow = IRExpr(operation: .add, resultType: .int,
            children: [.value(.integer(.max)), .value(.integer(1))])
        let divisor = IRExpr(operation: .modulo, resultType: .int,
            children: [.value(.integer(5)), .value(.integer(-2))])
        let division = IRExpr(operation: .divide, resultType: .int, children: [overflow, divisor])

        let failures = try renderer.evaluationFailures(.assign(target, division), ordinal: 0).sites
        try #require(failures.count == 5)
        guard case .divisionByZero(let moduloDivisor) = failures[0].payload,
              case .negativeModuloDivisor(let negativeDivisor) = failures[1].payload,
              case .overflow(.addition, let additionOperands, _) = failures[2].payload,
              case .divisionByZero(let divisionDivisor) = failures[3].payload,
              case .overflow(.division, let divisionOperands, _) = failures[4].payload else {
            Issue.record("The modulo checks must precede the dividend overflow and the outer division checks")
            return
        }
        #expect(failures[0].predicate == "~(-2 # 0)")
        #expect(failures[1].predicate == "(IF -2 # 0 THEN ~(-2 > 0) ELSE FALSE)")
        #expect(moduloDivisor == "-2" && negativeDivisor == "-2")
        #expect(failures[2].predicate.hasPrefix("(IF -2 # 0 THEN (IF -2 > 0 THEN "))
        let maximum = "((9 * 1000000000 + 223372036) * 1000000000 + 854775807)"
        #expect(additionOperands == "<<\(maximum), 1>>")
        #expect(divisionDivisor == "(5 % -2)")
        #expect(divisionOperands == "<<(\(maximum) + 1), (5 % -2)>>")

        let extreme = IRExpr(operation: .integerDivide, resultType: .int,
            children: [.value(.integer(.min)), .value(.integer(-1))])
        let extremeFailures = try renderer.evaluationFailures(.assign(target, extreme), ordinal: 0).sites
        try #require(extremeFailures.count == 2)
        let minimum = "((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)"
        #expect(extremeFailures[1].predicate ==
            "(IF -1 # 0 THEN ~((IF -1 # -1 THEN TRUE ELSE \(minimum) # \(minimum))) ELSE FALSE)")
        guard case .overflow(.division, let extremeOperands, _) = extremeFailures[1].payload else {
            Issue.record("The minimum integer divided by −1 must carry a division overflow payload")
            return
        }
        #expect(extremeOperands == "<<\(minimum), -1>>")
    }

    @Test("An opaque qualified input keeps its source in the division syntax")
    func opaqueInput() throws {
        let compiled = try TLASpec(name: "Signed", variables: [.init(name: "value", initial: .int(0))],
            actions: [], invariants: []).compile()
        let id = try #require(compiled.layout.variables.first?.id)
        let renderer = TLAEmitter(moduleName: "Signed", reservedNames: [],
            layout: compiled.layout, bindings: .init(), operators: compiled.semantics.operators, actions: compiled.semantics.behavior.actions, functions: [])
        let expression = IRExpr(operation: .integerDivide, resultType: .int,
            children: [.stateVariable(id), .value(.integer(-2))])
        let source = try renderer.stateSource(expression, stateNames: [id: "Numbers!Dividend"])
        #expect(source.expression?.is(ParenExprSyntax.self) == true)
        #expect(source.description ==
            #"(LET __Signed_dividend0 == Numbers!Dividend IN (LET __Signed_divisor1 == -2 IN (IF __Signed_divisor1 < 0 THEN (-__Signed_dividend0) \div (-__Signed_divisor1) ELSE __Signed_dividend0 \div __Signed_divisor1)))"#)
    }
}
